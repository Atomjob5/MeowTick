# -*- coding: utf-8 -*-
"""
数据源抓取（纯 requests + 正则 + json，ETF 专用精简版）

覆盖：
  - 上交所 ETF 份额（含名称）           SSE commonQuery
  - 深交所 ETF 列表（含拟合指数、规模）  SZSE ShowReport + EM 兜底
  - 深交所 ETF 逐日历史份额             SZSE fund_jjgm
  - 新浪财经 十大持有人 + 报告期列表     Sina CaihuiFundInfoService
  - 东方财富 日 K（主源） + 新浪兜底     EM push2his / Sina getKLineData
"""
import re
import json
import time
import logging
import subprocess
from datetime import datetime, timedelta, timezone

import requests
import urllib3

from config import (
    SSE_SHARE_URL, SZSE_LIST_URL, SINA_HOLDER_PAGE, SINA_HOLDER_API,
    SINA_KLINE_URL, UA, REQUEST_TIMEOUT, MAX_RETRIES, PRICE_FALLBACK_SINA,
)

_CN_TZ = timezone(timedelta(hours=8))

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
log = logging.getLogger("sources")

_SSE_HEADERS = {"Referer": "https://www.sse.com.cn/", "User-Agent": UA}
_SZSE_HEADERS = {
    "User-Agent": UA,
    "Referer": "https://www.szse.cn/market/product/list/etfList/index.html",
    "Accept": "application/json, text/javascript, */*; q=0.01",
}
_SINA_HEADERS = {"User-Agent": UA, "Referer": "https://finance.sina.com.cn/"}


def exchange_prefix(code: str) -> str:
    """沪 sh / 深 sz 前缀判断。"""
    return "sz" if code.startswith(("15", "16")) else "sh"


# ==================================================================
# 上交所份额
# ==================================================================
_SSE_SESSION = None


def _sse_session():
    global _SSE_SESSION
    if _SSE_SESSION is None:
        s = requests.Session()
        s.headers.update(_SSE_HEADERS)
        try:
            s.get("https://www.sse.com.cn/", timeout=REQUEST_TIMEOUT, verify=False)
        except Exception:  # noqa
            pass
        _SSE_SESSION = s
    return _SSE_SESSION


def _sse_get_json(url: str):
    global _SSE_SESSION
    sess = _sse_session()
    last = None
    for attempt in range(1, MAX_RETRIES + 2):
        try:
            r = sess.get(url, timeout=REQUEST_TIMEOUT, verify=False)
            if r.text.strip():
                return r.json()
            last = "空响应体"
        except Exception as e:  # noqa
            last = e
        if attempt == 2:
            _SSE_SESSION = None
            sess = _sse_session()
        time.sleep(1.2 * attempt)
    try:
        ck = "; ".join(f"{k}={v}" for k, v in sess.cookies.get_dict().items())
        cmd = [
            "curl", "-s", "--max-time", str(REQUEST_TIMEOUT + 10),
            "-H", f"User-Agent: {UA}", "-H", "Referer: https://www.sse.com.cn/",
        ]
        if ck:
            cmd += ["-H", f"Cookie: {ck}"]
        cmd.append(url)
        out = subprocess.run(cmd, capture_output=True, timeout=REQUEST_TIMEOUT + 15)
        if out.returncode == 0 and out.stdout.strip():
            return json.loads(out.stdout.decode("utf-8", errors="replace"))
    except Exception as e:  # noqa
        last = e
    log.warning("上交所请求失败（含 curl+cookie 兜底）：%s | %s", url[:80], last)
    return {}


def fetch_sse_shares(date_str: str) -> dict:
    """抓取某日全部上交所 ETF 份额，返回 {code: {"name": str, "share": float(份)}}。"""
    url = SSE_SHARE_URL.format(date=date_str)
    rows = _sse_get_json(url)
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
    return out


def fetch_sse_shares_latest(max_lookback: int = 12):
    """从今天往回找最近一个有数据的交易日。返回 (date_str, {code: {...}})。"""
    for i in range(1, max_lookback + 1):
        d = datetime.now(_CN_TZ).date() - timedelta(days=i)
        ds = d.strftime("%Y-%m-%d")
        data = fetch_sse_shares(ds)
        if data:
            log.info("上交所份额：最新交易日 %s，共 %d 只 ETF", ds, len(data))
            return ds, data
        log.info("上交所份额：%s 无数据（非交易日？）", ds)
    return None, {}


# ==================================================================
# 深交所列表（含拟合指数、规模）
# ==================================================================
_RE_U = re.compile(r"<u>(.*?)</u>")
_SZSE_SESSION = None
_SZSE_RETRIES = 5


def _szse_session():
    global _SZSE_SESSION
    if _SZSE_SESSION is None:
        s = requests.Session()
        s.headers.update(_SZSE_HEADERS)
        try:
            s.get(
                "https://www.szse.cn/market/product/list/etfList/index.html",
                timeout=REQUEST_TIMEOUT,
            )
        except Exception:  # noqa
            pass
        _SZSE_SESSION = s
    return _SZSE_SESSION


def _szse_get_json(url, params, tag):
    global _SZSE_SESSION
    sess = _szse_session()
    for attempt in range(1, _SZSE_RETRIES + 1):
        try:
            r = sess.get(url, params=params, timeout=REQUEST_TIMEOUT)
            return r.json()
        except Exception as e:  # noqa
            if attempt == _SZSE_RETRIES:
                log.warning("深交所 %s 第 %d 次仍失败：%s", tag, attempt, e)
            else:
                time.sleep(0.8 * attempt)
            if attempt == 2:
                _SZSE_SESSION = None
                sess = _szse_session()
    return None


_EM_CLIST_URL = "https://push2.eastmoney.com/api/qt/clist/get"
_EM_CLIST_HEADERS = {"User-Agent": UA, "Referer": "https://quote.eastmoney.com/"}
_EM_ETF_FS = "b:MK0021,b:MK0022,b:MK0024,b:MK0827"


def _fetch_szse_list_em() -> dict:
    out = {}
    for pn in range(1, 20):
        j = None
        for attempt in range(1, MAX_RETRIES + 1):
            try:
                r = requests.get(
                    _EM_CLIST_URL,
                    headers=_EM_CLIST_HEADERS,
                    timeout=REQUEST_TIMEOUT,
                    params={
                        "pn": str(pn), "pz": "100", "po": "1", "fid": "f12",
                        "fs": _EM_ETF_FS, "fields": "f1,f2,f12,f13,f14,f20",
                    },
                )
                j = r.json()
                break
            except Exception:  # noqa
                time.sleep(0.8 * attempt)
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
_SZSE_FUND_HEADERS = {"User-Agent": UA, "Referer": "https://fund.szse.cn/"}


def fetch_szse_shares_history(code, start, end):
    """深市 ETF 在 [start, end] 区间的历史逐日份额，返回 [[date, share(份)], ...]。"""
    out = []
    page = 1
    total_pages = None
    while True:
        params = {
            "SHOWTYPE": "JSON", "CATALOGID": "fund_jjgm", "TABKEY": "tab1",
            "txtDm": code, "txtStart": start, "txtEnd": end, "PAGENO": str(page),
        }
        blocks = None
        for attempt in range(1, MAX_RETRIES + 1):
            try:
                r = requests.get(
                    _SZSE_FUND_URL, params=params,
                    headers=_SZSE_FUND_HEADERS, timeout=REQUEST_TIMEOUT,
                )
                blocks = r.json()
                break
            except Exception:  # noqa
                time.sleep(0.6 * attempt)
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


# ==================================================================
# 新浪 十大持有人
# ==================================================================
_RE_OPTION = re.compile(r'<option\s+value="([0-9]{4}-[0-9]{2}-[0-9]{2})"')


def fetch_report_dates(code: str):
    """返回可用报告期列表（新->旧）。"""
    url = SINA_HOLDER_PAGE.format(code=code)
    try:
        r = requests.get(url, headers=_SINA_HEADERS, timeout=REQUEST_TIMEOUT)
        r.encoding = "gbk"
        return _RE_OPTION.findall(r.text)
    except Exception:  # noqa
        return []


def fetch_holders(code: str, report_date: str):
    """返回某报告期十大持有人：[{"rank","name","amount"(份),"ratio"(%)}...]。"""
    params = {"symbol": code, "date": report_date}
    headers = {**_SINA_HEADERS, "Referer": SINA_HOLDER_PAGE.format(code=code)}
    try:
        r = requests.get(SINA_HOLDER_API, params=params, headers=headers, timeout=REQUEST_TIMEOUT)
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
# 收盘价：东财主源 + 新浪兜底
# ==================================================================
_RE_KDATA = re.compile(r"var\s+_data\s*=\s*\((\[.*?\])\)", re.DOTALL)
_EM_KLINE_URL = "https://push2his.eastmoney.com/api/qt/stock/kline/get"
_EM_HEADERS = {"User-Agent": UA, "Referer": "https://quote.eastmoney.com/"}
_SINA_KLINE_MAX = 1023


def fetch_kline(code: str, datalen: int = 120, exchange: str = None):
    prefix = exchange if exchange in ("sh", "sz") else exchange_prefix(code)
    url = SINA_KLINE_URL.format(prefix=prefix, code=code, datalen=datalen)
    try:
        r = requests.get(url, headers=_SINA_HEADERS, timeout=REQUEST_TIMEOUT)
        m = _RE_KDATA.search(r.text)
        if not m:
            return []
        return json.loads(m.group(1))
    except Exception:  # noqa
        return []


def fetch_kline_em(code: str, exchange: str, beg: str = "0"):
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

    for attempt in range(1, MAX_RETRIES + 1):
        try:
            r = requests.get(_EM_KLINE_URL, params=params, headers=_EM_HEADERS, timeout=REQUEST_TIMEOUT)
            res = _parse(r.json())
            if res is not None:
                return res
        except Exception:  # noqa
            pass
        try:
            qs = "&".join(f"{k}={v}" for k, v in params.items())
            cmd = [
                "curl", "-s", "--max-time", str(REQUEST_TIMEOUT),
                "-H", f"User-Agent: {UA}", "-H", "Referer: https://quote.eastmoney.com/",
                f"{_EM_KLINE_URL}?{qs}",
            ]
            out = subprocess.run(cmd, capture_output=True, timeout=REQUEST_TIMEOUT + 5)
            if out.returncode == 0 and out.stdout:
                res = _parse(json.loads(out.stdout.decode("utf-8", errors="replace")))
                if res is not None:
                    return res
        except Exception:  # noqa
            pass
        time.sleep(1.2 * attempt + 0.3)
    log.warning("东财 K 线多次重试(含 curl)仍失败：%s", secid)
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
    series = fetch_kline_em(code, exchange, beg=beg)
    if series or not PRICE_FALLBACK_SINA:
        return (series, "em") if series else ([], "")
    alt = fetch_kline_sina_closes(code, exchange, beg=beg)
    if alt:
        log.info("收盘价转新浪兜底：%s 取到 %d 点（%s→%s）", code, len(alt), alt[0][0], alt[-1][0])
        return alt, "sina"
    return [], ""
