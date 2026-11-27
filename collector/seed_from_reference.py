# -*- coding: utf-8 -*-
"""
从只读参考仓库 etf-radar/docs/data 读取真实快照与 10 年历史，
经过 signals.py 计算异动与 Sparkline 后：
  1) --export-ios-seed <path> : 导出 iOS 内置兜底/Preview 种子 (get_radar_snapshot 格式)
  2) --push-supabase          : 一次性写入新建好的 Supabase Postgres 实例
"""
import os
import sys
import json
import argparse
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import config as C
import collect
from supabase_sync import SupabaseStore

CN_TZ = timezone(timedelta(hours=8))
DEFAULT_REF_DIR = os.path.join(C.BASE_DIR, "etf-radar", "docs", "data")


def _read_json(path, default=None):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def build_dataset_from_reference(ref_dir=DEFAULT_REF_DIR):
    """严格只读地加载 etf-radar/docs/data 并构建全套 Supabase 表记录与快照 JSON。"""
    ref_meta = _read_json(os.path.join(ref_dir, "meta.json"))
    ref_etfs = _read_json(os.path.join(ref_dir, "etfs.json"))
    ref_status = _read_json(os.path.join(ref_dir, "status.json"), {})
    ref_ind_idx = _read_json(os.path.join(ref_dir, "industry", "index.json"), {})

    trade_date = ref_meta["trade_date"]
    existing_id_map = {
        x["name"]: x["id"]
        for x in ref_ind_idx.get("industries", [])
        if "name" in x and "id" in x
    }

    price_series = {}
    share_hist = {}
    daily_series_rows = []
    for rec in ref_etfs:
        code = rec["code"]
        pm, sm = {}, {}
        series_dir = os.path.join(ref_dir, "series", code)
        if os.path.isdir(series_dir):
            for fn in sorted(os.listdir(series_dir)):
                if not fn.endswith(".json"):
                    continue
                obj = _read_json(os.path.join(series_dir, fn))
                for dt, val in obj.get("prices", []):
                    if dt <= trade_date:
                        pm[dt] = val
                for dt, val in obj.get("shares", []):
                    if dt <= trade_date:
                        sm[dt] = val
        price_series[code] = sorted(([d, v] for d, v in pm.items()), key=lambda x: x[0])
        share_hist[code] = sorted(([d, v] for d, v in sm.items()), key=lambda x: x[0])
        for dt in sorted(set(pm.keys()) | set(sm.keys())):
            daily_series_rows.append({
                "code": code,
                "trade_date": dt,
                "close_price": pm.get(dt),
                "total_share": sm.get(dt),
            })

    industry_ts = collect.build_industry_timeseries(ref_etfs, share_hist)
    trend_rows = collect._trends_upsert_rows(industry_ts)

    holder_rows = []
    holders_etf_dir = os.path.join(ref_dir, "holders", "etf")
    if os.path.isdir(holders_etf_dir):
        for fn in sorted(os.listdir(holders_etf_dir)):
            if not fn.endswith(".json"):
                continue
            h_obj = _read_json(os.path.join(holders_etf_dir, fn))
            for rdate, vals in h_obj.get("periods", {}).items():
                amt, rat, rshare = vals
                holder_rows.append({
                    "code": h_obj["code"],
                    "report_date": rdate,
                    "name": h_obj.get("name", ""),
                    "industry": h_obj.get("industry", "其他主题"),
                    "nt_amount": amt,
                    "nt_ratio": rat,
                    "report_share": rshare,
                })

    all_periods = sorted({r["report_date"] for r in holder_rows} | set(ref_meta.get("holder_periods", [])))
    industries = collect.aggregate_industries(ref_etfs)
    meta_row, industry_rows, etf_rows = collect.build_supabase_rows(
        trade_date, ref_etfs, industries, price_series, share_hist,
        industry_ts, all_periods, existing_id_map=existing_id_map,
    )
    # 保持基准参考元信息时间
    meta_row["generated_at"] = ref_meta.get("generated_at", meta_row["generated_at"])
    meta_row["generated_at_iso"] = ref_meta.get("generated_at_iso", meta_row["generated_at_iso"])

    recent_runs = []
    for idx, run in enumerate(ref_status.get("recent", [])[:16], 1):
        run_at_cn = run.get("run_at", "")
        try:
            iso = datetime.strptime(run_at_cn, "%Y-%m-%d %H:%M:%S").replace(tzinfo=CN_TZ).isoformat()
        except ValueError:
            iso = meta_row["generated_at_iso"]
        recent_runs.append({
            "id": idx,
            "run_at": iso,
            "run_at_cn": run_at_cn,
            "mode": run.get("mode", "daily"),
            "status": run.get("status", "ok"),
            "trade_date": run.get("trade_date"),
            "is_new_trading_day": bool(run.get("is_new_trading_day", False)),
            "num_nt_etfs": run.get("num_nt_etfs"),
            "num_industries": run.get("num_industries"),
            "report_rescan": bool(run.get("report_rescan", False)),
            "duration_sec": run.get("duration_sec"),
            "warnings_json": run.get("warnings") or [],
            "errors_json": run.get("errors") or [],
            "stats_json": run.get("stats") or {},
        })

    # 与 get_radar_snapshot() SQL RPC 返回结构完全一致（剔除 all_holders_json 以减小体积）
    etf_briefs = []
    for e in etf_rows:
        brief = dict(e)
        brief.pop("all_holders_json", None)
        etf_briefs.append(brief)

    snapshot_json = {
        "meta": meta_row,
        "industries": industry_rows,
        "etf_briefs": etf_briefs,
        "recent_runs_16": recent_runs,
    }

    return {
        "meta_row": meta_row,
        "industry_rows": industry_rows,
        "etf_rows": etf_rows,
        "daily_series_rows": daily_series_rows,
        "trend_rows": trend_rows,
        "holder_rows": holder_rows,
        "recent_runs": recent_runs,
        "snapshot_json": snapshot_json,
    }


def export_ios_seed(bundle, out_path):
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(bundle["snapshot_json"], f, ensure_ascii=False, separators=(",", ":"))
    print(f"已导出 iOS 种子快照：{out_path} ({os.path.getsize(out_path)} bytes)")


def push_to_supabase(bundle):
    store = SupabaseStore(dry_run=False)
    store.upsert_daily_series(bundle["daily_series_rows"])
    store.upsert_industry_trends(bundle["trend_rows"])
    store.upsert_holder_periods(bundle["holder_rows"])
    store.sync_full_snapshot(bundle["meta_row"], bundle["industry_rows"], bundle["etf_rows"])
    # 回填运行日志（移除自增 id 交由 Postgres 序列生成，倒序插入使最新在后）
    for run in reversed(bundle["recent_runs"]):
        row = dict(run)
        row.pop("id", None)
        store.insert_collector_run(row)
    print("已全量导入 Supabase！")


def main():
    ap = argparse.ArgumentParser(description="从只读参考 etf-radar 生成 MeowTick 种子或导入 Supabase")
    ap.add_argument("--ref-dir", default=DEFAULT_REF_DIR)
    ap.add_argument("--export-ios-seed", default=None, help="导出 SeedSnapshot.json 路径")
    ap.add_argument("--push-supabase", action="store_true", help="将历史与快照写入 Supabase")
    args = ap.parse_args()

    bundle = build_dataset_from_reference(args.ref_dir)
    if args.export_ios_seed:
        export_ios_seed(bundle, args.export_ios_seed)
    if args.push_supabase:
        push_to_supabase(bundle)


if __name__ == "__main__":
    main()
