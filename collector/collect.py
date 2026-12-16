# -*- coding: utf-8 -*-
"""
MeowTick 采集主程序（100% 沿用 H-Jett/etf-radar 口径，写入 Supabase Postgres）。
"""
import os
import sys
import time
import random
import logging
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from concurrent.futures import ThreadPoolExecutor, as_completed, TimeoutError as FutTimeout

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import requests
import config as C
from config import is_nt_holder, normalize_nt_group
from industry import classify, is_bond_or_money_etf, INDUSTRY_ORDER
import sources as S
import signals as SIG
from supabase_sync import SupabaseStore

CN_TZ = timezone(timedelta(hours=8))
SKIP = "skip"
RETRY = "retry"
CONTINUE = "continue"

log = logging.getLogger("collect")


def setup_logging():
    os.makedirs(C.LOG_DIR, exist_ok=True)
    logfile = os.path.join(C.LOG_DIR, "collect.log")
    fmt = "%(asctime)s [%(levelname)s] %(message)s"
    logging.basicConfig(
        level=logging.INFO,
        format=fmt,
        datefmt="%H:%M:%S",
        handlers=[
            logging.StreamHandler(sys.stdout),
            logging.FileHandler(logfile, encoding="utf-8"),
        ],
    )
    return logging.getLogger("collect")


def init_logging():
    global log
    log = setup_logging()
    return log


def now_cn():
    return datetime.now(CN_TZ).strftime("%Y-%m-%d %H:%M:%S")


# ------------------------------------------------------------------
# 运行报告 & 时间预算
# ------------------------------------------------------------------
RUN = None
RUN_TASK_ID = None
RUN_RESULT = None
_STATS_PREFIX = ""
_DEADLINE = None
_TRUNCATED = set()


def _stat_key(key):
    return f"{_STATS_PREFIX}{key}" if _STATS_PREFIX else key


def run_start(mode, task_id=None):
    global RUN, RUN_TASK_ID, RUN_RESULT, _STATS_PREFIX
    RUN = {"mode": mode, "t0": time.time(), "warnings": [], "errors": [], "stats": {}}
    RUN_TASK_ID = task_id
    RUN_RESULT = None
    _STATS_PREFIX = ""


def get_run_result():
    return RUN_RESULT


def run_warn(msg):
    log.warning(msg)
    if RUN is not None:
        RUN["warnings"].append(msg)


def run_err(msg):
    log.error(msg)
    if RUN is not None:
        RUN["errors"].append(msg)


def _now_time_cn():
    return datetime.now(CN_TZ).strftime("%H:%M:%S")


def _report_step(store, key, title, status="running", detail=None, heartbeat=True):
    """记录任务执行阶段并按需上报 heartbeat_collector_task，供 iOS 端竖向步骤条实时展示。"""
    if RUN is None:
        return
    steps = RUN["stats"].setdefault("steps", [])
    at = _now_time_cn()
    entry = {"key": key, "title": title, "status": status, "at": at}
    if detail:
        entry["detail"] = str(detail)

    replaced = False
    for i, item in enumerate(steps):
        if item.get("key") == key:
            steps[i] = entry
            replaced = True
            break
    if not replaced:
        steps.append(entry)

    if heartbeat and RUN_TASK_ID is not None and hasattr(store, "heartbeat_task"):
        try:
            store.heartbeat_task(RUN_TASK_ID, stats=dict(RUN["stats"]))
        except Exception as exc:  # noqa
            log.debug("heartbeat_task(%s) 忽略异常: %s", key, exc)


def _format_price_source_summary(stats, total):
    parts = []
    if stats.get("price_from_tdx"):
        parts.append(f"盘后包 {stats['price_from_tdx']}")
    if stats.get("price_from_tencent"):
        parts.append(f"腾讯 {stats['price_from_tencent']}")
    if stats.get("price_from_em"):
        parts.append(f"东财 {stats['price_from_em']}")
    if stats.get("price_from_sina"):
        parts.append(f"新浪 {stats['price_from_sina']}")
    ok = stats.get("price_ok", 0)
    if parts:
        return f"{' / '.join(parts)}（{ok}/{total}）"
    return f"已采集 {ok}/{total}"


def start_budget(sec=None):
    global _DEADLINE
    _TRUNCATED.clear()
    sec = C.RUN_BUDGET_SEC if sec is None else sec
    _DEADLINE = (time.time() + sec) if sec and sec > 0 else None
    if _DEADLINE:
        log.info("本次运行时间预算 %gs（%.1f 分钟）", sec, sec / 60.0)
    else:
        log.info("本次运行不限时（无时间预算）")


def budget_left():
    return None if _DEADLINE is None else _DEADLINE - time.time()


def budget_out(stage):
    left = budget_left()
    if left is None or left > 0:
        return False
    if stage not in _TRUNCATED:
        _TRUNCATED.add(stage)
        run_warn(f"超出运行时间预算：{stage} 本次跳过（下次运行幂等补齐）")
    return True


def was_truncated(*stages):
    return bool(_TRUNCATED & set(stages)) if stages else bool(_TRUNCATED)


def drain_futures(futs, stage):
    total = len(futs)
    done = 0
    try:
        for fut in as_completed(futs, timeout=budget_left()):
            done += 1
            yield done, total, fut
    except FutTimeout:
        pending = [f for f in futs if not f.done()]
        for f in pending:
            f.cancel()
        _TRUNCATED.add(stage)
        run_warn(f"超出运行时间预算：{stage} 只完成 {done}/{total}，剩余 {len(pending)} 项本次跳过")


def _record_run(
    store,
    trade_date,
    num_nt_etfs=None,
    num_industries=None,
    rescan=False,
    old_meta=None,
    override_status=None,
):
    global RUN_RESULT
    warnings = list(RUN["warnings"]) if RUN else []
    errors = list(RUN["errors"]) if RUN else []
    level = override_status or ("error" if errors else ("warning" if warnings else "ok"))
    old_td = (old_meta or {}).get("trade_date")
    is_new_td = bool(trade_date and old_td and str(trade_date) != str(old_td))
    duration_sec = round(time.time() - RUN["t0"], 1) if RUN else None
    stats = dict(RUN["stats"]) if RUN else {}

    RUN_RESULT = {
        "status": level,
        "trade_date": trade_date,
        "is_new_trading_day": is_new_td,
        "num_nt_etfs": num_nt_etfs,
        "num_industries": num_industries,
        "report_rescan": bool(rescan),
        "duration_sec": duration_sec,
        "warnings": warnings,
        "errors": errors,
        "stats": stats,
    }
    if RUN_TASK_ID is not None:
        return level

    raw_mode = RUN["mode"] if RUN else "daily_sync"
    mapped_type = C.TASK_TYPE_ALIASES.get(raw_mode, raw_mode)
    if mapped_type not in C.TASK_TYPES:
        mapped_type = "daily_sync"
    row = {
        "run_at": datetime.now(CN_TZ).isoformat(),
        "run_at_cn": now_cn(),
        "mode": raw_mode,
        "task_type": mapped_type,
        "trigger_source": "cli",
        "status": level,
        "trade_date": trade_date,
        "is_new_trading_day": is_new_td,
        "num_nt_etfs": num_nt_etfs,
        "num_industries": num_industries,
        "report_rescan": bool(rescan),
        "duration_sec": duration_sec,
        "warnings_json": warnings,
        "errors_json": errors,
        "stats_json": stats,
    }
    try:
        store.insert_collector_run(row)
    except Exception as exc:  # noqa
        log.warning("写入 collector_runs 失败: %s", exc)
    return level


def write_run_error(msg, dry_run=False):
    if RUN is None:
        run_start("?")
    run_err(msg)
    try:
        store = SupabaseStore(dry_run=dry_run)
        _record_run(store, None, old_meta=store.get_meta())
    except Exception:  # noqa
        pass


def succeeded_today(dry_run=False):
    try:
        store = SupabaseStore(dry_run=dry_run)
        today = datetime.now(CN_TZ).strftime("%Y-%m-%d")
        return store.succeeded_today(today)
    except Exception:  # noqa
        return False


def _is_manual_trigger(task=None, payload=None) -> bool:
    """判断本次任务是否属于手动触发（手动取最新含 T 日；定时维持 T-1 日）。"""
    payload = payload or {}
    if "include_today" in payload and payload["include_today"] is not None:
        val = payload["include_today"]
        if isinstance(val, bool):
            return val
        return str(val).strip().lower() in ("1", "true", "yes", "y", "on")
    if task is None:
        return True
    src = str((task or {}).get("trigger_source") or "schedule").strip().lower()
    return src in C.MANUAL_TRIGGER_SOURCES


def _fetch_sse_shares_latest(include_today: bool = False):
    if include_today:
        return S.fetch_sse_shares_latest(include_today=True)
    return S.fetch_sse_shares_latest()


def _fetch_latest_trade_date_fallback(include_today: bool = False):
    if include_today:
        return S.fetch_latest_trade_date_fallback(include_today=True)
    return S.fetch_latest_trade_date_fallback()


# ==================================================================
# 1. 全市场 ETF 基础信息（沪 + 深）
# ==================================================================
def build_etf_master(include_today: bool = False):
    trade_date, sse = _fetch_sse_shares_latest(include_today=include_today)
    szse = S.fetch_szse_list()
    master = {}
    for code, info in sse.items():
        master[code] = {
            "name": info["name"], "exchange": "sh",
            "index_name": "", "share": info["share"],
        }
    for code, info in szse.items():
        master[code] = {
            "name": info["name"], "exchange": "sz",
            "index_name": info.get("index_name", ""), "share": info["share"],
        }
    log.info("全市场 ETF：沪 %d + 深 %d = %d 只", len(sse), len(szse), len(master))
    if RUN is not None:
        RUN["stats"]["sse_etfs"] = len(sse)
        RUN["stats"]["szse_etfs"] = len(szse)
        RUN["stats"]["trade_date"] = trade_date
    if not sse:
        run_warn("上交所份额接口无数据（当日无行情或接口不可达）")
    if not szse:
        run_warn("深交所列表接口无数据/不完整")
    return trade_date, master


# ==================================================================
# 2. 扫描国家队候选
# ==================================================================
def scan_candidate(code):
    time.sleep(random.uniform(0, C.SCAN_DELAY))
    text = S.fetch_holder_page(code)
    if not text:
        return code, [], False
    dates = S._RE_OPTION.findall(text)
    hit = any(kw in text for kw in C.NT_KEYWORDS)
    return code, dates, hit


def find_candidates(codes):
    candidates = {}
    log.info("开始扫描 %d 只 ETF 的持有人页...", len(codes))
    with ThreadPoolExecutor(max_workers=C.SCAN_WORKERS) as ex:
        futs = {ex.submit(scan_candidate, c): c for c in codes}
        for done, total, fut in drain_futures(futs, "国家队候选扫描"):
            code, dates, hit = fut.result()
            if hit and dates:
                candidates[code] = dates
            if done % 200 == 0 or done == total:
                log.info("  扫描进度 %d/%d，累计候选 %d", done, total, len(candidates))
    log.info("候选国家队 ETF：%d 只", len(candidates))
    return candidates


# ==================================================================
# 3. 十大持有人明细
# ==================================================================
def build_nt_etf(code, dates, master):
    latest = dates[0]
    prev = dates[1] if len(dates) > 1 else None
    holders_latest = S.fetch_holders(code, latest)
    holders_prev = S.fetch_holders(code, prev) if prev else []
    time.sleep(random.uniform(0, C.SCAN_DELAY))

    prev_ratio_map = {h["name"]: h["ratio"] for h in holders_prev}
    prev_amt_map = {h["name"]: h["amount"] for h in holders_prev}

    nt_holders = []
    nt_amount = nt_ratio = 0.0
    for h in holders_latest:
        if not is_nt_holder(h["name"]):
            continue
        pr = prev_ratio_map.get(h["name"])
        nt_holders.append({
            "name": h["name"],
            "group": normalize_nt_group(h["name"]),
            "amount": h["amount"],
            "ratio": h["ratio"],
            "prev_ratio": pr,
            "is_new": pr is None,
            "delta_ratio": round(h["ratio"] - pr, 4) if pr is not None else None,
        })
        nt_amount += h["amount"]
        nt_ratio += h["ratio"]

    if not nt_holders:
        return None

    nt_amount_prev = sum(prev_amt_map.get(nh["name"], 0.0) for nh in nt_holders)
    nt_ratio_prev = sum((nh["prev_ratio"] or 0.0) for nh in nt_holders)

    info = master.get(code, {})
    name = info.get("name", "")
    industry = classify(name, info.get("index_name", ""))
    report_share = (nt_amount / (nt_ratio / 100.0)) if nt_ratio > 0 else 0.0

    return {
        "code": code,
        "name": name,
        "exchange": info.get("exchange", S.exchange_prefix(code)),
        "industry": industry,
        "index_name": info.get("index_name", ""),
        "total_share": info.get("share", 0.0),
        "report_share": report_share,
        "close": None,
        "nt_amount": nt_amount,
        "nt_amount_prev": nt_amount_prev,
        "nt_ratio": round(nt_ratio, 4),
        "nt_ratio_prev": round(nt_ratio_prev, 4),
        "nt_value": None,
        "is_new": all(nh["is_new"] for nh in nt_holders),
        "report_date": latest,
        "prev_report_date": prev,
        "nt_holders": sorted(nt_holders, key=lambda x: -x["amount"]),
        "all_holders": [
            {
                "rank": h["rank"],
                "name": h["name"],
                "amount": h["amount"],
                "ratio": h["ratio"],
                "is_nt": is_nt_holder(h["name"]),
            }
            for h in holders_latest
        ],
    }


def collect_nt_etfs(candidates, master):
    etfs = []
    log.info("拉取 %d 只候选 ETF 的十大持有人明细...", len(candidates))
    with ThreadPoolExecutor(max_workers=C.SCAN_WORKERS) as ex:
        futs = {ex.submit(build_nt_etf, c, d, master): c for c, d in candidates.items()}
        for done, total, fut in drain_futures(futs, "候选持有人明细"):
            try:
                rec = fut.result()
            except Exception as e:  # noqa
                rec = None
                log.warning("  %s 明细失败：%s", futs[fut], e)
            if rec:
                etfs.append(rec)
            if done % 50 == 0 or done == total:
                log.info("  明细进度 %d/%d，确认国家队 ETF %d", done, total, len(etfs))
    log.info("确认国家队 ETF：%d 只", len(etfs))
    if RUN is not None:
        RUN["stats"]["candidates"] = len(candidates)
        RUN["stats"]["nt_etfs"] = len(etfs)
    return etfs


# ==================================================================
# 4. 价格采集
# ==================================================================
def collect_prices(etfs, beg="0", cap_date=None):
    log.info("采集 %d 只 ETF 收盘价（beg=%s，截至 %s）...", len(etfs), beg, cap_date or "最新")

    def one(rec):
        series, src = S.fetch_close_series(rec["code"], rec["exchange"], beg=beg)
        if cap_date:
            series = [p for p in series if p[0] <= cap_date]
        time.sleep(random.uniform(0, C.SCAN_DELAY))
        if not series:
            return rec["code"], None, [], ""
        return rec["code"], series[-1][1], series, src

    price_series = {}
    src_count = Counter()
    with ThreadPoolExecutor(max_workers=C.PRICE_WORKERS) as ex:
        futs = {ex.submit(one, r): r for r in etfs}
        for done, total, fut in drain_futures(futs, "收盘价采集"):
            code, _close, series, src = fut.result()
            price_series[code] = series
            src_count[src] += 1
            if done % 30 == 0 or done == total:
                log.info(
                    "  价格进度 %d/%d（腾讯 %d / 东财 %d / 新浪 %d）",
                    done, total, src_count["tencent"], src_count["em"], src_count["sina"],
                )

    missing = []
    for rec in etfs:
        series = price_series.get(rec["code"], [])
        if series:
            close = series[-1][1]
        else:
            close = None
            missing.append(rec["code"])
        rec["close"] = close
        rec["nt_value"] = (rec["nt_amount"] * close) if close else None

    if RUN is not None:
        RUN["stats"][_stat_key("price_ok")] = len(etfs) - len(missing)
        RUN["stats"][_stat_key("price_total")] = len(etfs)
        for src_name in ("tencent", "em", "sina"):
            if src_count[src_name]:
                RUN["stats"][_stat_key(f"price_from_{src_name}")] = src_count[src_name]

    if missing and len(missing) == len(etfs):
        run_warn(f"收盘价全部数据源（腾讯/东财/新浪）均不可用：{len(missing)} 只 ETF 全部未取到")
    elif missing:
        log.info("  %d 只 ETF 本次未取到收盘价（用历史值）", len(missing))
    if src_count["sina"] >= max(5, len(etfs) // 10):
        run_warn(f"收盘价主源不可用，{src_count['sina']}/{len(etfs)} 只 ETF 走新浪兜底取回")
    return price_series


# ==================================================================
# 5. 份额历史回补
# ==================================================================
def backfill_share_history(etfs, trade_date, start_date, existing_by_code=None, prefetched_sse=None):
    sh_codes = {r["code"] for r in etfs if r["exchange"] == "sh"}
    hist = {r["code"]: [] for r in etfs}
    by_code = existing_by_code if existing_by_code is not None else {}

    end = datetime.strptime(trade_date, "%Y-%m-%d").date()
    start = datetime.strptime(start_date, "%Y-%m-%d").date()

    got = 0
    if sh_codes:
        all_dates = set().union(*by_code.values()) if by_code else set()
        lo = min(all_dates) if all_dates else None
        hi = max(all_dates) if all_dates else None
        empty = set()
        todo = []
        d = end
        while d >= start:
            ds = d.strftime("%Y-%m-%d")
            if all_dates and lo <= ds <= hi:
                if ds in all_dates and any(ds not in by_code.get(c, empty) for c in sh_codes):
                    todo.append(ds)
            else:
                cal_open = S.is_trading_day(ds)
                is_open = cal_open if cal_open is not None else (d.weekday() < 5)
                if is_open or ds in all_dates:
                    todo.append(ds)
            d -= timedelta(days=1)
        log.info("回补上交所份额：%d 只 ETF，%s→%s，需补 %d 天...", len(sh_codes), start_date, trade_date, len(todo))

        def fetch_day(ds):
            if prefetched_sse and ds in prefetched_sse:
                data = prefetched_sse[ds]
            else:
                data = S.fetch_sse_shares(ds)
            if not data:
                return None
            return ds, {c: data[c]["share"] for c in sh_codes if c in data}

        with ThreadPoolExecutor(max_workers=C.SHARE_BACKFILL_WORKERS) as ex:
            futs = {ex.submit(fetch_day, ds): ds for ds in todo}
            for done, total, fut in drain_futures(futs, "上交所份额回补"):
                res = fut.result()
                if res:
                    got += 1
                    ds, day = res
                    for code, sh in day.items():
                        hist[code].append([ds, sh])
                if done % 200 == 0 or done == total:
                    log.info("  补缺进度 %d/%d（有效交易日 %d）", done, total, got)

    sz_codes = [r["code"] for r in etfs if r["exchange"] == "sz"]
    if sz_codes:
        log.info("回补深交所份额：%d 只（fund_jjgm 历史逐日）...", len(sz_codes))

        def sz_one(code):
            have = by_code.get(code, set())
            pts = []
            w_end = end
            while w_end >= start:
                w_start = max(start, w_end - timedelta(days=150))
                for d, v in S.fetch_szse_shares_history(
                    code, w_start.strftime("%Y-%m-%d"), w_end.strftime("%Y-%m-%d")
                ):
                    if d not in have:
                        pts.append([d, v])
                w_end = w_start - timedelta(days=1)
            return code, pts

        with ThreadPoolExecutor(max_workers=6) as ex:
            futs = {ex.submit(sz_one, c): c for c in sz_codes}
            for done, total, fut in drain_futures(futs, "深交所份额回补"):
                code, pts = fut.result()
                hist[code].extend(pts)
                if done % 5 == 0 or done == total:
                    log.info("  深市份额 %d/%d", done, total)

    for c in hist:
        hist[c].sort(key=lambda x: x[0])
    log.info("份额回补完成，上交所新增 %d 个交易日", got)
    if RUN is not None:
        RUN["stats"][_stat_key("share_days_added")] = got
    return hist


# ==================================================================
# 5b. 历史报告期国家队持仓
# ==================================================================
def _scan_nt_periods(code):
    dates = S.fetch_report_dates(code)
    if C.HOLDER_HISTORY_MAX_PERIODS:
        dates = dates[: C.HOLDER_HISTORY_MAX_PERIODS]
    out = {}
    for d in dates:
        hs = S.fetch_holders(code, d)
        amt = sum(h["amount"] for h in hs if is_nt_holder(h["name"]))
        rat = sum(h["ratio"] for h in hs if is_nt_holder(h["name"]))
        if amt > 0 and rat > 0:
            out[d] = (amt, rat, amt / (rat / 100.0))
        time.sleep(random.uniform(0, C.SCAN_DELAY))
    return out


def collect_holder_period_rows(etfs):
    ind_of = {r["code"]: r["industry"] for r in etfs}
    name_of = {r["code"]: r["name"] for r in etfs}
    codes = [r["code"] for r in etfs]
    rows = []
    log.info("爬取 %d 只国家队 ETF 的全部历史报告期持有人...", len(codes))
    with ThreadPoolExecutor(max_workers=C.SCAN_WORKERS) as ex:
        futs = {ex.submit(_scan_nt_periods, c): c for c in codes}
        for done, total, fut in drain_futures(futs, "历史报告期持有人"):
            code = futs[fut]
            try:
                per = fut.result()
            except Exception:  # noqa
                per = {}
            for d, (amt, rat, rshare) in per.items():
                rows.append({
                    "code": code,
                    "report_date": d,
                    "name": name_of.get(code, ""),
                    "industry": ind_of.get(code, "其他主题"),
                    "nt_amount": round(amt),
                    "nt_ratio": round(rat, 2),
                    "report_share": round(rshare),
                })
            if done % 20 == 0 or done == total:
                log.info("  报告期进度 %d/%d", done, total)
    return rows


# ==================================================================
# 6. 行业时间序列 & 快照聚合
# ==================================================================
def build_industry_timeseries(etfs, share_hist):
    share_map = {c: dict(s) for c, s in share_hist.items()}
    all_dates = set()
    for s in share_map.values():
        all_dates.update(s.keys())
    dates = sorted(all_dates)
    if not dates:
        return {"dates": [], "industries": {}}

    ind_members = defaultdict(list)
    for r in etfs:
        if len(share_map.get(r["code"], {})) >= 1:
            ind_members[r["industry"]].append(r)

    out = {}
    for ind, members in ind_members.items():
        daily = [r for r in members if len(share_map.get(r["code"], {})) >= C.MIN_DAILY_POINTS]
        ts_share = []
        for d in dates:
            tot = 0.0
            has = False
            for r in daily:
                sh = share_map.get(r["code"], {}).get(d)
                if sh is not None:
                    tot += sh
                    has = True
            ts_share.append(round(tot) if has else None)
        out[ind] = {
            "total_share": ts_share,
            "num_etfs": len(members),
            "daily_members": len(daily),
            "codes": [r["code"] for r in members],
        }
    return {"dates": dates, "industries": out}


def aggregate_industries(etfs):
    by_ind = {}
    for r in etfs:
        ind = r["industry"]
        b = by_ind.setdefault(ind, {
            "industry": ind,
            "num_etfs": 0,
            "nt_amount": 0.0,
            "nt_amount_prev": 0.0,
            "nt_value": 0.0,
            "total_share": 0.0,
            "report_share": 0.0,
            "_ratio_w": 0.0,
            "groups": {},
            "new_entries": 0,
        })
        b["num_etfs"] += 1
        b["nt_amount"] += r["nt_amount"]
        b["nt_amount_prev"] += r["nt_amount_prev"]
        b["nt_value"] += r["nt_value"] or 0.0
        b["total_share"] += r["total_share"] or 0.0
        b["report_share"] += r.get("report_share", 0.0)
        b["_ratio_w"] += r["nt_ratio"] * r["nt_amount"]
        if r["is_new"]:
            b["new_entries"] += 1
        for nh in r["nt_holders"]:
            g = nh["group"] or "其他"
            b["groups"][g] = b["groups"].get(g, 0.0) + nh["amount"]

    industries = []
    for ind, b in by_ind.items():
        b["nt_ratio"] = round(b["_ratio_w"] / b["nt_amount"], 2) if b["nt_amount"] else 0.0
        b.pop("_ratio_w", None)
        chg = b["nt_amount"] - b["nt_amount_prev"]
        b["amount_change"] = chg
        b["amount_change_pct"] = round(chg / b["nt_amount_prev"], 4) if b["nt_amount_prev"] else None
        b["groups"] = dict(sorted(b["groups"].items(), key=lambda kv: -kv[1]))
        b["order"] = INDUSTRY_ORDER.index(ind) if ind in INDUSTRY_ORDER else 999
        industries.append(b)

    industries.sort(key=lambda x: -(x["nt_value"] or x["nt_amount"]))
    return industries


def build_supabase_rows(
    trade_date,
    etfs,
    industries,
    price_series,
    share_hist,
    industry_ts,
    holder_periods_list,
    existing_id_map=None,
):
    """构建写入 Supabase 各表的规范化字典列表。"""
    prev_trade_date, anomaly_etf_count, total_net_flow = SIG.compute_etf_signals(
        etfs, share_hist, price_series, trade_date
    )
    anomaly_ind_count, _id_map = SIG.compute_industry_signals(
        industries, etfs, industry_ts, trade_date, existing_id_map=existing_id_map
    )

    rc = Counter(r["report_date"] for r in etfs if r.get("report_date"))
    pc = Counter(r["prev_report_date"] for r in etfs if r.get("prev_report_date"))
    report_date = rc.most_common(1)[0][0] if rc else None
    prev_report_date = pc.most_common(1)[0][0] if pc else None

    all_years = sorted({
        d[:4]
        for c in share_hist
        for d, _ in share_hist[c]
    } | {
        d[:4]
        for c in price_series
        for d, _ in price_series[c]
    })

    now_iso = datetime.now(CN_TZ).isoformat()
    meta_row = {
        "id": 1,
        "trade_date": trade_date,
        "prev_trade_date": prev_trade_date,
        "report_date": report_date,
        "prev_report_date": prev_report_date,
        "num_nt_etfs": len(etfs),
        "num_industries": len(industries),
        "total_nt_amount": sum(r["nt_amount"] for r in etfs),
        "total_nt_value": sum(r["nt_value"] or 0.0 for r in etfs),
        "anomaly_industry_count": anomaly_ind_count,
        "anomaly_etf_count": anomaly_etf_count,
        "net_flow_1d_yuan": total_net_flow,
        "industry_order": INDUSTRY_ORDER,
        "nt_groups": [g for g, _ in C.NT_GROUPS],
        "series_years": all_years,
        "holder_periods": sorted(set(holder_periods_list)),
        "generated_at": now_cn(),
        "generated_at_iso": now_iso,
    }

    industry_rows = [
        {
            "industry": ind["industry"],
            "id": ind["id"],
            "display_order": ind["display_order"],
            "num_etfs": ind["num_etfs"],
            "daily_members": ind["daily_members"],
            "nt_amount": ind["nt_amount"],
            "nt_amount_prev": ind["nt_amount_prev"],
            "nt_value": ind["nt_value"],
            "nt_ratio": ind["nt_ratio"],
            "total_share": ind["total_share"],
            "report_share": ind["report_share"],
            "amount_change": ind["amount_change"],
            "amount_change_pct": ind["amount_change_pct"],
            "new_entries": ind["new_entries"],
            "groups_json": ind["groups"],
            "delta_share_1d": ind["delta_share_1d"],
            "delta_share_1d_pct": ind["delta_share_1d_pct"],
            "est_net_flow_1d": ind["est_net_flow_1d"],
            "delta_share_5d_pct": ind["delta_share_5d_pct"],
            "sparkline_10d": ind["sparkline_10d"],
            "is_anomaly": ind["is_anomaly"],
            "anomaly_reason": ind["anomaly_reason"],
            "updated_at": now_iso,
        }
        for ind in industries
    ]

    etfs_sorted = sorted(etfs, key=lambda x: -(x["nt_value"] or x["nt_amount"]))
    etf_rows = []
    for r in etfs_sorted:
        code = r["code"]
        yrs = sorted(
            {d[:4] for d, _ in share_hist.get(code, [])}
            | {d[:4] for d, _ in price_series.get(code, [])}
        )
        etf_rows.append({
            "code": code,
            "name": r["name"],
            "exchange": r["exchange"],
            "industry": r["industry"],
            "index_name": r.get("index_name", ""),
            "close": r.get("close"),
            "total_share": r.get("total_share", 0.0),
            "report_share": r.get("report_share", 0.0),
            "nt_amount": r["nt_amount"],
            "nt_amount_prev": r["nt_amount_prev"],
            "nt_ratio": r["nt_ratio"],
            "nt_ratio_prev": r["nt_ratio_prev"],
            "nt_value": r.get("nt_value"),
            "is_new": bool(r.get("is_new", False)),
            "report_date": r.get("report_date"),
            "prev_report_date": r.get("prev_report_date"),
            "nt_holders_json": r["nt_holders"],
            "all_holders_json": r["all_holders"],
            "delta_share_1d": r["delta_share_1d"],
            "delta_share_1d_pct": r["delta_share_1d_pct"],
            "est_net_flow_1d": r["est_net_flow_1d"],
            "delta_share_5d_pct": r["delta_share_5d_pct"],
            "delta_share_20d_pct": r["delta_share_20d_pct"],
            "sparkline_10d": r["sparkline_10d"],
            "is_anomaly": r["is_anomaly"],
            "anomaly_tags": r["anomaly_tags"],
            "years": yrs,
            "updated_at": now_iso,
        })

    return meta_row, industry_rows, etf_rows


# ==================================================================
# 7. 主流程：Init / Daily / Deep History
# ==================================================================
def _merge_series_dicts(etfs, old_prices, old_shares, new_prices, new_shares, trade_date):
    price_series, share_hist = {}, {}
    for r in etfs:
        code = r["code"]
        pm = dict(old_prices.get(code, {}))
        sm = dict(old_shares.get(code, {}))
        for d, v in new_prices.get(code, []):
            if d <= trade_date:
                pm[d] = v
        for d, v in new_shares.get(code, []):
            if d <= trade_date:
                sm[d] = v
        price_series[code] = sorted(([d, v] for d, v in pm.items() if d <= trade_date), key=lambda x: x[0])
        share_hist[code] = sorted(([d, v] for d, v in sm.items() if d <= trade_date), key=lambda x: x[0])
        if r.get("close") is None and price_series[code]:
            r["close"] = price_series[code][-1][1]
            r["nt_value"] = (r["nt_amount"] * r["close"]) if r.get("nt_amount") else None
    return price_series, share_hist


def _series_upsert_rows(etfs, new_prices, new_shares, trade_date, merged_prices=None, merged_shares=None):
    """生成 PostgREST 批量 UPSERT 行；每行严格固定 4 个键（避免 PGRST102）并保留已有份额/收盘价。"""
    p_src = merged_prices if merged_prices is not None else new_prices
    s_src = merged_shares if merged_shares is not None else new_shares

    rows = []
    for r in etfs:
        code = r["code"]
        pm = {d: v for d, v in p_src.get(code, []) if d <= trade_date}
        sm = {d: v for d, v in s_src.get(code, []) if d <= trade_date}
        touched_dates = {
            d for d, _ in new_prices.get(code, []) if d <= trade_date
        } | {
            d for d, _ in new_shares.get(code, []) if d <= trade_date
        }
        for d in sorted(touched_dates):
            rows.append({
                "code": code,
                "trade_date": d,
                "close_price": pm.get(d),
                "total_share": sm.get(d),
            })
    return rows


def _trends_upsert_rows(industry_ts, only_since_date=None):
    dates = industry_ts.get("dates", [])
    rows = []
    for ind, info in industry_ts.get("industries", {}).items():
        for d, val in zip(dates, info["total_share"]):
            if val is None:
                continue
            if only_since_date and d < only_since_date:
                continue
            rows.append({
                "industry": ind,
                "trade_date": d,
                "total_share": val,
                "num_etfs": info["num_etfs"],
                "daily_members": info["daily_members"],
            })
    return rows


def _run_full_rescan_core(
    store,
    mode_name="full_init",
    task_id=None,
    start_date=None,
    no_holder_history=False,
    incomplete_status=SKIP,
    include_today=False,
):
    t0 = time.time()
    run_start(mode_name, task_id=task_id)
    S.reset_source_breakers()
    old_meta = store.get_meta()
    start_date = _clamp_start_date(start_date) if start_date else C.DEFAULT_START_DATE
    beg = start_date.replace("-", "")
    log.info("===== 全量/持有人重扫开始 [%s] %s（起始 %s）=====", mode_name, now_cn(), start_date)

    _report_step(store, "master", "获取全市场 ETF 列表", "running")
    trade_date, master = build_etf_master(include_today=include_today)
    if not master or not trade_date:
        sse_err = S.get_last_sse_error()
        if sse_err and RUN is not None:
            RUN["stats"]["sse_error"] = sse_err
        _report_step(store, "master", "获取全市场 ETF 列表", "error", sse_err or "交易所接口不可达", heartbeat=False)
        run_warn(f"交易所接口本次整体不可达（trade_date={trade_date}）→ 跳过/重试")
        _record_run(store, trade_date, old_meta=old_meta)
        return incomplete_status
    _report_step(store, "master", "获取全市场 ETF 列表", "done", f"行情日 {trade_date} · 共 {len(master)} 只")

    _report_step(store, "holders", "扫描国家队持有人", "running")
    candidates = find_candidates(list(master.keys()))
    etfs = collect_nt_etfs(candidates, master)
    if was_truncated("国家队候选扫描", "候选持有人明细"):
        _report_step(store, "holders", "扫描国家队持有人", "warning", "超出时间预算，跳过写盘", heartbeat=False)
        run_warn("全市场重扫未跑完 → 跳过写盘（避免 universe 不完整）")
        _record_run(store, trade_date, old_meta=old_meta)
        return incomplete_status
    if not etfs:
        _report_step(store, "holders", "扫描国家队持有人", "error", "未扫描到国家队 ETF", heartbeat=False)
        if incomplete_status == RETRY:
            run_warn("未扫描到国家队 ETF（疑似新浪持有人接口波动），保留旧快照并重试")
            _record_run(store, trade_date, old_meta=old_meta)
            return RETRY
        run_err("未发现国家队 ETF，终止（不写盘）")
        _record_run(store, trade_date, old_meta=old_meta)
        return False
    _report_step(store, "holders", "扫描国家队持有人", "done", f"确认 {len(etfs)} 只国家队 ETF")

    codes = [r["code"] for r in etfs]
    existing_by_code = store.get_existing_share_dates_by_code()
    old_prices, old_shares = store.get_series_for_codes(codes)
    _report_step(store, "prices", "采集收盘价", "running")
    tdx_closes = {}
    if C.TDX_DAILY_PACKAGE_ENABLED and any(
        len(old_prices.get(r["code"], {})) >= C.MIN_DAILY_POINTS for r in etfs
    ):
        tdx_closes = S.fetch_tdx_daily_closes(trade_date)

    tdx_etfs = [
        r for r in etfs
        if r["code"] in tdx_closes and len(old_prices.get(r["code"], {})) >= C.MIN_DAILY_POINTS
    ]
    tdx_code_set = {r["code"] for r in tdx_etfs}
    rest_etfs = [r for r in etfs if r["code"] not in tdx_code_set]

    new_prices = {}
    for r in tdx_etfs:
        close = tdx_closes[r["code"]]
        r["close"] = close
        r["nt_value"] = (r["nt_amount"] * close) if close else None
        new_prices[r["code"]] = [[trade_date, close]]

    if rest_etfs:
        new_prices.update(collect_prices(rest_etfs, beg=beg, cap_date=trade_date))
    if tdx_etfs and RUN is not None:
        RUN["stats"]["price_from_tdx"] = len(tdx_etfs)
        RUN["stats"]["price_ok"] = RUN["stats"].get("price_ok", 0) + len(tdx_etfs)
        RUN["stats"]["price_total"] = len(etfs)
    _report_step(store, "prices", "采集收盘价", "done", _format_price_source_summary(RUN["stats"], len(etfs)))

    _report_step(store, "shares", "回补沪深 ETF 份额", "running")
    new_shares = backfill_share_history(
        etfs, trade_date, start_date,
        existing_by_code=existing_by_code,
    )
    _report_step(store, "shares", "回补沪深 ETF 份额", "done")

    price_series, share_hist = _merge_series_dicts(
        etfs, old_prices, old_shares, new_prices, new_shares, trade_date
    )

    skip_holders = no_holder_history or budget_out("历史报告期持有人")
    holder_rows = [] if skip_holders else collect_holder_period_rows(etfs)
    if holder_rows:
        store.upsert_holder_periods(holder_rows)
        all_periods = sorted({r["report_date"] for r in holder_rows})
    else:
        all_periods = old_meta.get("holder_periods") or []

    daily_rows = _series_upsert_rows(
        etfs, new_prices, new_shares, trade_date,
        merged_prices=price_series, merged_shares=share_hist,
    )
    store.upsert_daily_series(daily_rows)

    industry_ts = build_industry_timeseries(etfs, share_hist)
    trend_rows = _trends_upsert_rows(industry_ts)
    store.upsert_industry_trends(trend_rows)

    industries = aggregate_industries(etfs)
    id_map = store.get_industry_id_map()
    meta_row, industry_rows, etf_rows = build_supabase_rows(
        trade_date, etfs, industries, price_series, share_hist,
        industry_ts, all_periods, existing_id_map=id_map,
    )
    store.sync_full_snapshot(meta_row, industry_rows, etf_rows)
    _record_run(
        store, trade_date, num_nt_etfs=len(etfs),
        num_industries=len(industries), rescan=True, old_meta=old_meta,
    )
    log.info(
        "===== [%s] 完成，用时 %.1fs，国家队 ETF %d 只、行业 %d 个 =====",
        mode_name, time.time() - t0, len(etfs), len(industries),
    )
    return True


def _check_newer_report(etf_codes, known_report_date):
    if not known_report_date:
        return True, 1
    sample = etf_codes[:20]
    log.info("检测半年报/年报是否发布：抽查 %d 只 ETF...", len(sample))
    latest_dates = []
    with ThreadPoolExecutor(max_workers=C.SCAN_WORKERS) as ex:
        for dates in ex.map(S.fetch_report_dates, sample):
            if dates:
                latest_dates.append(dates[0])
    if not latest_dates:
        log.warning("未取到报告期，保守起见不触发全量")
        return False, 0
    mode_date = Counter(latest_dates).most_common(1)[0][0]
    if mode_date > str(known_report_date):
        log.info("发现新报告期 %s（原 %s）→ 触发全量重扫", mode_date, known_report_date)
        return True, len(latest_dates)
    log.info("最新报告期众数仍为 %s，无需重扫持有人", known_report_date)
    return False, len(latest_dates)


def newer_report_available(etf_codes, known_report_date):
    has_new, _ = _check_newer_report(etf_codes, known_report_date)
    return has_new


def _clamp_start_date(raw_date):
    """校验回填起始日（YYYY-MM-DD），缺失或早于默认起始日（2016-01-01）时统一钳制。"""
    default_start = C.DEFAULT_START_DATE
    if not raw_date:
        return default_start
    s = str(raw_date).strip()[:10]
    try:
        datetime.strptime(s, "%Y-%m-%d")
    except ValueError:
        return default_start
    return default_start if s < default_start else s


def _market_default_start_date(trade_date: str) -> str:
    td_obj = datetime.strptime(trade_date[:10], "%Y-%m-%d").date()
    return _clamp_start_date((td_obj - timedelta(days=C.MARKET_DEFAULT_LOOKBACK_DAYS)).strftime("%Y-%m-%d"))


def _enqueue_pending_market_backfill_batches(store, trade_date: str, max_batches: int = 2, trigger_source: str = "auto_market"):
    """将 market_etfs 中待回补的活跃非排除标的按市值降序分批入队 market_backfill_sync。"""
    try:
        rows = store.get_market_etfs()
    except Exception as exc:  # noqa
        log.warning("读取 market_etfs 待回补清单失败：%s", exc)
        return []

    pending = [
        r for r in rows
        if r.get("is_active", True)
        and not r.get("is_excluded", False)
        and r.get("sync_status") == "pending_backfill"
        and r.get("code")
    ]
    if not pending:
        return []

    pending.sort(key=lambda r: (float(r.get("market_value") or 0), float(r.get("total_share") or 0)), reverse=True)
    default_start = _market_default_start_date(trade_date)
    batch_size = max(1, int(C.MARKET_BACKFILL_BATCH_SIZE))
    enqueued_ids = []

    for b_idx in range(0, min(len(pending), batch_size * max_batches), batch_size):
        chunk = pending[b_idx:b_idx + batch_size]
        codes = [r["code"] for r in chunk]
        starts = [
            _clamp_start_date(r.get("backfill_start_date"))
            for r in chunk if r.get("backfill_start_date")
        ]
        batch_start = min(starts) if starts else default_start
        dedupe = f"market_backfill:batch:{trade_date}:{b_idx // batch_size}"
        t = store.enqueue_task(
            "market_backfill_sync",
            payload={"scope": "batch", "codes": codes, "start_date": batch_start},
            trigger_source=trigger_source,
            priority=C.TASK_PRIORITIES["market_backfill_sync"],
            dedupe_key=dedupe,
        )
        enqueued_ids.append(t.get("id"))
    return enqueued_ids


def sync_market_etfs(store, trade_date, sse_map=None, sz_map=None, stats_prefix=""):
    """自动发现并同步全市场 ETF（剔除货币/债券 ETF），写入当日日频并重算 market_* 聚合。"""
    global _STATS_PREFIX
    sse_map = dict(sse_map or {})
    if sz_map is None:
        try:
            sz_map = S.fetch_szse_list() or {}
        except Exception as exc:  # noqa
            log.warning("拉取深交所 ETF 列表失败，仅使用已有列表：%s", exc)
            sz_map = {}
    else:
        sz_map = dict(sz_map)

    master = {}
    for c, info in sse_map.items():
        master[c] = {
            "code": c,
            "name": info.get("name", ""),
            "exchange": "sh",
            "share": info.get("share"),
            "index_name": info.get("index_name", ""),
        }
    for c, info in sz_map.items():
        if c not in master:
            master[c] = {
                "code": c,
                "name": info.get("name", ""),
                "exchange": "sz",
                "share": info.get("share"),
                "index_name": info.get("index_name", ""),
            }

    if not master:
        log.warning("全市场 ETF 主表为空，跳过 ETF 市场同步")
        return 0

    existing_rows = store.get_market_etfs()
    existing_by_code = {r["code"]: r for r in existing_rows if r.get("code")}
    existing_inds = {
        r["industry"]: r
        for r in (store.get_market_industries() if hasattr(store, "get_market_industries") else [])
        if r.get("industry")
    }

    default_start = _market_default_start_date(trade_date)
    td_obj = datetime.strptime(trade_date[:10], "%Y-%m-%d").date()

    # 拉取通达信全市场盘后收盘价（一次批量获取全部 ~950 只收盘价）
    tdx_closes = {}
    if C.TDX_DAILY_PACKAGE_ENABLED:
        try:
            tdx_closes = S.fetch_tdx_daily_closes(trade_date) or {}
        except Exception as exc:  # noqa
            log.warning("全市场通达信盘后包获取失败（将保留历史收盘价）：%s", exc)

    needed_industries = set()
    etf_upsert_rows = []
    daily_rows = []
    filtered_bond_money = 0
    seen_codes = set()

    for code, info in master.items():
        name = (info.get("name") or "").strip()
        index_name = (info.get("index_name") or "").strip()
        if is_bond_or_money_etf(code, name, index_name):
            filtered_bond_money += 1
            continue

        seen_codes.add(code)
        prev = existing_by_code.get(code)
        auto_ind = classify(name, index_name)
        override_ind = prev.get("industry_override") if prev else None
        effective_ind = override_ind or auto_ind
        needed_industries.add(effective_ind)
        needed_industries.add(auto_ind)

        share_val = info.get("share")
        close_val = tdx_closes.get(code)
        if close_val is None and prev:
            close_val = prev.get("close")

        has_history = bool(prev and prev.get("earliest_trade_date"))
        sync_status = prev.get("sync_status", "pending_backfill") if prev else "pending_backfill"
        if not has_history and sync_status != "error":
            sync_status = "pending_backfill"

        mv_val = (
            round(float(share_val) * float(close_val), 2)
            if (share_val is not None and close_val is not None)
            else float((prev or {}).get("market_value") or 0)
        )

        etf_upsert_rows.append({
            "code": code,
            "name": name or (prev.get("name") if prev else code),
            "exchange": info.get("exchange") or S.exchange_prefix(code),
            "auto_industry": auto_ind,
            "industry_override": override_ind,
            "industry": effective_ind,
            "index_name": index_name or (prev.get("index_name", "") if prev else ""),
            "close": close_val,
            "total_share": float(share_val) if share_val is not None else float((prev or {}).get("total_share") or 0),
            "market_value": mv_val,
            "is_active": True,
            "is_excluded": bool(prev.get("is_excluded", False)) if prev else False,
            "last_seen_date": trade_date,
            "backfill_start_date": (prev.get("backfill_start_date") if prev else None) or default_start,
            "sync_status": sync_status,
        })

        if share_val is not None or close_val is not None:
            daily_rows.append({
                "code": code,
                "trade_date": trade_date,
                "close_price": round(float(close_val), 4) if close_val is not None else None,
                "total_share": round(float(share_val)) if share_val is not None else None,
            })

    # 将连续超过 7 天未出现在交易所列表的标的软下线
    for code, prev in existing_by_code.items():
        if code in seen_codes or not prev.get("is_active", True):
            continue
        last_seen = str(prev.get("last_seen_date") or "")[:10]
        stale = False
        if last_seen:
            try:
                stale = (td_obj - datetime.strptime(last_seen, "%Y-%m-%d").date()).days >= 7
            except ValueError:
                stale = True
        if stale:
            eff_ind = prev.get("industry") or prev.get("auto_industry") or "其他主题"
            needed_industries.add(eff_ind)
            etf_upsert_rows.append({
                "code": code,
                "name": prev.get("name") or code,
                "exchange": prev.get("exchange") or S.exchange_prefix(code),
                "auto_industry": prev.get("auto_industry") or eff_ind,
                "industry_override": prev.get("industry_override"),
                "industry": eff_ind,
                "is_active": False,
                "is_excluded": bool(prev.get("is_excluded", False)),
                "last_seen_date": prev.get("last_seen_date"),
                "sync_status": prev.get("sync_status") or "synced",
            })

    order_map = {name: idx for idx, name in enumerate(INDUSTRY_ORDER)}
    ind_rows = []
    for ind in sorted(needed_industries, key=lambda x: (order_map.get(x, 500), x)):
        if ind not in existing_inds:
            ind_rows.append({
                "industry": ind,
                "display_order": order_map.get(ind, 500),
            })

    if ind_rows and hasattr(store, "upsert_market_industries"):
        store.upsert_market_industries(ind_rows)
    if etf_upsert_rows and hasattr(store, "upsert_market_etfs"):
        store.upsert_market_etfs(etf_upsert_rows)
    if daily_rows:
        store.upsert_daily_series(daily_rows)

    store.call_rpc("recompute_market_aggregates")
    if RUN is not None:
        prefix = stats_prefix or ""
        RUN["stats"][f"{prefix}etfs_synced"] = len(seen_codes)
        RUN["stats"][f"{prefix}bond_money_filtered"] = filtered_bond_money
        RUN["stats"][f"{prefix}daily_rows"] = len(daily_rows)
    log.info(
        "ETF 市场同步完成：%d 只活跃标的（剔除货基/债基 %d 只，写入 %d 行当日日频）",
        len(seen_codes), filtered_bond_money, len(daily_rows),
    )
    return len(seen_codes)


# ==================================================================
# 拆分任务执行器（供 collector_runs 任务表调度调用）
# ==================================================================
def execute_daily_sync(store, payload=None, task=None):
    """任务 1：每日增量同步（仅查 SSE + 既定标的近 25 日份额/价格 + 关注池增量，不重扫全市场 SZSE/持有人）。"""
    t0 = time.time()
    payload = payload or {}
    task_id = (task or {}).get("id")
    run_start("daily_sync" if task_id is not None else "daily", task_id=task_id)
    S.reset_source_breakers()

    old_meta = store.get_meta()
    old_etfs = store.get_etfs()
    if not old_meta or not old_etfs:
        if task_id is not None:
            try:
                store.enqueue_task(
                    "full_init",
                    payload={},
                    trigger_source="auto_fallback",
                    priority=C.TASK_PRIORITIES["full_init"],
                    dedupe_key="full_init:bootstrap",
                )
            except Exception as exc:  # noqa
                log.warning("自动入队 full_init 失败：%s", exc)
            run_warn("Supabase 无既有国家队数据，已自动入队 full_init 初始化任务")
            _record_run(store, None, old_meta=old_meta)
            return True
        log.warning("Supabase 无既有数据 → 回退初始化")
        return run_init(dry_run=getattr(store, "dry_run", False))

    include_today = _is_manual_trigger(task=task, payload=payload)
    _report_step(store, "trade_date", "确认交易日与上交所份额", "running", "含 T 日最新探测" if include_today else "T-1 定时探测")
    trade_date, sse_map = _fetch_sse_shares_latest(include_today=include_today)
    if RUN is not None:
        RUN["stats"]["sse_etfs"] = len(sse_map)
        RUN["stats"]["trade_date"] = trade_date
        RUN["stats"]["include_today"] = include_today

    if not sse_map or not trade_date:
        sse_err = S.get_last_sse_error()
        if sse_err and RUN is not None:
            RUN["stats"]["sse_error"] = sse_err
        _report_step(store, "trade_date", "确认交易日与上交所份额", "error", sse_err or "上交所份额接口不可达", heartbeat=False)
        diag = f"（{sse_err}）" if sse_err else ""
        run_warn(f"上交所份额接口本次不可达{diag}（trade_date={trade_date}）→ 等待重试")
        _record_run(store, trade_date, old_meta=old_meta)
        return RETRY if task_id is not None else SKIP

    force_refresh = bool(payload.get("force", False))
    same_trade_date = str(old_meta.get("trade_date")) == str(trade_date)
    sz_missing_before = []
    if same_trade_date and not force_refresh:
        sz_etf_codes = [r["code"] for r in old_etfs if r.get("exchange") == "sz"]
        if sz_etf_codes:
            try:
                _p_chk, sz_s_chk = store.get_series_for_codes(sz_etf_codes, since_date=trade_date)
                sz_missing_before = [c for c in sz_etf_codes if trade_date not in sz_s_chk.get(c, {})]
            except Exception as exc:  # noqa
                log.warning("检查深市当日份额缺口失败（按已同步处理）：%s", exc)

    td_detail = f"行情日 {trade_date} · 沪市 {len(sse_map)} 只"
    if sz_missing_before:
        td_detail += f"（深市 {len(sz_missing_before)} 只待补齐）"
    _report_step(store, "trade_date", "确认交易日与上交所份额", "done", td_detail)

    if same_trade_date and not force_refresh and not sz_missing_before:
        log.info("行情日 %s 已是最新、无新增 → 短路并检查全市场待回填", trade_date)
        _report_step(store, "short_circuit", "数据已是最新", "done", "跳过重复写盘，检查全市场待回填", heartbeat=False)
        if task_id is not None:
            enqueued = _enqueue_pending_market_backfill_batches(store, trade_date, max_batches=1, trigger_source="auto_market")
            if enqueued and RUN is not None:
                RUN["stats"]["enqueued_market_backfill"] = enqueued
        RUN["stats"]["no_new_trading_day"] = True
        RUN["stats"]["already_latest"] = True
        _record_run(
            store, trade_date,
            num_nt_etfs=old_meta.get("num_nt_etfs"),
            num_industries=old_meta.get("num_industries"),
            rescan=False, old_meta=old_meta,
        )
        return True

    old_codes = [r["code"] for r in old_etfs]
    etfs = []
    for row in old_etfs:
        code = row["code"]
        exch = row["exchange"]
        sh = sse_map[code]["share"] if (exch == "sh" and code in sse_map) else row.get("total_share", 0.0)
        etfs.append({
            "code": code,
            "name": row["name"],
            "exchange": exch,
            "industry": row["industry"],
            "index_name": row.get("index_name", ""),
            "total_share": sh,
            "report_share": row.get("report_share", 0.0),
            "close": row.get("close"),
            "nt_amount": row.get("nt_amount", 0.0),
            "nt_amount_prev": row.get("nt_amount_prev", 0.0),
            "nt_ratio": row.get("nt_ratio", 0.0),
            "nt_ratio_prev": row.get("nt_ratio_prev", 0.0),
            "nt_value": row.get("nt_value"),
            "is_new": bool(row.get("is_new", False)),
            "report_date": row.get("report_date"),
            "prev_report_date": row.get("prev_report_date"),
            "nt_holders": row.get("nt_holders_json") or [],
            "all_holders": row.get("all_holders_json") or [],
        })

    td_obj = datetime.strptime(trade_date, "%Y-%m-%d").date()
    beg = (td_obj - timedelta(days=60)).strftime("%Y%m%d")
    recent_start = (td_obj - timedelta(days=25)).strftime("%Y-%m-%d")
    lookback_75d = (td_obj - timedelta(days=75)).strftime("%Y-%m-%d")

    old_prices, old_shares = store.get_series_for_codes(old_codes, since_date=lookback_75d)
    existing_by_code = {c: set(s.keys()) for c, s in old_shares.items()}

    _report_step(store, "prices", "采集收盘价", "running")
    tdx_closes = {}
    if C.TDX_DAILY_PACKAGE_ENABLED and any(
        len(old_prices.get(r["code"], {})) >= C.MIN_DAILY_POINTS for r in etfs
    ):
        tdx_closes = S.fetch_tdx_daily_closes(trade_date)

    tdx_etfs = [
        r for r in etfs
        if r["code"] in tdx_closes and len(old_prices.get(r["code"], {})) >= C.MIN_DAILY_POINTS
    ]
    tdx_code_set = {r["code"] for r in tdx_etfs}
    rest_etfs = [r for r in etfs if r["code"] not in tdx_code_set]

    new_prices = {}
    for r in tdx_etfs:
        close = tdx_closes[r["code"]]
        r["close"] = close
        r["nt_value"] = (r["nt_amount"] * close) if close else None
        new_prices[r["code"]] = [[trade_date, close]]

    if rest_etfs:
        new_prices.update(collect_prices(rest_etfs, beg=beg, cap_date=trade_date))
    if tdx_etfs and RUN is not None:
        RUN["stats"]["price_from_tdx"] = len(tdx_etfs)
        RUN["stats"]["price_ok"] = RUN["stats"].get("price_ok", 0) + len(tdx_etfs)
        RUN["stats"]["price_total"] = len(etfs)
    _report_step(store, "prices", "采集收盘价", "done", _format_price_source_summary(RUN["stats"], len(etfs)))

    _report_step(store, "shares", "回补沪深 ETF 份额", "running")
    new_shares = backfill_share_history(
        etfs, trade_date, recent_start,
        existing_by_code=existing_by_code,
        prefetched_sse={trade_date: sse_map},
    )

    price_series, share_hist = _merge_series_dicts(etfs, old_prices, old_shares, new_prices, new_shares, trade_date)
    sz_missing_after = []
    for r in etfs:
        if r["exchange"] == "sz":
            if share_hist.get(r["code"]):
                r["total_share"] = share_hist[r["code"]][-1][1]
            if not any(d == trade_date for d, _ in share_hist.get(r["code"], [])):
                sz_missing_after.append(r["code"])

    if sz_missing_after:
        run_warn(f"深市 {len(sz_missing_after)} 只 ETF 尚未发布 {trade_date} 份额（待后续槽位自动补齐）")
        if RUN is not None:
            RUN["stats"]["szse_missing_trade_date"] = len(sz_missing_after)
        _report_step(store, "shares", "回补沪深 ETF 份额", "warning", f"深市 {len(sz_missing_after)} 只待后续补齐")
    else:
        _report_step(store, "shares", "回补沪深 ETF 份额", "done", "沪深份额已完整")

    _report_step(store, "snapshot", "聚合信号并写入快照", "running")
    daily_rows = _series_upsert_rows(
        etfs, new_prices, new_shares, trade_date,
        merged_prices=price_series, merged_shares=share_hist,
    )
    store.upsert_daily_series(daily_rows)

    industry_ts = build_industry_timeseries(etfs, share_hist)
    trend_rows = _trends_upsert_rows(industry_ts, only_since_date=recent_start)
    store.upsert_industry_trends(trend_rows)

    industries = aggregate_industries(etfs)
    id_map = store.get_industry_id_map()
    meta_row, industry_rows, etf_rows = build_supabase_rows(
        trade_date, etfs, industries, price_series, share_hist,
        industry_ts, old_meta.get("holder_periods") or [], existing_id_map=id_map,
    )
    store.sync_full_snapshot(meta_row, industry_rows, etf_rows)
    _report_step(store, "snapshot", "聚合信号并写入快照", "done", f"{len(industries)} 个行业已更新")

    _report_step(store, "etf_market", "同步全市场 ETF", "running")
    try:
        market_cnt = sync_market_etfs(store, trade_date, sse_map=sse_map, stats_prefix="market_")
        if RUN is not None:
            RUN["stats"]["market_etfs_synced"] = market_cnt
        if task_id is not None:
            _enqueue_pending_market_backfill_batches(store, trade_date, max_batches=1, trigger_source="auto_market")
        _report_step(store, "etf_market", "同步全市场 ETF", "done", f"已同步 {market_cnt} 只全市场 ETF", heartbeat=False)
    except Exception as exc:  # noqa
        run_warn(f"ETF 市场同步告警：{type(exc).__name__}: {exc}")
        _report_step(store, "etf_market", "同步全市场 ETF", "warning", f"{type(exc).__name__}: {exc}", heartbeat=False)

    _record_run(
        store, trade_date, num_nt_etfs=len(etfs),
        num_industries=len(industries), rescan=False, old_meta=old_meta,
    )
    log.info("===== 每日增量完成，用时 %.1fs =====", time.time() - t0)
    return True


def execute_holder_sync(store, payload=None, task=None):
    """任务 2：股东信息同步（检测半年报/年报新报告期，有更新或 force=True 时全市场扫描国家队十大持有人）。"""
    payload = payload or {}
    task_id = (task or {}).get("id")
    force = bool(payload.get("force", False))
    no_holder_history = bool(payload.get("no_holder_history", False))
    start_date = payload.get("start_date") or payload.get("start")

    run_start("holder_sync", task_id=task_id)
    S.reset_source_breakers()

    old_meta = store.get_meta()
    old_etfs = store.get_etfs()
    if not force and old_meta and old_etfs:
        _report_step(store, "check_report", "抽查最新报告期", "running")
        old_codes = [r["code"] for r in old_etfs]
        has_new, sample_ok = _check_newer_report(old_codes, old_meta.get("report_date"))
        if sample_ok == 0:
            _report_step(store, "check_report", "抽查最新报告期", "error", "持有人报告期接口不可达", heartbeat=False)
            run_warn("抽查持有人报告期接口不可达，稍后重试")
            _record_run(store, old_meta.get("trade_date"), old_meta=old_meta)
            return RETRY
        if not has_new:
            _report_step(store, "check_report", "抽查最新报告期", "done", f"报告期仍为 {old_meta.get('report_date')}，无需重扫", heartbeat=False)
            RUN["stats"]["no_new_report"] = True
            RUN["stats"]["known_report_date"] = old_meta.get("report_date")
            _record_run(
                store,
                old_meta.get("trade_date"),
                num_nt_etfs=old_meta.get("num_nt_etfs"),
                num_industries=old_meta.get("num_industries"),
                rescan=False,
                old_meta=old_meta,
            )
            return True
        _report_step(store, "check_report", "抽查最新报告期", "done", "发现新报告期，启动全量重扫")

    return _run_full_rescan_core(
        store,
        mode_name="holder_sync",
        task_id=task_id,
        start_date=start_date,
        no_holder_history=no_holder_history,
        incomplete_status=RETRY,
        include_today=_is_manual_trigger(task=task, payload=payload),
    )


def execute_etf_sync(store, payload=None, task=None):
    """任务 3：单个/批量 ETF 同步（深市 ETF 不强依赖 SSE 交易日；支持历史区间回补）。"""
    t0 = time.time()
    payload = payload or {}
    task_id = (task or {}).get("id")
    mode_name = payload.get("_legacy_mode") or "etf_sync"
    run_start(mode_name, task_id=task_id)
    S.reset_source_breakers()

    raw_codes = payload.get("codes", [])
    if isinstance(raw_codes, str):
        raw_codes = [c.strip() for c in raw_codes.split(",") if c.strip()]

    clean_codes = []
    seen = set()
    for c in raw_codes or []:
        c = str(c).strip()
        if len(c) == 6 and c.isdigit() and c not in seen:
            seen.add(c)
            clean_codes.append(c)

    if not clean_codes:
        run_err("etf_sync 缺少有效的 6 位 ETF 代码")
        _record_run(store, None)
        return False

    start_date = payload.get("start_date") or payload.get("start") or None
    old_meta = store.get_meta()

    _report_step(store, "trade_date", "确定交易日", "running")
    include_today = _is_manual_trigger(task=task, payload=payload)
    has_sh = any(S.exchange_prefix(c) == "sh" for c in clean_codes)
    if "_prefetched_trade_date" in payload:
        sse_date = payload.get("_prefetched_trade_date")
        sse_map = payload.get("_prefetched_sse_map") or {}
    else:
        sse_date, sse_map = _fetch_sse_shares_latest(include_today=include_today) if has_sh else (None, {})

    sz_fallback_date = None
    if not sse_date and not getattr(store, "dry_run", False):
        sz_fallback_date = _fetch_latest_trade_date_fallback(include_today=include_today)

    trade_date = (
        sse_date
        or sz_fallback_date
        or (str(old_meta.get("trade_date"))[:10] if old_meta.get("trade_date") else None)
        or (datetime.now(CN_TZ).date() - timedelta(days=0 if include_today else 1)).strftime("%Y-%m-%d")
    )
    _report_step(store, "trade_date", "确定交易日", "done", f"行情日 {trade_date} · 标的 {','.join(clean_codes[:3])}")

    market_start_map = {}
    if not start_date:
        try:
            for row in store.get_market_etfs():
                c = row.get("code")
                if c:
                    market_start_map[c] = _clamp_start_date(row.get("backfill_start_date"))
        except Exception as exc:  # noqa
            log.warning("读取 market_etfs 回填起始日失败，回退默认起始日：%s", exc)

    recs = [
        {
            "code": c,
            "exchange": S.exchange_prefix(c),
            "nt_amount": 0.0,
            "backfill_start_date": (
                _clamp_start_date(start_date)
                if start_date
                else market_start_map.get(c, _market_default_start_date(trade_date))
            ),
        }
        for c in clean_codes
    ]

    old_prices, old_shares = store.get_series_for_codes(clean_codes)
    existing_by_code = {c: set(s.keys()) for c, s in old_shares.items()}

    _report_step(store, "fetch_series", "采集收盘价与历史份额", "running")
    new_prices = {}
    new_shares = {}
    by_start = {}
    for rec in recs:
        by_start.setdefault(rec["backfill_start_date"], []).append(rec)
    for sd, group_recs in sorted(by_start.items()):
        new_prices.update(collect_prices(group_recs, beg=sd.replace("-", ""), cap_date=trade_date))
        new_shares.update(backfill_share_history(group_recs, trade_date, sd, existing_by_code=existing_by_code))
    _report_step(store, "fetch_series", "采集收盘价与历史份额", "done")

    if sse_date and sse_map:
        for c in clean_codes:
            if c in sse_map and sse_map[c].get("share") is not None:
                pts = new_shares.setdefault(c, [])
                if not any(d == sse_date for d, _ in pts):
                    pts.append([sse_date, sse_map[c]["share"]])

    _report_step(store, "upsert", "写入日频并重算汇总", "running")
    price_series, share_hist = _merge_series_dicts(
        recs, old_prices, old_shares, new_prices, new_shares, trade_date
    )
    daily_rows = _series_upsert_rows(
        recs, new_prices, new_shares, trade_date,
        merged_prices=price_series, merged_shares=share_hist,
    )
    if daily_rows:
        store.upsert_daily_series(daily_rows)

    store.call_rpc("recompute_market_aggregates")
    _report_step(store, "upsert", "写入日频并重算汇总", "done", f"写入 {len(daily_rows)} 行日频", heartbeat=False)

    sse_err = S.get_last_sse_error()
    need_retry = False
    for c in clean_codes:
        has_any = bool(price_series.get(c) or share_hist.get(c))
        if not has_any:
            if S.exchange_prefix(c) == "sh" and sse_err:
                need_retry = True
                run_warn(f"标的 {c} 上交所接口不可达（{sse_err}），等待重试")
            else:
                run_warn(f"标的 {c} 未获取到有效行情或份额数据")
                try:
                    store.update_market_etf_sync_error(c, "error", "未获取到有效行情或份额数据")
                except Exception:  # noqa
                    pass

    RUN["stats"]["etf_sync_codes"] = clean_codes
    RUN["stats"]["backfill_codes"] = clean_codes
    RUN["stats"]["daily_rows"] = len(daily_rows)
    RUN["stats"]["trade_date"] = trade_date

    if need_retry and len(daily_rows) == 0:
        _record_run(store, trade_date, rescan=False, old_meta=old_meta)
        return RETRY if task_id is not None else False

    _record_run(store, trade_date, rescan=False, old_meta=old_meta)
    log.info("===== 单标的/批量同步完成（%s），写入 %d 行，用时 %.1fs =====", ",".join(clean_codes), len(daily_rows), time.time() - t0)
    return True


def execute_market_daily_sync(store, payload=None, task=None):
    """任务 4：ETF 市场全量自动发现与当日增量同步。"""
    t0 = time.time()
    payload = payload or {}
    task_id = (task or {}).get("id")
    run_start("market_daily_sync", task_id=task_id)
    S.reset_source_breakers()

    old_meta = store.get_meta()
    _report_step(store, "trade_date", "确定交易日与全市场清单", "running")
    include_today = _is_manual_trigger(task=task, payload=payload)
    sse_date, sse_map = _fetch_sse_shares_latest(include_today=include_today)
    sz_date = None if (sse_date or getattr(store, "dry_run", False)) else _fetch_latest_trade_date_fallback(include_today=include_today)
    trade_date = (
        sse_date
        or sz_date
        or (str(old_meta.get("trade_date"))[:10] if old_meta.get("trade_date") else None)
    )
    if not trade_date:
        _report_step(store, "trade_date", "确定交易日与全市场清单", "error", "无法确定最新交易日", heartbeat=False)
        run_warn("无法确定最新交易日，ETF 市场同步需重试")
        _record_run(store, None, old_meta=old_meta)
        return RETRY
    _report_step(store, "trade_date", "确定交易日与全市场清单", "done", f"行情日 {trade_date}")

    _report_step(store, "market_sync", "同步全市场 ETF 份额与收盘价", "running")
    cnt = sync_market_etfs(store, trade_date, sse_map=sse_map)
    _report_step(store, "market_sync", "同步全市场 ETF 份额与收盘价", "done", f"已同步 {cnt} 只全市场 ETF", heartbeat=False)

    if task_id is not None:
        enqueued = _enqueue_pending_market_backfill_batches(store, trade_date, max_batches=2, trigger_source="auto_market")
        if enqueued:
            RUN["stats"]["enqueued_market_backfill"] = enqueued

    RUN["stats"]["market_etfs_synced"] = cnt
    RUN["stats"]["trade_date"] = trade_date
    _record_run(store, trade_date, rescan=False, old_meta=old_meta)
    log.info("===== ETF 市场每日同步完成（%d 只），用时 %.1fs =====", cnt, time.time() - t0)
    return True


def _build_backfill_batch_steps(
    trade_date: str,
    total_codes: int,
    batches: list[list[str]],
    completed_batches: int,
    batch_summaries: dict,
    trade_date_at: str,
    current_idx: int = None,
    current_substeps: list[dict] = None,
    final_agg_step: dict = None,
) -> list[dict]:
    """构造多批历史回补的步骤条：已完成/待执行批次各占 1 行，仅当前批次展开详细子步骤。"""
    total_batches = len(batches)
    steps = [{
        "key": "trade_date",
        "title": "确定回补基准交易日",
        "status": "done",
        "at": trade_date_at,
        "detail": f"基准日 {trade_date} · 共 {total_codes} 只（分 {total_batches} 批）",
    }]

    for b_idx, chunk in enumerate(batches):
        b_num = b_idx + 1
        if b_idx < completed_batches:
            info = batch_summaries.get(str(b_num)) or {}
            cnt = int(info.get("count", len(chunk)))
            rows_cnt = int(info.get("rows", 0))
            detail = f"{cnt} 只 · 写入 {rows_cnt} 行" if rows_cnt > 0 else f"{cnt} 只 · 已是最新"
            entry = {
                "key": f"batch_{b_num}",
                "title": f"第 {b_num} 批已完成",
                "status": "done",
                "detail": detail,
            }
            if info.get("at"):
                entry["at"] = info["at"]
            steps.append(entry)
        elif current_idx is not None and b_idx == current_idx and current_substeps:
            steps.extend(current_substeps)
        else:
            steps.append({
                "key": f"batch_{b_num}",
                "title": f"第 {b_num} 批待执行",
                "status": "pending",
                "detail": f"{len(chunk)} 只",
            })

    if final_agg_step:
        steps.append(final_agg_step)
    return steps


def _push_backfill_steps(store, steps: list[dict], extra_stats: dict = None, heartbeat: bool = True):
    if RUN is None:
        return
    RUN["stats"]["steps"] = steps
    if extra_stats:
        RUN["stats"].update(extra_stats)
    if heartbeat and RUN_TASK_ID is not None and hasattr(store, "heartbeat_task"):
        try:
            store.heartbeat_task(RUN_TASK_ID, stats=RUN["stats"])
        except Exception as exc:  # noqa
            log.debug("heartbeat_task 上报失败（忽略）：%s", exc)


def execute_market_backfill_sync(store, payload=None, task=None):
    """任务 5：ETF 市场历史数据回补（支持单标的、单行业、全市场多批断点接力回补）。"""
    t0 = time.time()
    payload = payload or {}
    task_id = (task or {}).get("id")
    run_start("market_backfill_sync", task_id=task_id)
    S.reset_source_breakers()

    old_meta = store.get_meta()
    include_today = _is_manual_trigger(task=task, payload=payload)

    _report_step(store, "trade_date", "确定回补基准交易日", "running")
    sse_date, sse_map = _fetch_sse_shares_latest(include_today=include_today)
    sz_date = None if (sse_date or getattr(store, "dry_run", False)) else _fetch_latest_trade_date_fallback(include_today=include_today)
    trade_date = (
        sse_date
        or sz_date
        or (str(old_meta.get("trade_date"))[:10] if old_meta.get("trade_date") else None)
        or (datetime.now(CN_TZ).date() - timedelta(days=0 if include_today else 1)).strftime("%Y-%m-%d")
    )
    trade_date_at = _now_time_cn()
    _report_step(store, "trade_date", "确定回补基准交易日", "done", f"基准日 {trade_date}")

    raw_codes = payload.get("codes") or []
    if isinstance(raw_codes, str):
        raw_codes = [c.strip() for c in raw_codes.split(",") if c.strip()]
    clean_codes = list(dict.fromkeys([str(c).strip() for c in raw_codes if len(str(c).strip()) == 6 and str(c).strip().isdigit()]))

    target_industry = str(payload.get("industry") or "").strip()
    if not clean_codes:
        market_rows = store.get_market_etfs()
        if target_industry:
            clean_codes = [
                r["code"] for r in market_rows
                if r.get("industry") == target_industry and r.get("is_active", True) and not r.get("is_excluded", False)
            ]
        else:
            pending = [
                r for r in market_rows
                if r.get("is_active", True) and not r.get("is_excluded", False) and r.get("sync_status") == "pending_backfill"
            ]
            pending.sort(key=lambda r: float(r.get("market_value") or 0), reverse=True)
            clean_codes = [r["code"] for r in pending[:C.MARKET_BACKFILL_BATCH_SIZE]]

    if not clean_codes:
        RUN["stats"]["backfill_codes_count"] = 0
        _record_run(store, trade_date, rescan=False, old_meta=old_meta)
        return True

    start_date = _clamp_start_date(payload.get("start_date") or payload.get("start") or _market_default_start_date(trade_date))
    batch_size = max(1, int(payload.get("batch_size") or C.MARKET_BACKFILL_BATCH_SIZE))

    # 单批次模式（单标的、小行业或单批 <= batch_size）：沿用简洁 3 步展示
    if len(clean_codes) <= batch_size:
        recs = [{"code": c, "exchange": S.exchange_prefix(c), "nt_amount": 0.0} for c in clean_codes]

        _report_step(store, "fetch_series", "回补历史收盘价与份额", "running", f"{len(clean_codes)} 只 · 起始 {start_date}")
        old_prices, old_shares = store.get_series_for_codes(clean_codes, since_date=start_date)
        existing_by_code = {c: set(s.keys()) for c, s in old_shares.items()}

        new_prices = collect_prices(recs, beg=start_date.replace("-", ""), cap_date=trade_date)
        new_shares = backfill_share_history(recs, trade_date, start_date, existing_by_code=existing_by_code)

        if sse_date and sse_map:
            for c in clean_codes:
                if c in sse_map and sse_map[c].get("share") is not None:
                    pts = new_shares.setdefault(c, [])
                    if not any(d == sse_date for d, _ in pts):
                        pts.append([sse_date, sse_map[c]["share"]])

        _report_step(store, "fetch_series", "回补历史收盘价与份额", "done")

        _report_step(store, "upsert", "写入历史序列并重算市场聚合", "running")
        price_series, share_hist = _merge_series_dicts(
            recs, old_prices, old_shares, new_prices, new_shares, trade_date
        )
        daily_rows = _series_upsert_rows(
            recs, new_prices, new_shares, trade_date,
            merged_prices=price_series, merged_shares=share_hist,
        )
        if daily_rows:
            store.upsert_daily_series(daily_rows)

        store.call_rpc("recompute_market_aggregates")
        _report_step(store, "upsert", "写入历史序列并重算市场聚合", "done", f"写入 {len(daily_rows)} 行日频", heartbeat=False)

        for c in clean_codes:
            if not (price_series.get(c) or share_hist.get(c)):
                try:
                    store.update_market_etf_sync_error(c, "error", "历史回补未获取到有效数据")
                except Exception:  # noqa
                    pass

        RUN["stats"]["backfill_codes_count"] = len(clean_codes)
        RUN["stats"]["backfill_start_date"] = start_date
        RUN["stats"]["daily_rows"] = len(daily_rows)
        RUN["stats"]["trade_date"] = trade_date
        _record_run(store, trade_date, rescan=False, old_meta=old_meta)
        log.info("===== ETF 市场历史回补完成（%d 只，起始 %s，写入 %d 行），用时 %.1fs =====", len(clean_codes), start_date, len(daily_rows), time.time() - t0)
        return True

    # 多批次断点接力模式：单条任务内逐批推进，步骤条仅展开当前批次
    batches = [clean_codes[i:i + batch_size] for i in range(0, len(clean_codes), batch_size)]
    total_batches = len(batches)

    prev_stats = (task or {}).get("stats_json") or {}
    completed_batches = max(0, min(int(prev_stats.get("completed_batches") or 0), total_batches))
    batch_summaries = dict(prev_stats.get("batch_summaries") or {})
    total_daily_rows = int(prev_stats.get("daily_rows") or 0)
    trade_date_at = str(prev_stats.get("trade_date_at") or trade_date_at)

    # 单轮执行预算：达到 80% 预算且至少完成 1 批时优雅断点接力
    round_budget_sec = max(60, int(C.RUN_BUDGET_SEC * 0.8))
    ran_this_round = 0

    for b_idx in range(completed_batches, total_batches):
        if ran_this_round > 0 and (time.time() - t0) >= round_budget_sec:
            log.info(
                "多批历史回补达到本轮预算（%.0fs/%ds），已完成 %d/%d 批，先重算聚合后断点接力",
                time.time() - t0, round_budget_sec, completed_batches, total_batches,
            )
            agg_running = {
                "key": "checkpoint_agg",
                "title": "阶段性重算市场聚合并准备接力",
                "status": "running",
                "at": _now_time_cn(),
                "detail": f"已完成 {completed_batches}/{total_batches} 批，等待下一轮继续",
            }
            _push_backfill_steps(
                store,
                _build_backfill_batch_steps(
                    trade_date, len(clean_codes), batches, completed_batches,
                    batch_summaries, trade_date_at, final_agg_step=agg_running,
                ),
                extra_stats={
                    "completed_batches": completed_batches,
                    "total_batches": total_batches,
                    "batch_summaries": batch_summaries,
                    "backfill_codes_count": len(clean_codes),
                    "backfill_start_date": start_date,
                    "daily_rows": total_daily_rows,
                    "trade_date": trade_date,
                    "trade_date_at": trade_date_at,
                },
            )
            store.call_rpc("recompute_market_aggregates")
            final_steps = _build_backfill_batch_steps(
                trade_date, len(clean_codes), batches, completed_batches,
                batch_summaries, trade_date_at,
            )
            _push_backfill_steps(
                store,
                final_steps,
                extra_stats={
                    "completed_batches": completed_batches,
                    "total_batches": total_batches,
                    "batch_summaries": batch_summaries,
                    "backfill_codes_count": len(clean_codes),
                    "backfill_start_date": start_date,
                    "daily_rows": total_daily_rows,
                    "trade_date": trade_date,
                    "trade_date_at": trade_date_at,
                },
                heartbeat=False,
            )
            _record_run(store, trade_date, rescan=False, old_meta=old_meta)
            return CONTINUE

        b_num = b_idx + 1
        chunk = batches[b_idx]
        recs = [{"code": c, "exchange": S.exchange_prefix(c), "nt_amount": 0.0} for c in chunk]

        sub_fetch = {
            "key": f"batch_{b_num}_fetch",
            "title": f"第 {b_num}/{total_batches} 批 · 拉取历史收盘价与份额",
            "status": "running",
            "at": _now_time_cn(),
            "detail": f"{len(chunk)} 只 · 起始 {start_date}",
        }
        _push_backfill_steps(
            store,
            _build_backfill_batch_steps(
                trade_date, len(clean_codes), batches, completed_batches,
                batch_summaries, trade_date_at, current_idx=b_idx, current_substeps=[sub_fetch],
            ),
            extra_stats={
                "completed_batches": completed_batches,
                "total_batches": total_batches,
                "batch_summaries": batch_summaries,
                "backfill_codes_count": len(clean_codes),
                "backfill_start_date": start_date,
                "daily_rows": total_daily_rows,
                "trade_date": trade_date,
                "trade_date_at": trade_date_at,
            },
        )

        old_prices, old_shares = store.get_series_for_codes(chunk, since_date=start_date)
        existing_by_code = {c: set(s.keys()) for c, s in old_shares.items()}

        new_prices = collect_prices(recs, beg=start_date.replace("-", ""), cap_date=trade_date)
        new_shares = backfill_share_history(recs, trade_date, start_date, existing_by_code=existing_by_code)

        if sse_date and sse_map:
            for c in chunk:
                if c in sse_map and sse_map[c].get("share") is not None:
                    pts = new_shares.setdefault(c, [])
                    if not any(d == sse_date for d, _ in pts):
                        pts.append([sse_date, sse_map[c]["share"]])

        sub_fetch_done = {
            "key": f"batch_{b_num}_fetch",
            "title": f"第 {b_num}/{total_batches} 批 · 拉取历史收盘价与份额",
            "status": "done",
            "at": _now_time_cn(),
            "detail": f"{len(chunk)} 只 · 起始 {start_date}",
        }
        sub_upsert = {
            "key": f"batch_{b_num}_upsert",
            "title": f"第 {b_num}/{total_batches} 批 · 写入历史序列",
            "status": "running",
            "at": _now_time_cn(),
            "detail": f"{len(chunk)} 只",
        }
        _push_backfill_steps(
            store,
            _build_backfill_batch_steps(
                trade_date, len(clean_codes), batches, completed_batches,
                batch_summaries, trade_date_at, current_idx=b_idx, current_substeps=[sub_fetch_done, sub_upsert],
            ),
        )

        price_series, share_hist = _merge_series_dicts(
            recs, old_prices, old_shares, new_prices, new_shares, trade_date
        )
        daily_rows = _series_upsert_rows(
            recs, new_prices, new_shares, trade_date,
            merged_prices=price_series, merged_shares=share_hist,
        )
        if daily_rows:
            store.upsert_daily_series(daily_rows)

        for c in chunk:
            if not (price_series.get(c) or share_hist.get(c)):
                try:
                    store.update_market_etf_sync_error(c, "error", "历史回补未获取到有效数据")
                except Exception:  # noqa
                    pass

        total_daily_rows += len(daily_rows)
        completed_batches = b_num
        ran_this_round += 1
        batch_summaries[str(b_num)] = {
            "count": len(chunk),
            "rows": len(daily_rows),
            "at": _now_time_cn(),
        }

        _push_backfill_steps(
            store,
            _build_backfill_batch_steps(
                trade_date, len(clean_codes), batches, completed_batches,
                batch_summaries, trade_date_at,
            ),
            extra_stats={
                "completed_batches": completed_batches,
                "total_batches": total_batches,
                "batch_summaries": batch_summaries,
                "backfill_codes_count": len(clean_codes),
                "backfill_start_date": start_date,
                "daily_rows": total_daily_rows,
                "trade_date": trade_date,
                "trade_date_at": trade_date_at,
            },
        )
        log.info(
            "  第 %d/%d 批完成（%d 只，写入 %d 行，累计 %d 行）",
            b_num, total_batches, len(chunk), len(daily_rows), total_daily_rows,
        )

    agg_running = {
        "key": "recompute_agg",
        "title": "重算全市场聚合",
        "status": "running",
        "at": _now_time_cn(),
        "detail": f"汇总 {total_batches} 批数据",
    }
    _push_backfill_steps(
        store,
        _build_backfill_batch_steps(
            trade_date, len(clean_codes), batches, completed_batches,
            batch_summaries, trade_date_at, final_agg_step=agg_running,
        ),
    )
    store.call_rpc("recompute_market_aggregates")

    agg_done = {
        "key": "recompute_agg",
        "title": "重算全市场聚合",
        "status": "done",
        "at": _now_time_cn(),
        "detail": f"已完成 {total_batches} 批 · 共 {len(clean_codes)} 只 · 写入 {total_daily_rows} 行",
    }
    _push_backfill_steps(
        store,
        _build_backfill_batch_steps(
            trade_date, len(clean_codes), batches, completed_batches,
            batch_summaries, trade_date_at, final_agg_step=agg_done,
        ),
        extra_stats={
            "completed_batches": completed_batches,
            "total_batches": total_batches,
            "batch_summaries": batch_summaries,
            "backfill_codes_count": len(clean_codes),
            "backfill_start_date": start_date,
            "daily_rows": total_daily_rows,
            "trade_date": trade_date,
            "trade_date_at": trade_date_at,
        },
        heartbeat=False,
    )
    _record_run(store, trade_date, rescan=False, old_meta=old_meta)
    log.info(
        "===== ETF 市场全量历史回补完成（%d 批 / %d 只，起始 %s，共写入 %d 行），本轮用时 %.1fs =====",
        total_batches, len(clean_codes), start_date, total_daily_rows, time.time() - t0,
    )
    return True


def execute_full_init(store, payload=None, task=None):
    """任务 5：全量初始化同步。"""
    payload = payload or {}
    task_id = (task or {}).get("id")
    start_date = payload.get("start_date") or payload.get("start")
    no_holder_history = bool(payload.get("no_holder_history", False))
    return _run_full_rescan_core(
        store,
        mode_name="full_init",
        task_id=task_id,
        start_date=start_date,
        no_holder_history=no_holder_history,
        incomplete_status=RETRY if task_id is not None else SKIP,
        include_today=_is_manual_trigger(task=task, payload=payload),
    )


def execute_deep_history_sync(store, payload=None, task=None):
    """任务 6：全市场历史报告期深度回补。"""
    t0 = time.time()
    task_id = (task or {}).get("id")
    run_start("deep_history_sync" if task_id is not None else "deep", task_id=task_id)
    S.reset_source_breakers()

    trade_date, master = build_etf_master(include_today=_is_manual_trigger(task=task, payload=payload))
    if not master or not trade_date:
        run_err("无法获取全市场列表，需重试" if task_id is not None else "无法获取全市场列表，终止")
        _record_run(store, trade_date)
        return RETRY if task_id is not None else False

    codes = list(master.keys())
    log.info("深度历史回补：扫描全市场 %d 只 ETF...", len(codes))
    rows = []
    found = 0
    with ThreadPoolExecutor(max_workers=C.SCAN_WORKERS) as ex:
        futs = {ex.submit(_scan_nt_periods, c): c for c in codes}
        for done, total, fut in drain_futures(futs, "全市场历史报告期扫描"):
            code = futs[fut]
            try:
                per = fut.result()
            except Exception:  # noqa
                per = {}
            if per:
                found += 1
                info = master.get(code, {})
                ind = classify(info.get("name", ""), info.get("index_name", ""))
                for d, (amt, rat, rshare) in per.items():
                    rows.append({
                        "code": code,
                        "report_date": d,
                        "name": info.get("name", ""),
                        "industry": ind,
                        "nt_amount": round(amt),
                        "nt_ratio": round(rat, 2),
                        "report_share": round(rshare),
                    })
            if done % 100 == 0 or done == total:
                log.info("  全市场扫描 %d/%d，历史国家队 ETF %d 只", done, total, found)

    store.upsert_holder_periods(rows)
    RUN["stats"]["deep_found"] = found
    RUN["stats"]["deep_scanned"] = len(codes)
    _record_run(store, trade_date)
    log.info("===== 深度回补完成，用时 %.0fs：历史国家队 ETF %d 只 =====", time.time() - t0, found)
    return True


TASK_EXECUTORS = {
    "daily_sync": execute_daily_sync,
    "holder_sync": execute_holder_sync,
    "etf_sync": execute_etf_sync,
    "market_daily_sync": execute_market_daily_sync,
    "market_backfill_sync": execute_market_backfill_sync,
    "full_init": execute_full_init,
    "deep_history_sync": execute_deep_history_sync,
}


# ==================================================================
# 向后兼容包装入口（兼容现有单测与本地脚本直接调用）
# ==================================================================
def run_init(start_date=None, no_holder_history=False, dry_run=False):
    store = SupabaseStore(dry_run=dry_run)
    return _run_full_rescan_core(
        store,
        mode_name="init",
        task_id=None,
        start_date=start_date,
        no_holder_history=no_holder_history,
        incomplete_status=SKIP,
    )


def run_daily(no_report_check=False, dry_run=False):
    store = SupabaseStore(dry_run=dry_run)
    if not no_report_check:
        old_meta = store.get_meta()
        old_etfs = store.get_etfs()
        if old_meta and old_etfs:
            old_codes = [r["code"] for r in old_etfs]
            if newer_report_available(old_codes, old_meta.get("report_date")):
                log.info("检测到新报告期 → 升级为初始化")
                return run_init(dry_run=dry_run)
    return execute_daily_sync(store, payload={}, task=None)


def run_backfill_codes(codes, start_date=None, dry_run=False):
    """按需单标的/批量快速回填入口（供测试与本地脚本直接调用）。"""
    store = SupabaseStore(dry_run=dry_run)
    payload = {
        "codes": codes,
        "start_date": start_date,
        "_legacy_mode": "backfill_codes",
    }
    if dry_run:
        sse_date, sse_map = S.fetch_sse_shares_latest()
        payload["_prefetched_trade_date"] = sse_date
        payload["_prefetched_sse_map"] = sse_map
    res = execute_etf_sync(store, payload=payload, task=None)
    return res is True


def run_deep_history(dry_run=False):
    store = SupabaseStore(dry_run=dry_run)
    res = execute_deep_history_sync(store, payload={}, task=None)
    return res is True
