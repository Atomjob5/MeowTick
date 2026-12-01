# -*- coding: utf-8 -*-
"""
数据源抓取（纯 requests + 正则 + json，ETF 专用加固版）

覆盖：
  - 上交所 ETF 份额（含名称）           SSE commonQuery（线程隔离 Session + 快速熔断 + 传输错误区分）
  - 深交所 ETF 列表（含拟合指数、规模）  SZSE ShowReport + EM 兜底
  - 深交所 ETF 逐日历史份额             SZSE fund_jjgm + 交易日基准兜底
  - 新浪财经 十大持有人 + 报告期列表     Sina CaihuiFundInfoService（带退避重试）
  - 东方财富 日 K（主源 + 熔断器） + 新浪兜底  EM push2his / Sina getKLineData
"""
import re
import json
import time
import random
import logging
import threading
import subprocess
from datetime import datetime, timedelta, timezone

import requests
from requests.adapters import HTTPAdapter
import urllib3

from config import (
    SSE_SHARE_URL, SZSE_LIST_URL, SINA_HOLDER_PAGE, SINA_HOLDER_API,
    SINA_KLINE_URL, UA, CONNECT_TIMEOUT, READ_TIMEOUT, REQUEST_TIMEOUT,
    MAX_RETRIES, PRICE_FALLBACK_SINA,
)

_CN_TZ = timezone(timedelta(hours=8))

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
log = logging.getLogger("sources")

_TIMEOUT = (CONNECT_TIMEOUT, READ_TIMEOUT)
_EM_TIMEOUT = (min(CONNECT_TIMEOUT, 6), min(READ_TIMEOUT, 12))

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

_THREAD_LOCAL = threading.local()
_STATE_LOCK = threading.Lock()
_LAST_SSE_ERROR = ""


def exchange_prefix(code: str) -> str:
    """沪 sh / 深 sz 前缀判断。"""
    return "sz" if code.startswith(("15", "16")) else "sh"


def _get_thread_session(kind: str, headers: dict, warmup_url: str = None, verify: bool = True) -> requests.Session:
    attr = f"session_{kind}"
    sess = getattr(_THREAD_LOCAL, attr, None)
    if sess is None:
        sess = requests.Session()
        adapter = HTTPAdapter(pool_connections=4, pool_maxsize=4)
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
    """线程安全连续失败熔断器，避免主源长时间不可用时每只标的重复等待超时。"""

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

    def reset(self):
        with self._lock:
            self._failures = 0
            self._open_until = 0.0


_EM_BREAKER = _CircuitBreaker("东财K线", threshold=3, cooldown_sec=180.0)


def reset_source_breakers():
    """在每个任务开始前重置熔断器与错误状态。"""
    global _LAST_SSE_ERROR
    _EM_BREAKER.reset()
    with _STATE_LOCK:
        _LAST_SSE_ERROR = ""


def get_last_sse_error() -> str:
    with _STATE_LOCK:
        return _LAST_SSE_ERROR


def _set_last_sse_error(msg: str):
    global _LAST_SSE_ERROR
    with _STATE_LOCK:
        _LAST_SSE_ERROR = msg


# ==================================================================
# 上交所份额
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


def fetch_sse_shares_with_status(date_str: str):
    """抓取某日全部上交所 ETF 份额，返回 (shares_dict, transport_ok, err_msg)。"""
    url = SSE_SHARE_URL.format(date=date_str)
    rows, transport_ok, err_msg = _sse_get_json(url)
    if not transport_ok:
        return {}, False, err_msg
    out = {}
    for item in (rows.get("result", []) if isinstance(rows, dict) else []):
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


def fetch_sse_shares_latest(max_lookback: int = 12):
    """从昨天往回找最近一个有数据的交易日（跳过周六日 + 连续传输失败快速熔断）。"""
    consecutive_transport_errors = 0
    for i in range(1, max_lookback + 1):
        d = datetime.now(_CN_TZ).date() - timedelta(days=i)
        if d.weekday() >= 5:
            continue
        ds = d.strftime("%Y-%m-%d")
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
        log.info("上交所份额：%s 无数据（非交易日？）", ds)
    return None, {}


# ==================================================================
# 深交所列表（含拟合指数、规模）
# ==================================================================
_RE_U = re.compile(r"<u>(.*?)</u>")
_SZSE_RETRIES = 4


def _szse_get_json(url, params, tag):
    warmup = "https://www.szse.cn/market/product/list/etfList/index.html"
    sess = _get_thread_session("szse", _SZSE_HEADERS, warmup_url=warmup)
    for attempt in range(1, _SZSE_RETRIES + 1):
        try:
            r = sess.get(url, params=params, timeout=_TIMEOUT)
            return r.json()
        except Exception as e:  # noqa
            if attempt == _SZSE_RETRIES:
                log.warning("深交所 %s 第 %d 次仍失败：%s", tag, attempt, e)
            else:
                time.sleep(0.7 * attempt + random.uniform(0.05, 0.2))
            _reset_thread_session("szse")
            sess = _get_thread_session("szse", _SZSE_HEADERS, warmup_url=warmup)
    return None


_EM_CLIST_URL = "https://push2.eastmoney.com/api/qt/clist/get"
_EM_CLIST_HEADERS = {"User-Agent": UA, "Referer": "https://quote.eastmoney.com/"}
_EM_ETF_FS = "b:MK0021,b:MK0022,b:MK0024,b:MK0827"


def _fetch_szse_list_em() -> dict:
    out = {}
    sess = _get_thread_session("em", _EM_CLIST_HEADERS)
    for pn in range(1, 20):
        j = None
        for attempt in range(1, MAX_RETRIES + 1):
            try:
                r = sess.get(
                    _EM_CLIST_URL,
                    headers=_EM_CLIST_HEADERS,
                    timeout=_EM_TIMEOUT,
                    params={
                        "pn": str(pn), "pz": "100", "po": "1", "fid": "f12",
                        "fs": _EM_ETF_FS, "fields": "f1,f2,f12,f13,f14,f20",
                    },
                )
                j = r.json()
                break
            except Exception:  # noqa
                _reset_thread_session("em")
                sess = _get_thread_session("em", _EM_CLIST_HEADERS)
                time.sleep(0.6 * attempt + random.uniform(0.05, 0.2))
        diff = ((j or {}).get("data") or {}).get("diff") or []
        if isinstance(diff, dict):
            diff = list(diff.values())
        if not diff:
            break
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
        time.sleep(0.15)
    log.info("EM 兜底深市 ETF：%d 只", len(out))
    return out


def fetch_szse_list() -> dict:
    """抓取深交所全部 ETF，返回 {code: {"name","index_name","share"}}。"""
    out = {}
    page = 1
    total_pages = None
    while True:
        params = {
            "SHOWTYPE": "JSON", "CATALOGID": "1945", "TABKEY": "tab1",
            "PAGENO": str(page), "random": "0.123",
        }
        blocks = _szse_get_json(SZSE_LIST_URL, params, f"列表第 {page} 页")
        if blocks is None:
            if page >= (total_pages or 1):
                break
            page += 1
            continue
        if not blocks:
            break
        blk = blocks[0]
        meta = blk.get("metadata", {})
        if total_pages is None:
            total_pages = int(meta.get("pagecount", 1))
        for row in blk.get("data", []):
            code_m = _RE_U.search(row.get("sys_key", ""))
            name_m = _RE_U.search(row.get("kzjcurl", ""))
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
        log.info("深交所列表：第 %d/%s 页，累计 %d 只", page, total_pages, len(out))
        if page >= (total_pages or 1):
            break
        page += 1
        time.sleep(0.1)
    if not out:
        log.warning("深交所列表为空，回退东方财富(EM)兜底深市 ETF")
        out = _fetch_szse_list_em()
    return out


# ==================================================================
# 深交所 ETF 历史逐日份额（fund_jjgm）
# ==================================================================
_SZSE_FUND_URL = "https://fund.szse.cn/api/report/ShowReport/data"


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
                r = sess.get(_SZSE_FUND_URL, params=params, timeout=_TIMEOUT)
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


def fetch_latest_trade_date_fallback() -> str | None:
    """当 SSE 不可达时，通过深市基准 ETF 近 14 天份额序列反推最新 T+1 交易日。"""
    end_d = datetime.now(_CN_TZ).date() - timedelta(days=1)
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
# 收盘价：东财主源（含熔断器） + 新浪兜底
# ==================================================================
_RE_KDATA = re.compile(r"var\s+_data\s*=\s*\((\[.*?\])\)", re.DOTALL)
_EM_KLINE_URL = "https://push2his.eastmoney.com/api/qt/stock/kline/get"
_SINA_KLINE_MAX = 1023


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

    sess = _get_thread_session("em", _EM_HEADERS)
    for attempt in range(1, 3):
        try:
            r = sess.get(_EM_KLINE_URL, params=params, headers=_EM_HEADERS, timeout=_EM_TIMEOUT)
            res = _parse(r.json())
            if res is not None:
                _EM_BREAKER.record_success()
                return res
        except Exception:  # noqa
            _reset_thread_session("em")
            sess = _get_thread_session("em", _EM_HEADERS)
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
    if not _EM_BREAKER.is_open():
        series = fetch_kline_em(code, exchange, beg=beg)
        if series:
            return series, "em"
        if not PRICE_FALLBACK_SINA:
            return [], ""
    elif not PRICE_FALLBACK_SINA:
        return [], ""

    alt = fetch_kline_sina_closes(code, exchange, beg=beg)
    if alt:
        log.info("收盘价转新浪兜底：%s 取到 %d 点（%s→%s）", code, len(alt), alt[0][0], alt[-1][0])
        return alt, "sina"
    return [], ""
