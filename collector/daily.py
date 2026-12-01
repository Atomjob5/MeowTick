# -*- coding: utf-8 -*-
"""每日增量采集入口（兼容本地 CLI；线上 Actions 已改由 task_runner.py 分步驱动）。"""
import os
import sys
import argparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import collect  # noqa: E402
import task_runner  # noqa: E402
from supabase_sync import SupabaseStore  # noqa: E402


def main():
    log = collect.init_logging()
    ap = argparse.ArgumentParser(description="MeowTick 每日增量采集")
    ap.add_argument("--no-report-check", action="store_true", help="跳过新报告期检测（兼容保留）")
    ap.add_argument("--strict-source", action="store_true", help="源不可达且当天尚无成功采集时以失败退出")
    ap.add_argument("--backfill-codes", default="", help="按需快速回填指定 ETF 代码（逗号分隔）")
    ap.add_argument("--start", default="", help="回填起始日 YYYY-MM-DD（可选）")
    ap.add_argument("--dry-run", action="store_true", help="不写入 Supabase，仅演练")
    args = ap.parse_args()

    try:
        collect.start_budget()
        if args.dry_run:
            if args.backfill_codes.strip():
                codes = [c.strip() for c in args.backfill_codes.split(",") if c.strip()]
                ok = collect.run_backfill_codes(
                    codes,
                    start_date=(args.start.strip() or None),
                    dry_run=True,
                )
                sys.exit(0 if ok else 1)

            ok = collect.run_daily(no_report_check=args.no_report_check, dry_run=True)
            if ok in (collect.SKIP, collect.RETRY):
                log.warning("数据源整体不可达 → 演练跳过，正常退出")
                sys.exit(0)
            sys.exit(0 if ok else 1)

        store = SupabaseStore(dry_run=False)
        if args.backfill_codes.strip():
            task_type = "etf_sync"
            task = task_runner.enqueue_explicit_task(
                store,
                raw_task_type=task_type,
                codes_raw=args.backfill_codes,
                start_date=args.start,
                trigger_source="cli",
                log=log,
            )
        else:
            task_type = "daily_sync"
            task = task_runner.enqueue_explicit_task(
                store,
                raw_task_type=task_type,
                trigger_source="cli",
                log=log,
            )

        task_runner.list_pending_and_report(store, task_types=[task["task_type"]], log=log)
        _cnt, should_fail = task_runner.run_pending_tasks(
            store,
            worker_id=task_runner.default_worker_id(),
            task_types=[task["task_type"]],
            max_tasks=5,
            strict_source=args.strict_source,
            log=log,
        )
        sys.exit(1 if should_fail else 0)
    except KeyboardInterrupt:
        log.warning("用户中断")
        sys.exit(130)
    except Exception as e:  # noqa
        collect.write_run_error(f"每日采集异常：{type(e).__name__}: {e}", dry_run=args.dry_run)
        log.exception("每日采集异常")
        sys.exit(1)


if __name__ == "__main__":
    main()
