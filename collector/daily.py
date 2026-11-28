# -*- coding: utf-8 -*-
"""每日增量采集入口（GitHub Actions 定时调用，写入 Supabase Postgres）。"""
import os
import sys
import argparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import collect  # noqa: E402


def main():
    log = collect.init_logging()
    ap = argparse.ArgumentParser(description="MeowTick 每日增量采集")
    ap.add_argument("--no-report-check", action="store_true", help="跳过新报告期检测")
    ap.add_argument("--strict-source", action="store_true", help="源不可达且当天尚无成功采集时以失败退出")
    ap.add_argument("--backfill-codes", default="", help="按需快速回填指定 ETF 代码（逗号分隔）")
    ap.add_argument("--start", default="", help="回填起始日 YYYY-MM-DD（可选）")
    ap.add_argument("--dry-run", action="store_true", help="不写入 Supabase，仅演练")
    args = ap.parse_args()

    try:
        collect.start_budget()
        if args.backfill_codes.strip():
            codes = [c.strip() for c in args.backfill_codes.split(",") if c.strip()]
            ok = collect.run_backfill_codes(
                codes,
                start_date=(args.start.strip() or None),
                dry_run=args.dry_run,
            )
            sys.exit(0 if ok else 1)

        ok = collect.run_daily(no_report_check=args.no_report_check, dry_run=args.dry_run)
        if ok == collect.SKIP:
            if args.strict_source and not collect.succeeded_today(dry_run=args.dry_run):
                log.error("数据源整体不可达，且今天尚无一次成功采集 → 以失败退出（触发告警）")
                sys.exit(1)
            log.warning("数据源整体不可达 → 本次跳过，正常退出")
            sys.exit(0)
        sys.exit(0 if ok else 1)
    except KeyboardInterrupt:
        log.warning("用户中断")
        sys.exit(130)
    except Exception as e:  # noqa
        collect.write_run_error(f"每日采集异常：{type(e).__name__}: {e}", dry_run=args.dry_run)
        log.exception("每日采集异常")
        sys.exit(1)


if __name__ == "__main__":
    main()
