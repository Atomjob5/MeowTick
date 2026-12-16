# -*- coding: utf-8 -*-
"""
MeowTick 任务队列调度与执行入口（将 collector_runs 改造为任务表）。

支持三阶段执行（与 GitHub Actions 步骤一/二/三 一一对应）：
  1. enqueue      : 向 collector_runs 插入待开始的任务（支持 --auto-schedule 与显式任务类型）
  2. list-pending : 获取并打印当前待开始的任务列表（输出 GITHUB_OUTPUT）
  3. run          : 原子领取待开始任务 -> 执行对应采集函数 -> 回写完成/重试/失败状态
"""
import os
import sys
import time
import socket
import argparse
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import config as C  # noqa: E402
import collect  # noqa: E402
from supabase_sync import SupabaseStore  # noqa: E402

CN_TZ = timezone(timedelta(hours=8))
REPORT_SEASON_MONTHS = {3, 4, 8, 9}


def normalize_task_type(raw: str) -> str:
    val = (raw or "").strip()
    mapped = C.TASK_TYPE_ALIASES.get(val, val)
    if mapped not in C.TASK_TYPES:
        raise ValueError(f"不支持的任务类型: {raw}（可选: {', '.join(C.TASK_TYPES)}）")
    return mapped


def _parse_bool(raw) -> bool:
    if isinstance(raw, bool):
        return raw
    return str(raw or "").strip().lower() in ("1", "true", "yes", "y", "on")


def _parse_codes(raw) -> list[str]:
    if not raw:
        return []
    if isinstance(raw, list):
        items = raw
    else:
        items = str(raw).split(",")
    out = []
    seen = set()
    for item in items:
        c = str(item).strip()
        if len(c) == 6 and c.isdigit() and c not in seen:
            seen.add(c)
            out.append(c)
    return out


def _write_github_output(values: dict):
    out_path = os.environ.get("GITHUB_OUTPUT", "").strip()
    if not out_path:
        return
    try:
        with open(out_path, "a", encoding="utf-8") as f:
            for k, v in values.items():
                f.write(f"{k}={v}\n")
    except OSError:
        pass


def auto_enqueue_scheduled_tasks(store: SupabaseStore, trigger_source: str = "schedule", log=None) -> list[dict]:
    """定时任务自动编排：按当日完成情况、报告披露窗口与关注池待回填状态插入待开始任务。"""
    now_dt = datetime.now(CN_TZ)
    today_cn = now_dt.strftime("%Y-%m-%d")
    enqueued = []

    if not store.has_succeeded_task_today("daily_sync", today_cn, require_new_trading_day=True):
        t = store.enqueue_task(
            "daily_sync",
            payload={},
            trigger_source=trigger_source,
            priority=C.TASK_PRIORITIES["daily_sync"],
            dedupe_key=f"daily_sync:{today_cn}",
        )
        enqueued.append(t)
        if log:
            log.info("入队每日增量同步任务：id=%s dedupe=daily_sync:%s", t.get("id"), today_cn)
    elif log:
        log.info("今日 (%s) 已完成新交易日 daily_sync，跳过重复入队", today_cn)

    should_check_holders = (now_dt.weekday() == 0) or (now_dt.month in REPORT_SEASON_MONTHS)
    if should_check_holders:
        if not store.has_succeeded_task_today("holder_sync", today_cn, require_new_trading_day=False):
            t = store.enqueue_task(
                "holder_sync",
                payload={"force": False},
                trigger_source=trigger_source,
                priority=C.TASK_PRIORITIES["holder_sync"],
                dedupe_key=f"holder_sync:{today_cn}",
            )
            enqueued.append(t)
            if log:
                log.info("入队股东信息同步检查任务：id=%s dedupe=holder_sync:%s", t.get("id"), today_cn)

    try:
        market_rows = store.get_market_etfs()
    except Exception as exc:  # noqa
        market_rows = []
        if log:
            log.warning("检查 ETF 市场待回填标的失败：%s", exc)

    pending_market = [
        row for row in market_rows
        if row.get("is_active", True)
        and not row.get("is_excluded", False)
        and row.get("sync_status") == "pending_backfill"
        and row.get("code")
    ]
    if pending_market:
        pending_market.sort(key=lambda r: float(r.get("market_value") or 0), reverse=True)
        batch_size = max(1, int(C.MARKET_BACKFILL_BATCH_SIZE))
        chunk = pending_market[:batch_size]
        codes = [str(r["code"]).strip() for r in chunk]
        starts = [str(r["backfill_start_date"])[:10] for r in chunk if r.get("backfill_start_date")]
        payload = {"scope": "batch", "codes": codes}
        if starts:
            payload["start_date"] = min(starts)
        t = store.enqueue_task(
            "market_backfill_sync",
            payload=payload,
            trigger_source="auto_market",
            priority=C.TASK_PRIORITIES["market_backfill_sync"],
            dedupe_key=f"market_backfill:auto:{today_cn}",
        )
        enqueued.append(t)
        if log:
            log.info("入队 ETF 市场待回填批次：id=%s count=%d", t.get("id"), len(codes))

    return enqueued


def enqueue_explicit_task(
    store: SupabaseStore,
    raw_task_type: str,
    codes_raw="",
    start_date="",
    force=False,
    no_holder_history=False,
    only_pending=False,
    trigger_source: str = "workflow_dispatch",
    dedupe_key: str = None,
    log=None,
) -> dict:
    task_type = normalize_task_type(raw_task_type)
    codes = _parse_codes(codes_raw)
    payload = {}
    if codes:
        payload["codes"] = codes
    if start_date and str(start_date).strip():
        payload["start_date"] = str(start_date).strip()[:10]
    if _parse_bool(force):
        payload["force"] = True
    if _parse_bool(no_holder_history):
        payload["no_holder_history"] = True
    if _parse_bool(only_pending):
        payload["only_pending"] = True

    if task_type == "etf_sync" and not codes:
        raise ValueError("etf_sync 任务必须提供至少一个有效的 6 位 ETF 代码（--codes）")

    today_cn = datetime.now(CN_TZ).strftime("%Y-%m-%d")
    eff_dedupe = dedupe_key
    if eff_dedupe is None:
        if task_type == "etf_sync":
            eff_dedupe = f"etf_sync:{','.join(codes)}"
        elif task_type in ("daily_sync", "holder_sync", "market_daily_sync") and not payload.get("force"):
            eff_dedupe = f"{task_type}:{today_cn}"

    task = store.enqueue_task(
        task_type,
        payload=payload,
        trigger_source=trigger_source,
        priority=C.TASK_PRIORITIES.get(task_type, 50),
        dedupe_key=eff_dedupe,
    )
    if log:
        log.info(
            "任务已入队 collector_runs：id=%s type=%s status=%s priority=%s payload=%s",
            task.get("id"), task.get("task_type"), task.get("status"), task.get("priority"), payload,
        )
    return task


def list_pending_and_report(
    store: SupabaseStore,
    task_types=None,
    limit=20,
    include_delayed: bool = True,
    log=None,
) -> list[dict]:
    rows = store.list_pending_tasks(task_types=task_types, limit=limit, include_delayed=include_delayed)
    if log:
        label = "待开始任务" if include_delayed else "立即可执行的待开始任务"
        log.info("collector_runs 当前%s共 %d 条", label, len(rows))
        for r in rows:
            log.info(
                "  - task#%s [%s] priority=%s attempt=%s/%s source=%s scheduled=%s payload=%s",
                r.get("id"),
                r.get("task_type"),
                r.get("priority"),
                r.get("attempt_count"),
                r.get("max_attempts"),
                r.get("trigger_source"),
                r.get("scheduled_for"),
                r.get("payload_json"),
            )
    _write_github_output({
        "pending_count": str(len(rows)),
        "task_ids": ",".join(str(r.get("id")) for r in rows if r.get("id") is not None),
    })
    return rows


def run_pending_tasks(
    store: SupabaseStore,
    worker_id: str,
    task_types=None,
    max_tasks: int = 10,
    strict_source: bool = False,
    retry_delay_sec: int = None,
    max_wall_sec: int = None,
    log=None,
) -> tuple[int, bool]:
    """领取并执行待开始任务队列，返回 (executed_count, should_fail_exit)。"""
    executed = 0
    should_fail = False
    eff_retry_delay = C.RETRY_DELAY_SEC if retry_delay_sec is None else retry_delay_sec
    today_cn = datetime.now(CN_TZ).strftime("%Y-%m-%d")
    wall_t0 = time.time()

    while executed < max_tasks:
        if executed > 0 and max_wall_sec and max_wall_sec > 0:
            elapsed = time.time() - wall_t0
            if elapsed >= max_wall_sec:
                if log:
                    log.info(
                        "本轮已连续运行 %.0fs（达到上限 %ds），停止领取新任务，交由后续续跑继续消费",
                        elapsed, max_wall_sec,
                    )
                break

        task = store.claim_next_task(worker_id, task_types=task_types, stale_minutes=C.STALE_TASK_MINUTES)
        if not task:
            if executed == 0 and log:
                log.info("当前无可执行的待开始任务（可能无任务或仍在重试退避窗口）")
            break

        executed += 1
        task_id = task["id"]
        task_type = task.get("task_type") or "daily_sync"
        payload = task.get("payload_json") or {}
        attempt = int(task.get("attempt_count") or 1)
        max_attempts = int(task.get("max_attempts") or C.DEFAULT_MAX_ATTEMPTS)
        prior_warnings = list(task.get("warnings_json") or [])
        t0 = time.time()

        if log:
            log.info(
                "===== 领取任务 #%s [%s]（第 %d/%d 次，worker=%s）=====",
                task_id, task_type, attempt, max_attempts, worker_id,
            )

        executor = collect.TASK_EXECUTORS.get(task_type)
        if executor is None:
            err_msg = f"未知任务类型: {task_type}"
            store.complete_task(
                task_id, "error", duration_sec=0.0,
                warnings=prior_warnings, errors=[err_msg], stats={},
            )
            should_fail = True
            continue

        collect.start_budget()
        try:
            res = executor(store, payload=payload, task=task)
            meta = collect.get_run_result() or {}
            duration_sec = meta.get("duration_sec")
            if duration_sec is None:
                duration_sec = round(time.time() - t0, 1)
            merged_warnings = prior_warnings + list(meta.get("warnings") or [])
            errors = list(meta.get("errors") or [])
            stats = dict(meta.get("stats") or {})

            if res == collect.CONTINUE:
                total_duration = round(float(task.get("duration_sec") or 0.0) + float(duration_sec or 0.0), 1)
                store.complete_task(
                    task_id,
                    "pending",
                    trade_date=meta.get("trade_date"),
                    is_new_trading_day=meta.get("is_new_trading_day", False),
                    num_nt_etfs=meta.get("num_nt_etfs"),
                    num_industries=meta.get("num_industries"),
                    report_rescan=meta.get("report_rescan", False),
                    duration_sec=total_duration,
                    warnings=merged_warnings,
                    errors=errors,
                    stats=stats,
                    retry_delay_sec=0,
                    is_checkpoint=True,
                )
                if log:
                    log.info(
                        "任务 #%s 已保存批次断点（已完成 %s/%s 批），置回 pending 等待下一轮无缝接力",
                        task_id, stats.get("completed_batches"), stats.get("total_batches"),
                    )
                break
            elif res == collect.RETRY:
                if attempt < max_attempts:
                    retry_msg = f"第 {attempt}/{max_attempts} 次遇到外部数据源不可达，已退避重新入队"
                    if retry_msg not in merged_warnings:
                        merged_warnings.append(retry_msg)
                    store.complete_task(
                        task_id,
                        "pending",
                        trade_date=meta.get("trade_date"),
                        is_new_trading_day=meta.get("is_new_trading_day", False),
                        num_nt_etfs=meta.get("num_nt_etfs"),
                        num_industries=meta.get("num_industries"),
                        report_rescan=meta.get("report_rescan", False),
                        duration_sec=duration_sec,
                        warnings=merged_warnings,
                        errors=errors,
                        stats=stats,
                        retry_delay_sec=eff_retry_delay,
                    )
                    if log:
                        log.warning("任务 #%s 遇到可重试访问失败，已重新入队（%ds 后重试）", task_id, eff_retry_delay)
                else:
                    exhausted_err = f"已达最大重试次数（{attempt}/{max_attempts}），数据源仍不可达"
                    errors.append(exhausted_err)
                    store.complete_task(
                        task_id,
                        "error",
                        trade_date=meta.get("trade_date"),
                        is_new_trading_day=meta.get("is_new_trading_day", False),
                        num_nt_etfs=meta.get("num_nt_etfs"),
                        num_industries=meta.get("num_industries"),
                        report_rescan=meta.get("report_rescan", False),
                        duration_sec=duration_sec,
                        warnings=merged_warnings,
                        errors=errors,
                        stats=stats,
                    )
                    if log:
                        log.error("任务 #%s 重试耗尽，标记为 error", task_id)
                    if task_type in ("etf_sync", "market_backfill_sync"):
                        for c in _parse_codes(payload.get("codes")):
                            try:
                                store.update_market_etf_sync_error(c, "error", exhausted_err)
                            except Exception:  # noqa
                                pass

                if strict_source and not store.has_succeeded_task_today(task_type, today_cn):
                    should_fail = True
            elif res is True:
                final_status = meta.get("status")
                if final_status not in ("ok", "warning", "error"):
                    final_status = "error" if errors else ("warning" if merged_warnings else "ok")
                total_duration = round(float(task.get("duration_sec") or 0.0) + float(duration_sec or 0.0), 1)
                store.complete_task(
                    task_id,
                    final_status,
                    trade_date=meta.get("trade_date"),
                    is_new_trading_day=meta.get("is_new_trading_day", False),
                    num_nt_etfs=meta.get("num_nt_etfs"),
                    num_industries=meta.get("num_industries"),
                    report_rescan=meta.get("report_rescan", False),
                    duration_sec=total_duration,
                    warnings=merged_warnings,
                    errors=errors,
                    stats=stats,
                )
                if final_status == "error":
                    should_fail = True
            else:
                if not errors:
                    errors = [f"任务 {task_type} 执行返回失败"]
                store.complete_task(
                    task_id,
                    "error",
                    trade_date=meta.get("trade_date"),
                    is_new_trading_day=meta.get("is_new_trading_day", False),
                    num_nt_etfs=meta.get("num_nt_etfs"),
                    num_industries=meta.get("num_industries"),
                    report_rescan=meta.get("report_rescan", False),
                    duration_sec=duration_sec,
                    warnings=merged_warnings,
                    errors=errors,
                    stats=stats,
                )
                should_fail = True
        except Exception as exc:  # noqa
            duration_sec = round(time.time() - t0, 1)
            err_text = f"任务执行异常：{type(exc).__name__}: {exc}"
            if log:
                log.exception("任务 #%s [%s] 执行异常", task_id, task_type)
            if attempt < max_attempts:
                prior_warnings.append(f"第 {attempt}/{max_attempts} 次执行异常已重新入队：{err_text}")
                store.complete_task(
                    task_id,
                    "pending",
                    duration_sec=duration_sec,
                    warnings=prior_warnings,
                    errors=[],
                    stats={},
                    retry_delay_sec=eff_retry_delay,
                )
            else:
                store.complete_task(
                    task_id,
                    "error",
                    duration_sec=duration_sec,
                    warnings=prior_warnings,
                    errors=[err_text],
                    stats={},
                )
                should_fail = True

    return executed, should_fail


def default_worker_id() -> str:
    run_id = os.environ.get("GITHUB_RUN_ID", "").strip()
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "").strip()
    if run_id:
        return f"gha-{run_id}-{attempt or '1'}"
    return f"local-{socket.gethostname()}-{os.getpid()}"


def main():
    log = collect.init_logging()
    ap = argparse.ArgumentParser(description="MeowTick collector_runs 任务队列管理器")
    sub = ap.add_subparsers(dest="command", required=True)

    p_enq = sub.add_parser("enqueue", help="向 collector_runs 插入待开始任务")
    p_enq.add_argument("--auto-schedule", action="store_true", help="定时槽位自动编排任务")
    p_enq.add_argument("--task-type", default="", help="显式任务类型（daily_sync/holder_sync/etf_sync/market_daily_sync/market_backfill_sync/full_init/deep_history_sync）")
    p_enq.add_argument("--codes", default="", help="etf_sync / market_backfill_sync 的 6 位 ETF 代码列表（逗号分隔）")
    p_enq.add_argument("--start", default="", help="起始日 YYYY-MM-DD（可选）")
    p_enq.add_argument("--force", default="false", help="是否强制执行（例如 holder_sync 强制重扫）")
    p_enq.add_argument("--no-holder-history", action="store_true", help="跳过全量历史报告期爬取")
    p_enq.add_argument("--only-pending", action="store_true", help="保留参数兼容")
    p_enq.add_argument("--trigger-source", default="schedule", help="触发来源标识")
    p_enq.add_argument("--dedupe-key", default=None, help="去重键（可选）")
    p_enq.add_argument("--strict-source", action="store_true", help="保留参数兼容")
    p_enq.add_argument("--dry-run", action="store_true", help="演练模式，不请求线上 Supabase")

    p_list = sub.add_parser("list-pending", help="获取并打印当前待开始的任务信息")
    p_list.add_argument("--task-types", default="", help="过滤任务类型（逗号分隔，可选）")
    p_list.add_argument("--limit", type=int, default=20, help="最多显示条数")
    p_list.add_argument("--ready-only", action="store_true", help="仅列出已到达 scheduled_for、可立即执行的任务")
    p_list.add_argument("--dry-run", action="store_true", help="演练模式")

    p_run = sub.add_parser("run", help="领取并执行 collector_runs 中的待开始任务")
    p_run.add_argument("--worker-id", default="", help="执行器标识")
    p_run.add_argument("--task-types", default="", help="仅执行指定类型（逗号分隔，可选）")
    p_run.add_argument("--max-tasks", type=int, default=10, help="单次最多连续领取执行的任务数")
    p_run.add_argument("--max-wall-sec", type=int, default=0, help="单轮最大运行时长（秒），超时后优雅停止领取新任务")
    p_run.add_argument("--strict-source", action="store_true", help="外部数据源不可达且当日尚无成功记录时返回非零退出码")
    p_run.add_argument("--retry-delay-sec", type=int, default=None, help="失败退避重试延迟秒数")
    p_run.add_argument("--dry-run", action="store_true", help="演练模式")

    args = ap.parse_args()
    store = SupabaseStore(dry_run=args.dry_run)

    if args.command == "enqueue":
        if args.auto_schedule:
            auto_enqueue_scheduled_tasks(store, trigger_source=args.trigger_source, log=log)
            sys.exit(0)
        if not args.task_type.strip():
            ap.error("enqueue 需指定 --auto-schedule 或 --task-type")
        enqueue_explicit_task(
            store,
            raw_task_type=args.task_type,
            codes_raw=args.codes,
            start_date=args.start,
            force=args.force,
            no_holder_history=args.no_holder_history,
            only_pending=args.only_pending,
            trigger_source=args.trigger_source,
            dedupe_key=args.dedupe_key,
            log=log,
        )
        sys.exit(0)

    if args.command == "list-pending":
        t_filter = [normalize_task_type(t) for t in args.task_types.split(",") if t.strip()] or None
        list_pending_and_report(
            store,
            task_types=t_filter,
            limit=args.limit,
            include_delayed=not args.ready_only,
            log=log,
        )
        sys.exit(0)

    if args.command == "run":
        t_filter = [normalize_task_type(t) for t in args.task_types.split(",") if t.strip()] or None
        wid = args.worker_id.strip() or default_worker_id()
        _cnt, should_fail = run_pending_tasks(
            store,
            worker_id=wid,
            task_types=t_filter,
            max_tasks=args.max_tasks,
            strict_source=args.strict_source,
            retry_delay_sec=args.retry_delay_sec,
            max_wall_sec=args.max_wall_sec or None,
            log=log,
        )
        sys.exit(1 if should_fail else 0)


if __name__ == "__main__":
    main()
