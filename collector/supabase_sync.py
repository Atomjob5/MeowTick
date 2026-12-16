# -*- coding: utf-8 -*-
"""
Supabase PostgREST 同步客户端（纯 requests，零第三方 SDK）。

写入全部走 SUPABASE_SERVICE_ROLE_KEY，绕过 RLS 并支持每线程独立 TLS 会话与分批并发幂等 UPSERT。
"""
import time
import logging
import threading
from datetime import datetime, timezone
from concurrent.futures import ThreadPoolExecutor, as_completed

import requests
from requests.adapters import HTTPAdapter

import config as C

log = logging.getLogger("supabase_sync")


class SupabaseError(RuntimeError):
    """Supabase PostgREST 请求失败。"""


class SupabaseStore:
    def __init__(self, url=None, service_role_key=None, dry_run=False, session=None):
        self.url = (url if url is not None else C.SUPABASE_URL).strip().rstrip("/")
        self.key = (service_role_key if service_role_key is not None else C.SUPABASE_SERVICE_ROLE_KEY).strip()
        self.dry_run = dry_run
        self._custom_session = session
        self._local = threading.local()
        if not self.dry_run and (not self.url or not self.key):
            raise ValueError("缺少 SUPABASE_URL 或 SUPABASE_SERVICE_ROLE_KEY 环境变量")

    def _get_session(self):
        if self._custom_session is not None:
            return self._custom_session
        sess = getattr(self._local, "session", None)
        if sess is None:
            sess = requests.Session()
            adapter = HTTPAdapter(pool_connections=8, pool_maxsize=8)
            sess.mount("https://", adapter)
            sess.mount("http://", adapter)
            self._local.session = sess
        return sess

    def _reset_thread_session(self):
        if self._custom_session is not None:
            return
        sess = getattr(self._local, "session", None)
        if sess is not None:
            try:
                sess.close()
            except Exception:  # noqa
                pass
            self._local.session = None

    def _headers(self, prefer=None, extra=None):
        h = {
            "apikey": self.key,
            "Authorization": f"Bearer {self.key}",
            "Content-Type": "application/json",
        }
        if prefer:
            h["Prefer"] = prefer
        if extra:
            h.update(extra)
        return h

    def _rest_url(self, table):
        return f"{self.url}/rest/v1/{table}"

    def _request_with_retry(self, method, url, **kwargs):
        max_retries = max(C.MAX_RETRIES, 5)
        last_err = None
        for attempt in range(1, max_retries + 2):
            sess = self._get_session()
            try:
                resp = sess.request(method, url, timeout=C.SUPABASE_TIMEOUT, **kwargs)
                if 200 <= resp.status_code < 300:
                    return resp
                if resp.status_code in (429, 500, 502, 503, 504) and attempt <= max_retries:
                    last_err = f"HTTP {resp.status_code}: {resp.text[:200]}"
                    time.sleep(min(6.0, 1.2 * attempt))
                    continue
                raise SupabaseError(f"{method} {url} -> HTTP {resp.status_code}: {resp.text[:400]}")
            except requests.RequestException as exc:
                last_err = exc
                self._reset_thread_session()
                if attempt <= max_retries:
                    time.sleep(min(6.0, 1.2 * attempt))
                    continue
                raise SupabaseError(f"{method} {url} 网络失败: {exc}") from exc
        raise SupabaseError(f"{method} {url} 重试耗尽: {last_err}")

    def _select_all(self, table, params=None, page_size=1000, single_page=False):
        if self.dry_run:
            return []
        rows = []
        offset = 0
        base_params = dict(params or {})
        while True:
            p = dict(base_params)
            p["limit"] = str(page_size)
            p["offset"] = str(offset)
            resp = self._request_with_retry(
                "GET",
                self._rest_url(table),
                params=p,
                headers=self._headers(),
            )
            batch = resp.json() if resp.text.strip() else []
            rows.extend(batch)
            if single_page or len(batch) < page_size:
                break
            offset += page_size
        return rows

    # ------------------------------------------------------------------
    # 读取方法
    # ------------------------------------------------------------------
    def get_meta(self):
        if self.dry_run:
            return {}
        rows = self._select_all("radar_meta", {"id": "eq.1"}, page_size=1, single_page=True)
        return rows[0] if rows else {}

    def get_etfs(self):
        if self.dry_run:
            return []
        return self._select_all("etfs", {"select": "*"})

    def get_industry_id_map(self):
        if self.dry_run:
            return {}
        rows = self._select_all("industries", {"select": "industry,id"})
        return {r["industry"]: r["id"] for r in rows if r.get("industry") is not None}

    def get_existing_share_dates_by_code(self):
        """返回 {code: set(trade_date)}，用于上/深交所份额增量补缺。"""
        if self.dry_run:
            return {}
        rows = self._select_all(
            "etf_daily_series",
            {"select": "code,trade_date", "total_share": "not.is.null", "order": "trade_date.asc"},
            page_size=1000,
        )
        by_code = {}
        for r in rows:
            c = r.get("code")
            d = r.get("trade_date")
            if c and d:
                by_code.setdefault(c, set()).add(str(d)[:10])
        return by_code

    def get_series_for_codes(self, codes, since_date=None):
        """返回 (price_map, share_map)，每个为 {code: {date: float}}。"""
        price_map = {c: {} for c in codes}
        share_map = {c: {} for c in codes}
        if self.dry_run or not codes:
            return price_map, share_map
        params = {"select": "code,trade_date,close_price,total_share", "order": "trade_date.asc"}
        if since_date:
            params["trade_date"] = f"gte.{since_date}"
        rows = self._select_all("etf_daily_series", params, page_size=1000)
        code_set = set(codes)
        for r in rows:
            c = r.get("code")
            if c not in code_set:
                continue
            d = str(r.get("trade_date", ""))[:10]
            if not d:
                continue
            if r.get("close_price") is not None:
                price_map[c][d] = float(r["close_price"])
            if r.get("total_share") is not None:
                share_map[c][d] = float(r["total_share"])
        return price_map, share_map

    def get_holder_periods(self):
        """返回从 etf_holder_periods 读出的全量历史报告期记录列表。"""
        if self.dry_run:
            return []
        return self._select_all("etf_holder_periods", {"select": "*", "order": "report_date.asc"})

    def get_market_etfs(self):
        """返回 market_etfs 表全部记录（ETF 市场全量标的）。"""
        if self.dry_run:
            return []
        return self._select_all("market_etfs", {"select": "*"})

    def get_market_industries(self):
        """返回 market_industries 表全部记录。"""
        if self.dry_run:
            return []
        return self._select_all("market_industries", {"select": "*"})

    def call_rpc(self, func_name, payload=None):
        """调用 Supabase Postgres RPC 函数。"""
        if self.dry_run:
            log.info("[dry-run] rpc %s", func_name)
            return {}
        resp = self._request_with_retry(
            "POST",
            f"{self.url}/rest/v1/rpc/{func_name}",
            headers=self._headers(),
            json=(payload if payload is not None else {}),
        )
        return resp.json() if resp.text.strip() else {}

    def has_collector_runs(self):
        """collector_runs 表是否已有记录，用于种子导入幂等防重复。"""
        if self.dry_run:
            return False
        rows = self._select_all("collector_runs", {"select": "id"}, page_size=1, single_page=True)
        return len(rows) > 0

    def succeeded_today(self, today_prefix):
        """今天（北京时间 YYYY-MM-DD）是否已有 status='ok' 的运行记录。"""
        if self.dry_run:
            return False
        rows = self._select_all(
            "collector_runs",
            {
                "select": "id,run_at_cn,status",
                "run_at_cn": f"like.{today_prefix}*",
                "status": "eq.ok",
            },
            page_size=1,
            single_page=True,
        )
        return len(rows) > 0

    # ------------------------------------------------------------------
    # 写入方法（分批 / 并发幂等 UPSERT）
    # ------------------------------------------------------------------
    def upsert_rows(self, table, rows, on_conflict, batch_size=None, workers=1, progress_cb=None):
        if not rows:
            return 0
        bs = batch_size or C.SUPABASE_BATCH_SIZE
        total_rows = len(rows)
        if self.dry_run:
            log.info("[dry-run] upsert %s: %d 行 (on_conflict=%s)", table, total_rows, on_conflict)
            if progress_cb:
                progress_cb(total_rows, total_rows)
            return total_rows

        headers = self._headers(prefer="resolution=merge-duplicates,return=minimal")
        params = {"on_conflict": on_conflict}
        url = self._rest_url(table)
        chunks = [rows[i : i + bs] for i in range(0, total_rows, bs)]

        def _send(chunk):
            self._request_with_retry("POST", url, params=params, headers=headers, json=chunk)
            return len(chunk)

        done_rows = 0
        if workers > 1 and len(chunks) > 1:
            with ThreadPoolExecutor(max_workers=workers) as ex:
                futs = [ex.submit(_send, ch) for ch in chunks]
                for fut in as_completed(futs):
                    done_rows += fut.result()
                    if progress_cb:
                        progress_cb(done_rows, total_rows)
        else:
            for ch in chunks:
                done_rows += _send(ch)
                if progress_cb:
                    progress_cb(done_rows, total_rows)

        log.info("Supabase UPSERT %s: %d 行", table, done_rows)
        return done_rows

    def delete_not_in(self, table, column, keep_values):
        if not keep_values:
            return
        if self.dry_run:
            log.info("[dry-run] prune %s where %s not in (%d items)", table, column, len(keep_values))
            return
        existing = self._select_all(table, {"select": column})
        keep_set = set(keep_values)
        stale = [r[column] for r in existing if r.get(column) not in keep_set]
        for val in stale:
            self._request_with_retry(
                "DELETE",
                self._rest_url(table),
                params={column: f"eq.{val}"},
                headers=self._headers(prefer="return=minimal"),
            )
        if stale:
            log.info("清理过期行 %s.%s: %d 行", table, column, len(stale))

    def sync_full_snapshot(self, meta_row, industry_rows, etf_rows):
        if meta_row:
            self.upsert_rows("radar_meta", [meta_row], on_conflict="id")
        if industry_rows:
            self.upsert_rows("industries", industry_rows, on_conflict="industry")
            self.delete_not_in("industries", "industry", [r["industry"] for r in industry_rows])
        if etf_rows:
            self.upsert_rows("etfs", etf_rows, on_conflict="code")
            self.delete_not_in("etfs", "code", [r["code"] for r in etf_rows])

    def upsert_daily_series(self, rows, batch_size=None, workers=1, progress_cb=None):
        return self.upsert_rows(
            "etf_daily_series",
            rows,
            on_conflict="code,trade_date",
            batch_size=batch_size,
            workers=workers,
            progress_cb=progress_cb,
        )

    def upsert_industry_trends(self, rows, batch_size=None, workers=1, progress_cb=None):
        return self.upsert_rows(
            "industry_daily_trends",
            rows,
            on_conflict="industry,trade_date",
            batch_size=batch_size,
            workers=workers,
            progress_cb=progress_cb,
        )

    def upsert_holder_periods(self, rows, batch_size=None, workers=1, progress_cb=None):
        return self.upsert_rows(
            "etf_holder_periods",
            rows,
            on_conflict="code,report_date",
            batch_size=batch_size,
            workers=workers,
            progress_cb=progress_cb,
        )

    def upsert_market_industries(self, rows, batch_size=None, workers=1, progress_cb=None):
        return self.upsert_rows(
            "market_industries",
            rows,
            on_conflict="industry",
            batch_size=batch_size,
            workers=workers,
            progress_cb=progress_cb,
        )

    def upsert_market_etfs(self, rows, batch_size=None, workers=1, progress_cb=None):
        return self.upsert_rows(
            "market_etfs",
            rows,
            on_conflict="code",
            batch_size=batch_size,
            workers=workers,
            progress_cb=progress_cb,
        )

    def insert_collector_run(self, run_row):
        return self.insert_collector_runs([run_row])

    def insert_collector_runs(self, run_rows):
        if not run_rows:
            return 0
        if self.dry_run:
            log.info("[dry-run] insert collector_runs: %d 行", len(run_rows))
            return len(run_rows)
        self._request_with_retry(
            "POST",
            self._rest_url("collector_runs"),
            headers=self._headers(prefer="return=minimal"),
            json=run_rows,
        )
        log.info("Supabase 写入 collector_runs: %d 行", len(run_rows))
        return len(run_rows)

    # ------------------------------------------------------------------
    # 任务队列 RPC 与状态管理（collector_runs 任务表）
    # ------------------------------------------------------------------
    def enqueue_task(
        self,
        task_type,
        payload=None,
        trigger_source="schedule",
        priority=None,
        dedupe_key=None,
        max_attempts=None,
        scheduled_for=None,
    ):
        eff_priority = C.TASK_PRIORITIES.get(task_type, 50) if priority is None else int(priority)
        eff_attempts = C.DEFAULT_MAX_ATTEMPTS if max_attempts is None else int(max_attempts)
        rpc_payload = {
            "p_task_type": task_type,
            "p_payload": payload if payload is not None else {},
            "p_trigger_source": trigger_source or "schedule",
            "p_priority": eff_priority,
            "p_dedupe_key": dedupe_key,
            "p_max_attempts": eff_attempts,
        }
        if scheduled_for is not None:
            rpc_payload["p_scheduled_for"] = scheduled_for
        if self.dry_run:
            log.info(
                "[dry-run] enqueue_task: type=%s priority=%s dedupe=%s payload=%s",
                task_type, eff_priority, dedupe_key, rpc_payload["p_payload"],
            )
            return {
                "id": 0,
                "task_type": task_type,
                "mode": task_type,
                "status": "pending",
                "priority": eff_priority,
                "payload_json": rpc_payload["p_payload"],
                "trigger_source": rpc_payload["p_trigger_source"],
                "dedupe_key": dedupe_key,
                "attempt_count": 0,
                "max_attempts": eff_attempts,
            }
        return self.call_rpc("enqueue_collector_task", rpc_payload)

    def list_pending_tasks(self, task_types=None, limit=20, include_delayed=True):
        if self.dry_run:
            return []
        params = {
            "select": (
                "id,task_type,status,priority,payload_json,trigger_source,"
                "dedupe_key,attempt_count,max_attempts,created_at,scheduled_for,warnings_json"
            ),
            "status": "eq.pending",
            "order": "priority.asc,scheduled_for.asc,id.asc",
        }
        if task_types:
            params["task_type"] = f"in.({','.join(task_types)})"
        if not include_delayed:
            params["scheduled_for"] = f"lte.{datetime.now(timezone.utc).isoformat()}"
        return self._select_all("collector_runs", params, page_size=limit, single_page=True)

    def claim_next_task(self, worker_id, task_types=None, stale_minutes=None):
        if self.dry_run:
            log.info("[dry-run] claim_next_task: worker=%s", worker_id)
            return None
        rpc_payload = {
            "p_worker_id": worker_id,
            "p_task_types": list(task_types) if task_types else None,
            "p_stale_minutes": C.STALE_TASK_MINUTES if stale_minutes is None else int(stale_minutes),
        }
        res = self.call_rpc("claim_next_collector_task", rpc_payload)
        if isinstance(res, list):
            return res[0] if res else None
        if isinstance(res, dict) and res.get("id"):
            return res
        return None

    def complete_task(
        self,
        task_id,
        status,
        trade_date=None,
        is_new_trading_day=False,
        num_nt_etfs=None,
        num_industries=None,
        report_rescan=False,
        duration_sec=None,
        warnings=None,
        errors=None,
        stats=None,
        retry_delay_sec=None,
        is_checkpoint=False,
    ):
        if self.dry_run:
            log.info("[dry-run] complete_task id=%s status=%s", task_id, status)
            return None
        rpc_payload = {
            "p_task_id": int(task_id),
            "p_status": status,
            "p_trade_date": trade_date,
            "p_is_new_trading_day": bool(is_new_trading_day),
            "p_num_nt_etfs": num_nt_etfs,
            "p_num_industries": num_industries,
            "p_report_rescan": bool(report_rescan),
            "p_duration_sec": duration_sec,
            "p_warnings": list(warnings or []),
            "p_errors": list(errors or []),
            "p_stats": dict(stats or {}),
            "p_retry_delay_sec": retry_delay_sec,
            "p_is_checkpoint": bool(is_checkpoint),
        }
        res = self.call_rpc("complete_collector_task", rpc_payload)
        if isinstance(res, list):
            return res[0] if res else None
        if isinstance(res, dict) and res.get("id"):
            return res
        return None

    def heartbeat_task(self, task_id, worker_id=None, stats=None):
        if self.dry_run or not task_id:
            return
        self.call_rpc(
            "heartbeat_collector_task",
            {"p_task_id": int(task_id), "p_worker_id": worker_id, "p_stats": stats},
        )

    def has_succeeded_task_today(self, task_type, today_prefix, require_new_trading_day=False):
        if self.dry_run:
            return False
        params = {
            "select": "id,run_at_cn,task_type,status,is_new_trading_day",
            "task_type": f"eq.{task_type}",
            "run_at_cn": f"like.{today_prefix}*",
            "status": "eq.ok",
        }
        if require_new_trading_day:
            params["is_new_trading_day"] = "is.true"
        rows = self._select_all("collector_runs", params, page_size=1, single_page=True)
        return len(rows) > 0

    def update_market_etf_sync_error(self, code, sync_status, sync_error=None):
        if self.dry_run or not code:
            return
        self._request_with_retry(
            "PATCH",
            self._rest_url("market_etfs"),
            params={"code": f"eq.{code}"},
            headers=self._headers(prefer="return=minimal"),
            json={"sync_status": sync_status, "sync_error": sync_error},
        )
