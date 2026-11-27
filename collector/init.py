# -*- coding: utf-8 -*-
"""初始化 / 全量采集入口（写入 Supabase Postgres）。"""
import os
import sys
import argparse
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import collect  # noqa: E402


def main():
    log = collect.init_logging()
    ap = argparse.ArgumentParser(description="MeowTick 初始化/全量采集")
    ap.add_argument("--start", default=None, help="起始日 YYYY-MM-DD（默认 config.DEFAULT_START_DATE）")
    ap.add_argument("--no-holder-history", action="store_true", help="跳过历史报告期持有人爬取")
    ap.add_argument("--deep-history", action="store_true", help="深度历史回补：扫描全市场历史报告期")
    ap.add_argument("--dry-run", action="store_true", help="不写入 Supabase，仅打印/演练")
    args = ap.parse_args()

    if args.deep_history:
        try:
            ok = collect.run_deep_history(dry_run=args.dry_run)
            sys.exit(0 if ok else 1)
        except KeyboardInterrupt:
            log.warning("用户中断")
            sys.exit(130)
        except Exception as e:  # noqa
            collect.write_run_error(f"深度回补异常：{type(e).__name__}: {e}", dry_run=args.dry_run)
            log.exception("深度回补异常")
            sys.exit(1)

    if args.start:
        try:
            datetime.strptime(args.start, "%Y-%m-%d")
        except ValueError:
            log.error("--start 格式应为 YYYY-MM-DD，例如 2016-01-01")
            sys.exit(2)

    try:
        collect.start_budget()
        ok = collect.run_init(
            start_date=args.start,
            no_holder_history=args.no_holder_history,
            dry_run=args.dry_run,
        )
        if ok == collect.SKIP:
            log.error("数据源不可达或全量重扫未跑完 → 请稍后重试")
            sys.exit(1)
        sys.exit(0 if ok else 1)
    except KeyboardInterrupt:
        log.warning("用户中断")
        sys.exit(130)
    except Exception as e:  # noqa
        collect.write_run_error(f"初始化异常：{type(e).__name__}: {e}", dry_run=args.dry_run)
        log.exception("初始化异常")
        sys.exit(1)


if __name__ == "__main__":
    main()
