# -*- coding: utf-8 -*-
"""
数据源抓取（纯 requests + 正则 + json，多源容错加固版）

吸收 simonlin1212/a-stock-data (V3.10.5) 的容错与风控分级设计：
  - 日 K 收盘价主备链：腾讯 K 线（三域名轮换 + 120s 冷却 + 自动分段，不封 IP）
                      → 东财 push2his（全局串行限流 + 403 快速熔断）
                      → 新浪 getKLineData 兜底
  - 单日全市场批采：通达信官网盘后包（g4day/{ymd}.zip，纯 HTTP 一次覆盖沪深全部 ETF）
  - 官方交易日历：深交所月度交易日历（跳过节假日，区分休市与接口异常）
  - 上交所 ETF 份额：SSE commonQuery（自动翻页 + pageHelp.total / STAT_DATE 完整性校验 + curl 兜底）
  - 深交所 ETF 列表：SZSE 1945 → fund.szse.cn 1000_lf → 东财 push2 / push2delay（严控翻页完整性）
  - 深交所 ETF 历史份额：SZSE fund_jjgm + 交易日基准兜底
  - 新浪财经十大持有人 + 报告期：Sina CaihuiFundInfoService（带退避重试）
"""
import io
import re
import json
import math
import time
import zlib
import random
import struct
import zipfile
import calendar
import logging
import threading
import subprocess
from datetime import date as _date_cls, datetime, timedelta, timezone

import requests
from requests.adapters import HTTPAdapter
import urllib3
from urllib3.util.retry import Retry

from config import (
    SSE_SHARE_URL, SZSE_LIST_URL, SZSE_FUND_URL, SZSE_CALENDAR_URL,
    SINA_HOLDER_PAGE, SINA_HOLDER_API, SINA_KLINE_URL,
    TENCENT_KLINE_HOSTS, TENCENT_HOST_COOLDOWN_SEC,
    TDX_PACKAGE_URL, EM_CLIST_HOSTS, EM_MIN_INTERVAL,
    PRICE_SOURCE_ORDER, PRICE_FALLBACK_SINA, DEFAULT_START_DATE,
    UA, CONNECT_TIMEOUT, READ_TIMEOUT, REQUEST_TIMEOUT, MAX_RETRIES,
)

_CN_TZ = timezone(timedelta(hours=8))

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
log = logging.getLogger("sources")

_TIMEOUT = (CONNECT_TIMEOUT, READ_TIMEOUT)
_EM_TIMEOUT = (min(CONNECT_TIMEOUT, 6), min(READ_TIMEOUT, 12))
_TENCENT_TIMEOUT = (min(CONNECT_TIMEOUT, 8), max(READ_TIMEOUT, 20))

_SSE_HEADERS = {
    "Referer": "https://www.sse.com.cn/",
    "Origin": "https://www.sse.com.cn",
    "User-Agent": UA,
    "Accept": "application/json, text/javascript, */*; q=0.01",
    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
}
_SZSE_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://www.szse.cn/market/product/list/etfList/index.html",
    "Accept": "application/json, text/javascript, */*; q=0.01",
    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
}
_SZSE_FUND_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://fund.szse.cn/",
    "Accept": "application/json, text/javascript, */*; q=0.01",
}
_SINA_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://finance.sina.com.cn/",
    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
}
_EM_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://quote.eastmoney.com/",
    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
}
_TENCENT_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://gu.qq.com/",
    "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
}
_TDX_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://www.tdx.com.cn/",
}

_THREAD_LOCAL = threading.local()
_STATE_LOCK = threading.Lock()
_LAST_SSE_ERROR = ""

_EM_RATE_LOCK = threading.Lock()
_EM_LAST_CALL = 0.0

_TENCENT_HOST_LOCK = threading.Lock()
_TENCENT_HOST_DOWN_UNTIL: dict[str, float] = {}

_CALENDAR_LOCK = threading.Lock()
_CALENDAR_CACHE: dict[tuple[int, int], dict[str, bool] | None] = {}


class _EastmoneyBlockedError(RuntimeError):
    """东财返回 403 风控信号：禁止盲目重试，应立即熔断切源。"""


def exchange_prefix(code: str) -> str:
    """沪 sh / 深 sz 前缀判断。"""
    return "sz" if code.startswith(("15", "16")) else "sh"


def _build_retry_adapter(enable_retry: bool = False) -> HTTPAdapter:
    if not enable_retry:
        return HTTPAdapter(pool_connections=4, pool_maxsize=4)
    try:
        # 429 / 5xx 瞬态错误指数退避重试；403 不重试（风控信号）
        retry = Retry(
            total=2,
            connect=2,
            backoff_factor=0.5,
            respect_retry_after_header=False,
            status_forcelist=[429, 500, 502, 503, 504],
            allowed_methods=["GET"],
        )
        return HTTPAdapter(pool_connections=4, pool_maxsize=4, max_retries=retry)
    except Exception:  # noqa
        return HTTPAdapter(pool_connections=4, pool_maxsize=4)


def _get_thread_session(kind: str, headers: dict, warmup_url: str = None, verify: bool = True) -> requests.Session:
    attr = f"session_{kind}"
    sess = getattr(_THREAD_LOCAL, attr, None)
    if sess is None:
        sess = requests.Session()
        adapter = _build_retry_adapter(enable_retry=(kind in ("em", "tencent", "tdx", "szse_cal")))
        sess.mount("https://", adapter)
        sess.mount("http://", adapter)
        sess.headers.update(headers)
        if warmup_url:
            try:
                sess.get(warmup_url, timeout=_TIMEOUT, verify=verify)
            except Exception:  # noqa
                pass
        setattr(_THREAD_LOCAL, attr, sess)
    return sess


def _reset_thread_session(kind: str):
    attr = f"session_{kind}"
    sess = getattr(_THREAD_LOCAL, attr, None)
    if sess is not None:
        try:
            sess.close()
        except Exception:  # noqa
            pass
        setattr(_THREAD_LOCAL, attr, None)


class _CircuitBreaker:
    """线程安全连续失败熔断器，支持快速熔断（如 403 风控）。"""

    def __init__(self, name: str, threshold: int = 3, cooldown_sec: float = 180.0):
        self.name = name
        self.threshold = threshold
        self.cooldown_sec = cooldown_sec
        self._lock = threading.Lock()
        self._failures = 0
        self._open_until = 0.0

    def is_open(self) -> bool:
        with self._lock:
            if self._open_until <= 0:
                return False
            if time.monotonic() < self._open_until:
                return True
            self._open_until = 0.0
            self._failures = 0
            return False

    def record_success(self):
        with self._lock:
            self._failures = 0
            self._open_until = 0.0

    def record_failure(self):
        with self._lock:
            self._failures += 1
            if self._failures >= self.threshold and self._open_until <= 0:
                self._open_until = time.monotonic() + self.cooldown_sec
                log.warning(
                    "%s 连续失败 %d 次，熔断 %.0fs（期间直走兜底源）",
                    self.name, self._failures, self.cooldown_sec,
                )

    def trip(self, reason: str = ""):
        """立即熔断（例如遇到 403 风控时，避免继续重试加重封禁）。"""
        with self._lock:
            self._failures = self.threshold
            self._open_until = time.monotonic() + self.cooldown_sec
            detail = f"（{reason}）" if reason else ""
            log.warning("%s 触发快速熔断%s，冷却 %.0fs", self.name, detail, self.cooldown_sec)

    def reset(self):
        with self._lock:
            self._failures = 0
            self._open_until = 0.0


_EM_BREAKER = _CircuitBreaker("东财K线", threshold=3, cooldown_sec=180.0)
_EM_CLIST_BREAKER = _CircuitBreaker("东财列表", threshold=2, cooldown_sec=180.0)


def reset_source_breakers():
    """在每个任务开始前重置熔断器、冷却表与错误状态。"""
    global _LAST_SSE_ERROR, _EM_LAST_CALL
    _EM_BREAKER.reset()
    _EM_CLIST_BREAKER.reset()
    with _TENCENT_HOST_LOCK:
        _TENCENT_HOST_DOWN_UNTIL.clear()
    with _CALENDAR_LOCK:
        _CALENDAR_CACHE.clear()
    with _EM_RATE_LOCK:
        _EM_LAST_CALL = 0.0
    with _STATE_LOCK:
        _LAST_SSE_ERROR = ""


def get_last_sse_error() -> str:
    with _STATE_LOCK:
        return _LAST_SSE_ERROR


def _set_last_sse_error(msg: str):
    global _LAST_SSE_ERROR
    with _STATE_LOCK:
        _LAST_SSE_ERROR = msg


def em_get(url: str, params=None, headers=None, timeout=None) -> requests.Response:
    """东财统一请求入口：全局串行限流 + Keep-Alive 复用 + 403 立即抛 _EastmoneyBlockedError。"""
    global _EM_LAST_CALL
    req_headers = headers or _EM_HEADERS
    req_timeout = timeout or _EM_TIMEOUT
    with _EM_RATE_LOCK:
        if EM_MIN_INTERVAL > 0 and _EM_LAST_CALL > 0:
            wait = EM_MIN_INTERVAL - (time.monotonic() - _EM_LAST_CALL)
            if wait > 0:
                time.sleep(wait + random.uniform(0.1, 0.35))
        sess = _get_thread_session("em", _EM_HEADERS)
        try:
            r = sess.get(url, params=params, headers=req_headers, timeout=req_timeout)
        finally:
            _EM_LAST_CALL = time.monotonic()
    if r.status_code == 403:
        raise _EastmoneyBlockedError(f"HTTP 403 ({url[:60]})")
    if r.status_code >= 400:
        raise requests.HTTPError(f"HTTP {r.status_code}", response=r)
    return r


def _parse_int_count(val) -> int | None:
    """安全解析分页计数（拒绝 bool，防止 True == 1 误判）。"""
    if isinstance(val, bool) or val is None:
        return None
    if isinstance(val, int):
        return val if val >= 0 else None
    s = str(val).strip().replace(",", "")
    if re.fullmatch(r"[0-9]+", s):
        return int(s)
    return None


# ==================================================================
# 深交所官方交易日历（整月缓存 + 完整性校验）
# ==================================================================
def fetch_trading_calendar(year: int, month: int) -> dict[str, bool] | None:
    """获取某自然月官方交易日历，返回 {YYYY-MM-DD: is_open}；不可达或数据残缺返回 None。"""
    key = (year, month)
    with _CALENDAR_LOCK:
        if key in _CALENDAR_CACHE:
            return _CALENDAR_CACHE[key]

    last_day = calendar.monthrange(year, month)[1]
    expected = {f"{year:04d}-{month:02d}-{d:02d}" for d in range(1, last_day + 1)}
    result = None
    sess = _get_thread_session("szse_cal", _SZSE_HEADERS)
    try:
        r = sess.get(SZSE_CALENDAR_URL, params={"month": f"{year}-{month}"}, timeout=_TIMEOUT)
        if r.status_code == 200:
            payload = r.json()
            data = payload.get("data") if isinstance(payload, dict) else None
            if isinstance(data, list) and data:
                cal = {}
                valid = True
                for rec in data:
                    if not isinstance(rec, dict):
                        valid = False
                        break
                    jyrq = str(rec.get("jyrq") or "").strip()[:10]
                    jybz = str(rec.get("jybz") if rec.get("jybz") is not None else "")
                    if jybz not in ("0", "1") or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", jyrq):
                        valid = False
                        break
                    cal[jyrq] = (jybz == "1")
                if valid and set(cal.keys()) == expected:
                    result = cal
    except Exception as exc:  # noqa
        log.debug("深交所交易日历 %04d-%02d 获取失败（降级为工作日推断）：%s", year, month, exc)
        _reset_thread_session("szse_cal")

    with _CALENDAR_LOCK:
        _CALENDAR_CACHE[key] = result
    return result


def is_trading_day(date_str: str) -> bool | None:
    """查询某日是否为官方交易日；日历不可用时返回 None（由调用方降级为 weekday 判断）。"""
    try:
        y, m, _ = map(int, str(date_str)[:10].split("-"))
    except ValueError:
        return None
    cal = fetch_trading_calendar(y, m)
    if cal is None:
        return None
    return cal.get(date_str[:10])


# ==================================================================
# 上交所份额（自动翻页 + pageHelp.total / STAT_DATE 完整性校验）
# ==================================================================
def _sse_get_json(url: str):
    """请求上交所接口，返回 (data_dict, transport_ok, err_msg)。"""
    last = "未知错误"
    max_attempts = min(MAX_RETRIES, 2) + 1  # 最多 3 次 requests
    sess = _get_thread_session("sse", _SSE_HEADERS, warmup_url="https://www.sse.com.cn/", verify=False)
    for attempt in range(1, max_attempts + 1):
        try:
            r = sess.get(url, timeout=_TIMEOUT, verify=False)
            if r.status_code >= 400:
                last = f"HTTP {r.status_code}"
            elif not r.text.strip():
                last = "空响应体"
            else:
                data = r.json()
                if isinstance(data, dict):
                    _set_last_sse_error("")
                    return data, True, ""
                last = f"非预期JSON类型: {type(data).__name__}"
        except Exception as e:  # noqa
            last = f"{type(e).__name__}: {e}"
        _reset_thread_session("sse")
        if attempt < max_attempts:
            time.sleep(0.8 * attempt + random.uniform(0.05, 0.25))
            sess = _get_thread_session("sse", _SSE_HEADERS, warmup_url="https://www.sse.com.cn/", verify=False)

    # curl 兜底（HTTP/1.1 + 独立连接）
    try:
        ck = "; ".join(f"{k}={v}" for k, v in sess.cookies.get_dict().items())
        cmd = [
            "curl", "-sS", "-k", "--http1.1", "--compressed",
            "--connect-timeout", str(CONNECT_TIMEOUT),
            "--max-time", str(CONNECT_TIMEOUT + READ_TIMEOUT),
            "-H", f"User-Agent: {UA}",
            "-H", "Referer: https://www.sse.com.cn/",
            "-H", "Origin: https://www.sse.com.cn",
            "-H", "Accept: application/json, text/javascript, */*; q=0.01",
        ]
        if ck:
            cmd += ["-H", f"Cookie: {ck}"]
        cmd.append(url)
        out = subprocess.run(cmd, capture_output=True, timeout=CONNECT_TIMEOUT + READ_TIMEOUT + 5)
        if out.returncode == 0 and out.stdout.strip():
            data = json.loads(out.stdout.decode("utf-8", errors="replace"))
            if isinstance(data, dict):
                _set_last_sse_error("")
                return data, True, ""
        elif out.stderr:
            last = out.stderr.decode("utf-8", errors="replace").strip()[:160] or last
    except Exception as e:  # noqa
        last = f"curl/{type(e).__name__}: {e}"

    _set_last_sse_error(last)
    log.warning("上交所请求失败（含 curl 兜底）：%s | %s", url[:80], last)
    return {}, False, last


def _sse_page_url(date_str: str, page_no: int) -> str:
    url = SSE_SHARE_URL.format(date=date_str)
    if page_no <= 1:
        return url
    url = re.sub(r"pageHelp\.pageNo=\d+", f"pageHelp.pageNo={page_no}", url)
    url = re.sub(r"pageHelp\.beginPage=\d+", f"pageHelp.beginPage={page_no}", url)
    url = re.sub(r"pageHelp\.endPage=\d+", f"pageHelp.endPage={page_no}", url)
    return url


def fetch_sse_shares_with_status(date_str: str):
    """抓取某日全部上交所 ETF 份额，返回 (shares_dict, transport_ok, err_msg)。
    自动处理 pageSize=2000 翻页，并核对 pageHelp.total 与 STAT_DATE 一致性。"""
    all_items = []
    expected_total = None
    page_no = 1

    while True:
        url = _sse_page_url(date_str, page_no)
        rows, transport_ok, err_msg = _sse_get_json(url)
        if not transport_ok:
            return {}, False, err_msg

        result = rows.get("result")
        if result is None:
            result = []
        if not isinstance(result, list):
            err = "上交所返回 result 非列表"
            _set_last_sse_error(err)
            return {}, False, err

        page_help = rows.get("pageHelp")
        if isinstance(page_help, dict) and "total" in page_help:
            tot = _parse_int_count(page_help.get("total"))
            if tot is None:
                err = f"上交所 pageHelp.total 异常: {page_help.get('total')!r}"
                _set_last_sse_error(err)
                return {}, False, err
            if expected_total is None:
                expected_total = tot
            elif tot != expected_total:
                err = f"上交所翻页途中 total 从 {expected_total} 变为 {tot}"
                _set_last_sse_error(err)
                return {}, False, err

        if not result:
            break
        all_items.extend(result)

        if expected_total is None or len(all_items) >= expected_total:
            break
        page_no += 1
        if page_no > 10:
            break

    if expected_total is not None and len(all_items) != expected_total:
        err = f"上交所 ETF 份额返回 {len(all_items)} 条，与 pageHelp.total={expected_total} 不符"
        _set_last_sse_error(err)
        log.warning(err)
        return {}, False, err

    out = {}
    for item in all_items:
        if not isinstance(item, dict):
            continue
        stat_date = str(item.get("STAT_DATE") or "").strip()[:10]
        if stat_date and stat_date != date_str:
            err = f"上交所返回串日数据：请求 {date_str} 实际 {stat_date}"
            _set_last_sse_error(err)
            log.warning(err)
            return {}, False, err
        code = str(item.get("SEC_CODE", "")).strip()
        name = str(item.get("SEC_NAME", "")).strip()
        try:
            share = float(item.get("TOT_VOL", 0)) * 10000
        except (TypeError, ValueError):
            share = 0.0
        if code:
            out[code] = {"name": name, "share": share}
    return out, True, ""


def fetch_sse_shares(date_str: str) -> dict:
    """抓取某日全部上交所 ETF 份额，返回 {code: {"name": str, "share": float(份)}}。"""
    out, _ok, _err = fetch_sse_shares_with_status(date_str)
    return out


def fetch_sse_shares_latest(max_lookback: int = 12, include_today: bool = False):
    """往回找最近一个有数据的交易日（优先查深交所官方日历跳过休市日 + 连续传输失败快速熔断）。
    include_today=True（手动触发）：从今天（T 日）起探测；
    include_today=False（定时触发）：从昨天（T-1 日）起探测。"""
    consecutive_transport_errors = 0
    start_offset = 0 if include_today else 1
    for i in range(start_offset, max_lookback + 1):
        d = datetime.now(_CN_TZ).date() - timedelta(days=i)
        ds = d.strftime("%Y-%m-%d")
        cal_open = is_trading_day(ds)
        if cal_open is False:
            continue
        if cal_open is None and d.weekday() >= 5:
            continue

        data, transport_ok, err_msg = fetch_sse_shares_with_status(ds)
        if not transport_ok:
            consecutive_transport_errors += 1
            if consecutive_transport_errors >= 3:
                log.warning(
                    "上交所接口连续 %d 次传输失败，快速熔断停止回溯（最近错误：%s）",
                    consecutive_transport_errors, err_msg,
                )
                break
            continue
        consecutive_transport_errors = 0
        if data:
            log.info("上交所份额：最新交易日 %s，共 %d 只 ETF", ds, len(data))
            return ds, data
        log.info("上交所份额：%s 无数据（非交易日或尚未发布？）", ds)
    return None, {}


# ==================================================================
# 深交所列表（1945 主源 → fund.szse.cn 1000_lf 次源 → 东财 push2/push2delay 兜底）
# ==================================================================
_RE_U = re.compile(r"<u>(.*?)</u>")
_RE_A_NUM = re.compile(r">([\d,\.]+)</a>")
_SZSE_RETRIES = 4


def _szse_get_json(url, params, tag, kind="szse", headers=None, warmup=None):
    eff_headers = headers or _SZSE_HEADERS
    eff_warmup = warmup if warmup is not None else "https://www.szse.cn/market/product/list/etfList/index.html"
    sess = _get_thread_session(kind, eff_headers, warmup_url=eff_warmup)
    for attempt in range(1, _SZSE_RETRIES + 1):
        try:
            r = sess.get(url, params=params, timeout=_TIMEOUT)
            if r.status_code >= 400:
                raise requests.HTTPError(f"HTTP {r.status_code}")
            return r.json()
        except Exception as e:  # noqa
            if attempt == _SZSE_RETRIES:
                log.warning("深交所 %s 第 %d 次仍失败：%s", tag, attempt, e)
            else:
                time.sleep(0.7 * attempt + random.uniform(0.05, 0.2))
            _reset_thread_session(kind)
            sess = _get_thread_session(kind, eff_headers, warmup_url=eff_warmup)
    return None


_EM_CLIST_HEADERS = {"User-Agent": UA, "Referer": "https://quote.eastmoney.com/"}
_EM_ETF_FS = "b:MK0021,b:MK0022,b:MK0024,b:MK0827"


def _fetch_szse_list_primary() -> dict:
    """主源：www.szse.cn ShowReport CATALOGID=1945（严控翻页完整性，缺页不返回残缺快照）。"""
    out = {}
    page = 1
    total_pages = None
    expected_records = None

    while True:
        params = {
            "SHOWTYPE": "JSON", "CATALOGID": "1945", "TABKEY": "tab1",
            "PAGENO": str(page), "random": "0.123",
        }
        blocks = _szse_get_json(SZSE_LIST_URL, params, f"1945 列表第 {page} 页")
        if not isinstance(blocks, list) or not blocks or not isinstance(blocks[0], dict):
            if page == 1:
                return {}
            log.warning("深交所 1945 列表第 %d/%s 页缺失，放弃残缺快照", page, total_pages)
            return {}

        blk = blocks[0]
        meta = blk.get("metadata") or {}
        data = blk.get("data")
        if not isinstance(data, list):
            log.warning("深交所 1945 列表第 %d 页 data 结构异常，放弃残缺快照", page)
            return {}

        pc = _parse_int_count(meta.get("pagecount"))
        rc = _parse_int_count(meta.get("recordcount"))
        if total_pages is None:
            total_pages = pc or 1
            expected_records = rc
        elif (pc is not None and pc != total_pages) or (
            expected_records is not None and rc is not None and rc != expected_records
        ):
            log.warning("深交所 1945 列表翻页途中快照变化（page %d），放弃混合快照", page)
            return {}

        if not data:
            if page <= total_pages and (expected_records or 0) > 0:
                log.warning("深交所 1945 列表第 %d/%d 页为空，放弃残缺快照", page, total_pages)
                return {}
            break

        for row in data:
            code_m = _RE_U.search(str(row.get("sys_key", "")))
            name_m = _RE_U.search(str(row.get("kzjcurl", "")))
            if not code_m:
                continue
            code = code_m.group(1).strip()
            name = name_m.group(1).strip() if name_m else ""
            nhzs = str(row.get("nhzs", "")).strip()
            index_name = nhzs.split(None, 1)[1] if " " in nhzs else nhzs
            try:
                share = float(str(row.get("dqgm", "0")).replace(",", "")) * 10000
            except ValueError:
                share = 0.0
            out[code] = {"name": name, "index_name": index_name, "share": share}

        log.info("深交所 1945 列表：第 %d/%s 页，累计 %d 只", page, total_pages, len(out))
        if page >= total_pages:
            break
        page += 1
        time.sleep(0.1)

    if expected_records is not None and len(out) < expected_records:
        log.warning("深交所 1945 列表取到 %d 只，少于自报总数 %d，放弃残缺快照", len(out), expected_records)
        return {}
    return out


def _fetch_szse_list_fund() -> dict:
    """官方次源：fund.szse.cn ShowReport CATALOGID=1000_lf（含快照日期 subname 与总数校验）。"""
    out = {}
    page = 1
    first_snap = None

    while True:
        params = {
            "SHOWTYPE": "JSON", "CATALOGID": "1000_lf", "TABKEY": "tab1",
            "selectJjlb": "ETF", "PAGENO": str(page),
        }
        blocks = _szse_get_json(
            SZSE_FUND_URL, params, f"1000_lf 列表第 {page} 页",
            kind="szse_fund", headers=_SZSE_FUND_HEADERS, warmup="https://fund.szse.cn/",
        )
        if not isinstance(blocks, list) or not blocks or not isinstance(blocks[0], dict):
            return {}

        blk = blocks[0]
        meta = blk.get("metadata") or {}
        data = blk.get("data")
        if not isinstance(data, list):
            return {}

        subname = str(meta.get("subname") or "").strip()[:10]
        pc = _parse_int_count(meta.get("pagecount"))
        rc = _parse_int_count(meta.get("recordcount"))
        if not pc or pc < 1 or rc is None:
            return {}

        snap = (subname, pc, rc)
        if first_snap is None:
            first_snap = snap
        elif snap != first_snap:
            log.warning("深交所 1000_lf 翻页途中快照变化 %s -> %s，放弃混合快照", first_snap, snap)
            return {}

        if not data:
            return {}

        for row in data:
            code_m = _RE_U.search(str(row.get("sys_key", "")))
            name_m = _RE_U.search(str(row.get("jjjcurl", "")))
            if not code_m:
                continue
            code = code_m.group(1).strip()
            name = name_m.group(1).strip() if name_m else ""
            raw_gm = str(row.get("dqgm", "") or "")
            gm_m = _RE_A_NUM.search(raw_gm)
            gm_str = gm_m.group(1) if gm_m else raw_gm
            try:
                share = float(gm_str.replace(",", "").strip()) * 10000
            except ValueError:
                share = 0.0
            out[code] = {"name": name, "index_name": "", "share": share}

        if page >= first_snap[1]:
            break
        page += 1
        time.sleep(0.15)

    if first_snap is not None and len(out) != first_snap[2]:
        log.warning("深交所 1000_lf 取到 %d 只，与总数 %d 不符，放弃残缺快照", len(out), first_snap[2])
        return {}
    log.info("深交所 1000_lf 官方次源取回深市 ETF：%d 只（快照日 %s）", len(out), first_snap[0] if first_snap else "")
    return out


def _fetch_szse_list_em() -> dict:
    """东财 clist 兜底深市 ETF：支持 push2 → push2delay 镜像切换 + 全局串行限流 + total 校验。"""
    if _EM_CLIST_BREAKER.is_open():
        return {}

    for host in EM_CLIST_HOSTS:
        url = host.rstrip("/") + "/api/qt/clist/get"
        out = {}
        expected_total = None
        seen_raw = 0
        ok = True

        for pn in range(1, 25):
            j = None
            for attempt in range(1, MAX_RETRIES + 1):
                try:
                    r = em_get(
                        url,
                        headers=_EM_CLIST_HEADERS,
                        timeout=_EM_TIMEOUT,
                        params={
                            "pn": str(pn), "pz": "100", "po": "1", "np": "1", "fid": "f12",
                            "fs": _EM_ETF_FS, "fields": "f1,f2,f12,f13,f14,f20",
                        },
                    )
                    j = r.json()
                    break
                except _EastmoneyBlockedError as exc:
                    _EM_CLIST_BREAKER.trip(str(exc))
                    return {}
                except Exception:  # noqa
                    _reset_thread_session("em")
                    if attempt < MAX_RETRIES:
                        time.sleep(0.6 * attempt + random.uniform(0.05, 0.2))

            if not isinstance(j, dict) or j.get("rc") not in (0, None):
                ok = False
                break
            data = j.get("data")
            if not isinstance(data, dict):
                ok = False
                break
            page_total = _parse_int_count(data.get("total"))
            if page_total is not None:
                if expected_total is None:
                    expected_total = page_total
                elif page_total != expected_total:
                    log.warning("东财 clist(%s) 翻页途中 total 变化 %d -> %d", host, expected_total, page_total)
                    ok = False
                    break

            diff = data.get("diff") or []
            if isinstance(diff, dict):
                diff = list(diff.values())
            if not diff:
                break

            seen_raw += len(diff)
            for x in diff:
                code = str(x.get("f12") or "").strip()
                if not code.startswith(("15", "16", "18")):
                    continue
                f2, f1, f20 = x.get("f2"), x.get("f1"), x.get("f20")
                share = 0.0
                try:
                    nav = float(f2) / (10 ** int(f1 if f1 is not None else 3))
                    if nav > 0 and f20:
                        share = float(f20) / nav
                except (TypeError, ValueError, ZeroDivisionError):
                    share = 0.0
                out[code] = {"name": (x.get("f14") or "").strip(), "index_name": "", "share": share}

            if expected_total is not None and seen_raw >= expected_total:
                break

        if ok and out and (expected_total is None or seen_raw >= expected_total):
            _EM_CLIST_BREAKER.record_success()
            log.info("EM(%s) 兜底深市 ETF：%d 只", host, len(out))
            return out
        log.warning("EM clist(%s) 不可用或不完整，尝试下一镜像域", host)

    _EM_CLIST_BREAKER.record_failure()
    return {}


def fetch_szse_list() -> dict:
    """抓取深交所全部 ETF，返回 {code: {"name","index_name","share"}}。
    容错链：www.szse.cn (1945) → fund.szse.cn (1000_lf) → 东财 (push2 / push2delay)。"""
    out = _fetch_szse_list_primary()
    if out:
        return out

    log.warning("深交所 1945 列表失败/不完整，尝试官方次源 fund.szse.cn (1000_lf)")
    out = _fetch_szse_list_fund()
    if out:
        return out

    log.warning("深交所双官方列表均不可用，回退东方财富(EM)兜底深市 ETF")
    return _fetch_szse_list_em()


# ==================================================================
# 深交所 ETF 历史逐日份额（fund_jjgm）
# ==================================================================
def fetch_szse_shares_history(code, start, end):
    """深市 ETF 在 [start, end] 区间的历史逐日份额，返回 [[date, share(份)], ...]。"""
    out = []
    page = 1
    total_pages = None
    sess = _get_thread_session("szse_fund", _SZSE_FUND_HEADERS)
    while True:
        params = {
            "SHOWTYPE": "JSON", "CATALOGID": "fund_jjgm", "TABKEY": "tab1",
            "txtDm": code, "txtStart": start, "txtEnd": end, "PAGENO": str(page),
        }
        blocks = None
        for attempt in range(1, MAX_RETRIES + 1):
            try:
                r = sess.get(SZSE_FUND_URL, params=params, timeout=_TIMEOUT)
                blocks = r.json()
                break
            except Exception:  # noqa
                _reset_thread_session("szse_fund")
                sess = _get_thread_session("szse_fund", _SZSE_FUND_HEADERS)
                time.sleep(0.5 * attempt + random.uniform(0.05, 0.25))
        if not blocks:
            break
        blk = blocks[0]
        if total_pages is None:
            total_pages = int(blk.get("metadata", {}).get("pagecount", 1) or 1)
        for row in blk.get("data", []):
            d = row.get("size_date")
            cs = row.get("current_size")
            if d and cs:
                try:
                    out.append([d, float(str(cs).replace(",", "")) * 10000])
                except ValueError:
                    continue
        if page >= (total_pages or 1):
            break
        page += 1
        time.sleep(0.1)
    return out


def fetch_latest_trade_date_fallback(include_today: bool = False) -> str | None:
    """当 SSE 不可达时，通过深市基准 ETF 近 14 天份额序列反推最新交易日。"""
    end_d = datetime.now(_CN_TZ).date() - timedelta(days=0 if include_today else 1)
    start_d = end_d - timedelta(days=14)
    start_s = start_d.strftime("%Y-%m-%d")
    end_s = end_d.strftime("%Y-%m-%d")
    for bench_code in ("159919", "159915"):
        pts = fetch_szse_shares_history(bench_code, start_s, end_s)
        dates = [str(d)[:10] for d, _ in pts if d]
        if dates:
            latest = max(dates)
            log.info("交易日深交所兜底识别（%s）：%s", bench_code, latest)
            return latest
    return None


# ==================================================================
# 新浪 十大持有人 & 持有人页面（带重试与线程隔离 Session）
# ==================================================================
_RE_OPTION = re.compile(r'<option\s+value="([0-9]{4}-[0-9]{2}-[0-9]{2})"')


def _sina_get(url: str, params=None, headers=None, encoding=None):
    sess = _get_thread_session("sina", _SINA_HEADERS)
    req_headers = headers or _SINA_HEADERS
    for attempt in range(1, MAX_RETRIES + 1):
        try:
            r = sess.get(url, params=params, headers=req_headers, timeout=_TIMEOUT)
            if r.status_code in (429, 500, 502, 503, 504):
                raise requests.HTTPError(f"HTTP {r.status_code}")
            if encoding:
                r.encoding = encoding
            if r.text.strip():
                return r
        except Exception:  # noqa
            _reset_thread_session("sina")
            sess = _get_thread_session("sina", _SINA_HEADERS)
        if attempt < MAX_RETRIES:
            time.sleep(0.5 * attempt + random.uniform(0.05, 0.25))
    return None


def fetch_holder_page(code: str) -> str:
    """抓取新浪基金持有人页面 HTML（带重试）。"""
    r = _sina_get(SINA_HOLDER_PAGE.format(code=code), headers=_SINA_HEADERS, encoding="gbk")
    return r.text if r is not None else ""


def fetch_report_dates(code: str):
    """返回可用报告期列表（新->旧）。"""
    text = fetch_holder_page(code)
    return _RE_OPTION.findall(text) if text else []


def fetch_holders(code: str, report_date: str):
    """返回某报告期十大持有人：[{"rank","name","amount"(份),"ratio"(%)}...]。"""
    params = {"symbol": code, "date": report_date}
    headers = {**_SINA_HEADERS, "Referer": SINA_HOLDER_PAGE.format(code=code)}
    r = _sina_get(SINA_HOLDER_API, params=params, headers=headers)
    if r is None:
        return []
    try:
        raw = r.json().get("result", {}).get("data", [])
    except Exception:  # noqa
        return []
    holders = []
    for i, h in enumerate(raw, 1):
        name = str(h.get("cyrmc", "")).strip()
        if not name:
            continue
        try:
            amount = float(h.get("cyfe", 0) or 0)
        except (TypeError, ValueError):
            amount = 0.0
        try:
            ratio = float(h.get("zfeb", 0) or 0)
        except (TypeError, ValueError):
            ratio = 0.0
        holders.append({"rank": i, "name": name, "amount": amount, "ratio": ratio})
    return holders


# ==================================================================
# 收盘价：腾讯主源（三入口轮换） + 东财（串行限流+熔断） + 新浪兜底 + 通达信盘后包批采
# ==================================================================
_RE_KDATA = re.compile(r"var\s+_data\s*=\s*\((\[.*?\])\)", re.DOTALL)
_EM_KLINE_URL = "https://push2his.eastmoney.com/api/qt/stock/kline/get"
_SINA_KLINE_MAX = 1023
_TENCENT_SPAN_DAYS = 700  # 每段 < 640 根日线
_TDX_MIN_PRICED = {"sh": 5000, "sz": 2000}


def _tencent_kline_call(param: str):
    """按顺序尝试腾讯三个独立限流入口；空响应或异常视为该入口被限流，冷却后切下一个。"""
    sess = _get_thread_session("tencent", _TENCENT_HEADERS)
    now = time.monotonic()
    for host in TENCENT_KLINE_HOSTS:
        with _TENCENT_HOST_LOCK:
            if _TENCENT_HOST_DOWN_UNTIL.get(host, 0.0) > now:
                continue
        url = host.rstrip("/") + "/appstock/app/fqkline/get"
        try:
            r = sess.get(url, params={"param": param}, headers=_TENCENT_HEADERS, timeout=_TENCENT_TIMEOUT)
            if r.status_code >= 400 or not r.text.strip():
                raise RuntimeError(f"HTTP {r.status_code}")
            payload = r.json()
        except Exception:  # noqa
            _reset_thread_session("tencent")
            sess = _get_thread_session("tencent", _TENCENT_HEADERS)
            with _TENCENT_HOST_LOCK:
                _TENCENT_HOST_DOWN_UNTIL[host] = time.monotonic() + TENCENT_HOST_COOLDOWN_SEC
            continue

        if not isinstance(payload, dict):
            with _TENCENT_HOST_LOCK:
                _TENCENT_HOST_DOWN_UNTIL[host] = time.monotonic() + TENCENT_HOST_COOLDOWN_SEC
            continue
        if payload.get("msg") == "param error":
            return None
        data = payload.get("data")
        if isinstance(data, dict) and data:
            return data

        # 空 data 视为单域名限流，进入冷却并换下一个入口
        with _TENCENT_HOST_LOCK:
            _TENCENT_HOST_DOWN_UNTIL[host] = time.monotonic() + TENCENT_HOST_COOLDOWN_SEC
    return None


def fetch_kline_tencent(code: str, exchange: str, beg: str = "0"):
    """腾讯日 K（不复权，与东财 fqt=0 口径一致），自动按 700 天分段支持全历史。"""
    prefix = exchange if exchange in ("sh", "sz") else exchange_prefix(code)
    symbol = f"{prefix}{code}"

    end_d = datetime.now(_CN_TZ).date()
    if beg and beg != "0":
        try:
            start_d = datetime.strptime(str(beg).replace("-", "")[:8], "%Y%m%d").date()
        except ValueError:
            start_d = datetime.strptime(DEFAULT_START_DATE, "%Y-%m-%d").date()
    else:
        start_d = datetime.strptime(DEFAULT_START_DATE, "%Y-%m-%d").date()

    if start_d > end_d:
        return []

    windows = []
    cursor = start_d
    while cursor <= end_d:
        stop = min(cursor + timedelta(days=_TENCENT_SPAN_DAYS - 1), end_d)
        windows.append((cursor.isoformat(), stop.isoformat()))
        cursor = stop + timedelta(days=1)

    by_date = {}
    for s, e in windows:
        data = _tencent_kline_call(f"{symbol},day,{s},{e},640,")
        if data is None:
            return []
        node = data.get(symbol)
        if not isinstance(node, dict):
            return []
        items = node.get("day")
        if not isinstance(items, list):
            return []
        for row in items:
            if not isinstance(row, (list, tuple)) or len(row) < 3:
                return []
            day = str(row[0])[:10]
            if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", day):
                return []
            if not (s <= day <= e):
                return []
            try:
                close = float(row[2])
            except (TypeError, ValueError):
                return []
            if not math.isfinite(close) or close <= 0:
                return []
            if day in by_date:
                return []
            by_date[day] = close

    if not by_date:
        return []
    return [[d, by_date[d]] for d in sorted(by_date)]


def _parse_tdx_daily_zip(content: bytes, ymd: str) -> dict[str, float]:
    """解析通达信官网每日增量盘后包，返回沪深全部有价证券 {code: close}。"""
    if not content or not content.startswith(b"PK"):
        return {}
    try:
        archive = zipfile.ZipFile(io.BytesIO(content))
    except (zipfile.BadZipFile, zlib.error, EOFError):
        return {}

    names = set(archive.namelist())
    out = {}
    for market in ("sh", "sz"):
        cod_name = f"{market}{ymd[2:]}.cod"
        md1_name = f"{market}{ymd[2:]}.md1"
        if cod_name not in names or md1_name not in names:
            return {}
        try:
            cod = archive.read(cod_name)
            md1 = archive.read(md1_name)
        except (zipfile.BadZipFile, zlib.error, EOFError):
            return {}
        if len(cod) % 150 or len(md1) % 512 or (len(cod) // 150) != (len(md1) // 512):
            return {}

        priced = 0
        seen_codes = set()
        seen_seqs = set()
        for offset in range(0, len(cod), 150):
            rec = cod[offset:offset + 150]
            code = rec[0:6].rstrip(b"\x00 ").decode("ascii", "replace")
            seq = struct.unpack("<H", rec[32:34])[0]
            if not re.fullmatch(r"[0-9]{6}", code) or code in seen_codes or seq in seen_seqs:
                return {}
            seen_codes.add(code)
            seen_seqs.add(seq)
            block = md1[seq * 512:(seq + 1) * 512]
            if len(block) != 512:
                return {}
            close = struct.unpack("<d", block[36:44])[0]
            if not math.isfinite(close):
                return {}
            if close <= 0:
                continue
            priced += 1
            out[code] = round(close, 4)

        if priced < _TDX_MIN_PRICED[market]:
            log.warning("通达信盘后包 %s 市场仅 %d 条有价记录，视为残缺放弃", market, priced)
            return {}
    return out


def fetch_tdx_daily_closes(trade_date: str) -> dict[str, float]:
    """从通达信官网盘后包一次获取某交易日沪深全市场收盘价（不复权）；未发布或异常返回 {}。"""
    ymd = str(trade_date).strip().replace("-", "")[:8]
    if not re.fullmatch(r"[0-9]{8}", ymd):
        return {}
    url = TDX_PACKAGE_URL.format(ymd=ymd)
    sess = _get_thread_session("tdx", _TDX_HEADERS)
    try:
        r = sess.get(url, headers=_TDX_HEADERS, timeout=(10, 45))
        if r.status_code == 404:
            log.info("通达信盘后包 %s 尚未发布或为非交易日（404），回落逐只行情源", trade_date)
            return {}
        if r.status_code >= 400:
            log.warning("通达信盘后包 %s 返回 HTTP %d", trade_date, r.status_code)
            return {}
        closes = _parse_tdx_daily_zip(r.content, ymd)
        if closes:
            log.info("通达信盘后包 %s 解析成功，覆盖 %d 只沪深证券", trade_date, len(closes))
        return closes
    except Exception as exc:  # noqa
        log.warning("通达信盘后包 %s 下载失败（回落逐只行情源）：%s", trade_date, exc)
        _reset_thread_session("tdx")
        return {}


def fetch_kline(code: str, datalen: int = 120, exchange: str = None):
    prefix = exchange if exchange in ("sh", "sz") else exchange_prefix(code)
    url = SINA_KLINE_URL.format(prefix=prefix, code=code, datalen=datalen)
    r = _sina_get(url, headers=_SINA_HEADERS)
    if r is None:
        return []
    m = _RE_KDATA.search(r.text)
    if not m:
        return []
    try:
        return json.loads(m.group(1))
    except Exception:  # noqa
        return []


def fetch_kline_em(code: str, exchange: str, beg: str = "0"):
    if _EM_BREAKER.is_open():
        return []

    secid = ("1." if exchange == "sh" else "0.") + code
    params = {
        "secid": secid, "fields1": "f1,f2,f3",
        "fields2": "f51,f53",
        "klt": "101", "fqt": "0", "beg": beg, "end": "20500101", "lmt": "1000000",
    }

    def _parse(j):
        data = (j or {}).get("data")
        if data is None:
            return None
        out = []
        for row in data.get("klines", []) or []:
            parts = row.split(",")
            if len(parts) >= 2:
                try:
                    out.append([parts[0], float(parts[1])])
                except ValueError:
                    continue
        return out

    for attempt in range(1, 3):
        try:
            r = em_get(_EM_KLINE_URL, params=params, headers=_EM_HEADERS, timeout=_EM_TIMEOUT)
            res = _parse(r.json())
            if res is not None:
                _EM_BREAKER.record_success()
                return res
        except _EastmoneyBlockedError as exc:
            _EM_BREAKER.trip(str(exc))
            return []
        except Exception:  # noqa
            _reset_thread_session("em")
        if attempt == 2:
            try:
                qs = "&".join(f"{k}={v}" for k, v in params.items())
                cmd = [
                    "curl", "-sS", "--http1.1",
                    "--connect-timeout", "6",
                    "--max-time", "14",
                    "-H", f"User-Agent: {UA}", "-H", "Referer: https://quote.eastmoney.com/",
                    f"{_EM_KLINE_URL}?{qs}",
                ]
                out = subprocess.run(cmd, capture_output=True, timeout=18)
                if out.returncode == 0 and out.stdout:
                    res = _parse(json.loads(out.stdout.decode("utf-8", errors="replace")))
                    if res is not None:
                        _EM_BREAKER.record_success()
                        return res
            except Exception:  # noqa
                pass
        else:
            time.sleep(0.8 * attempt + random.uniform(0.05, 0.2))

    _EM_BREAKER.record_failure()
    log.warning("东财 K 线重试(含 curl)失败：%s", secid)
    return []


def fetch_kline_sina_closes(code: str, exchange: str, beg: str = "0"):
    need = _SINA_KLINE_MAX
    if beg and beg != "0":
        try:
            days = (datetime.now(_CN_TZ).date() - datetime.strptime(beg, "%Y%m%d").date()).days
            need = min(_SINA_KLINE_MAX, max(30, int(days * 0.75) + 10))
        except ValueError:
            pass
    rows = fetch_kline(code, datalen=need, exchange=exchange)
    out = []
    for r in rows:
        day = str(r.get("day", ""))[:10]
        try:
            close = float(r["close"])
        except (KeyError, TypeError, ValueError):
            continue
        if day:
            out.append([day, close])
    out.sort(key=lambda x: x[0])
    return out


def fetch_close_series(code: str, exchange: str, beg: str = "0"):
    """按 PRICE_SOURCE_ORDER 顺序容错获取收盘价序列，返回 (series, source_name)。"""
    for src in PRICE_SOURCE_ORDER:
        if src == "tencent":
            series = fetch_kline_tencent(code, exchange, beg=beg)
            if series:
                return series, "tencent"
        elif src == "em":
            if not _EM_BREAKER.is_open():
                series = fetch_kline_em(code, exchange, beg=beg)
                if series:
                    return series, "em"
        elif src == "sina":
            if not PRICE_FALLBACK_SINA:
                continue
            alt = fetch_kline_sina_closes(code, exchange, beg=beg)
            if alt:
                log.info("收盘价转新浪兜底：%s 取到 %d 点（%s→%s）", code, len(alt), alt[0][0], alt[-1][0])
                return alt, "sina"
    return [], ""
