# -*- coding: utf-8 -*-
import os
import sys
import threading
from datetime import date

import requests

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, COLLECTOR_DIR)

import collect
import sources as S
import task_runner
from supabase_sync import SupabaseStore


class _FakeResp:
    def __init__(self, status_code=200, payload=None, text="", json_exc=None):
        self.status_code = status_code
        self._payload = payload
        self.text = text
        self._json_exc = json_exc

    def json(self):
        if self._json_exc is not None:
            raise self._json_exc
        return self._payload


class _FakeSession:
    def __init__(self, responses):
        self.responses = list(responses)
        self.calls = []
        self._lock = threading.Lock()

    def request(self, method, url, **kwargs):
        with self._lock:
            self.calls.append((method, url, kwargs))
            item = self.responses.pop(0)
        if isinstance(item, Exception):
            raise item
        return item


def test_supabase_store_task_queue_rpcs():
    fake_sess = _FakeSession([
        _FakeResp(200, payload={"id": 101, "task_type": "etf_sync", "status": "pending"}, text="{...}"),
        _FakeResp(200, payload=[{"id": 101, "task_type": "etf_sync", "status": "pending"}], text="[...]"),
        _FakeResp(200, payload=[{"id": 101, "task_type": "etf_sync", "status": "running", "attempt_count": 1}], text="[...]"),
        _FakeResp(200, payload=[], text="[]"),
        _FakeResp(200, payload=[{"id": 101, "task_type": "etf_sync", "status": "ok"}], text="[...]"),
        _FakeResp(200, payload=[{"id": 101}], text="[...]"),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)

    enq = store.enqueue_task("etf_sync", payload={"codes": ["510300"]}, trigger_source="manual", dedupe_key="etf_sync:510300")
    assert enq["id"] == 101

    pending = store.list_pending_tasks(task_types=["etf_sync"])
    assert len(pending) == 1 and pending[0]["id"] == 101

    claimed = store.claim_next_task("worker-a", task_types=["etf_sync"])
    assert claimed["status"] == "running" and claimed["attempt_count"] == 1

    empty_claim = store.claim_next_task("worker-b", task_types=["etf_sync"])
    assert empty_claim is None

    done = store.complete_task(101, "ok", trade_date="2026-11-30", duration_sec=4.2, stats={"daily_rows": 10})
    assert done["status"] == "ok"

    assert store.has_succeeded_task_today("daily_sync", "2026-12-01", require_new_trading_day=True) is True


def test_task_runner_enqueue_auto_schedule_and_list_pending(monkeypatch, tmp_path):
    class _MockQueueStore:
        def __init__(self):
            self.enqueued = []
            self.next_id = 1

        def has_succeeded_task_today(self, task_type, today_prefix, require_new_trading_day=False):
            return False

        def get_market_etfs(self):
            return [
                {"code": "159516", "is_active": True, "is_excluded": False, "sync_status": "pending_backfill", "backfill_start_date": "2025-01-01", "market_value": 1e9},
                {"code": "510300", "is_active": True, "is_excluded": False, "sync_status": "synced", "backfill_start_date": None, "market_value": 5e10},
            ]

        def enqueue_task(self, task_type, payload=None, trigger_source="schedule", priority=50, dedupe_key=None, max_attempts=3):
            for item in self.enqueued:
                if dedupe_key and item["dedupe_key"] == dedupe_key and item["status"] in ("pending", "running"):
                    return item
            row = {
                "id": self.next_id,
                "task_type": task_type,
                "payload_json": payload or {},
                "trigger_source": trigger_source,
                "priority": priority,
                "dedupe_key": dedupe_key,
                "status": "pending",
                "attempt_count": 0,
                "max_attempts": max_attempts,
                "scheduled_for": "2026-12-01T01:23:00Z",
            }
            self.next_id += 1
            self.enqueued.append(row)
            return row

        def list_pending_tasks(self, task_types=None, limit=20, include_delayed=True):
            return sorted(self.enqueued, key=lambda x: (x["priority"], x["id"]))

    class _FakeDatetime:
        @classmethod
        def now(cls, tz=None):
            from datetime import datetime
            return datetime(2026, 3, 2, 9, 23, 0, tzinfo=tz)  # Monday in March report season

    monkeypatch.setattr(task_runner, "datetime", _FakeDatetime)
    out_file = tmp_path / "gh_output.txt"
    monkeypatch.setenv("GITHUB_OUTPUT", str(out_file))

    store = _MockQueueStore()
    added = task_runner.auto_enqueue_scheduled_tasks(store, trigger_source="schedule")
    assert [t["task_type"] for t in added] == ["daily_sync", "holder_sync", "market_backfill_sync"]
    assert added[2]["payload_json"] == {"scope": "batch", "codes": ["159516"], "start_date": "2025-01-01"}

    # Re-running auto_enqueue deduplicates cleanly
    added_again = task_runner.auto_enqueue_scheduled_tasks(store, trigger_source="schedule")
    assert len(store.enqueued) == 3
    assert [t["id"] for t in added_again] == [1, 2, 3]

    pending = task_runner.list_pending_and_report(store)
    assert [p["task_type"] for p in pending] == ["market_backfill_sync", "daily_sync", "holder_sync"]
    output_text = out_file.read_text(encoding="utf-8")
    assert "pending_count=3" in output_text
    assert "task_ids=3,1,2" in output_text


def test_task_runner_run_handles_retry_exhaustion_and_exception(monkeypatch):
    class _InMemStore:
        def __init__(self, tasks):
            self.tasks = list(tasks)
            self.sync_errors = []

        def claim_next_task(self, worker_id, task_types=None, stale_minutes=35):
            for t in self.tasks:
                if t["status"] == "pending":
                    t["status"] = "running"
                    t["worker_id"] = worker_id
                    t["attempt_count"] += 1
                    return dict(t)
            return None

        def complete_task(self, task_id, status, **kwargs):
            for t in self.tasks:
                if t["id"] == task_id:
                    t["status"] = status
                    t["warnings_json"] = kwargs.get("warnings", [])
                    t["errors_json"] = kwargs.get("errors", [])
                    t["stats_json"] = kwargs.get("stats", {})
                    return dict(t)
            return None

        def has_succeeded_task_today(self, task_type, today_prefix, require_new_trading_day=False):
            return False

        def update_market_etf_sync_error(self, code, sync_status, sync_error=None):
            self.sync_errors.append((code, sync_status, sync_error))

    tasks = [
        {"id": 1, "task_type": "daily_sync", "status": "pending", "payload_json": {}, "attempt_count": 0, "max_attempts": 3, "warnings_json": []},
        {"id": 2, "task_type": "etf_sync", "status": "pending", "payload_json": {"codes": ["510300"]}, "attempt_count": 2, "max_attempts": 3, "warnings_json": []},
        {"id": 3, "task_type": "market_daily_sync", "status": "pending", "payload_json": {}, "attempt_count": 2, "max_attempts": 3, "warnings_json": []},
        {"id": 4, "task_type": "holder_sync", "status": "pending", "payload_json": {}, "attempt_count": 0, "max_attempts": 3, "warnings_json": []},
    ]
    store = _InMemStore(tasks)

    def fake_daily(st, payload=None, task=None):
        collect.run_start("daily_sync", task_id=task["id"])
        collect.run_warn("SSE 超时")
        collect._record_run(st, None)
        return collect.RETRY

    def fake_etf(st, payload=None, task=None):
        collect.run_start("etf_sync", task_id=task["id"])
        collect.run_warn("SSE 仍不可达")
        collect._record_run(st, None)
        return collect.RETRY

    def fake_watch(st, payload=None, task=None):
        raise RuntimeError("boom")

    def fake_holder(st, payload=None, task=None):
        collect.run_start("holder_sync", task_id=task["id"])
        collect.RUN["stats"]["no_new_report"] = True
        collect._record_run(st, "2026-11-30", num_nt_etfs=52, num_industries=19)
        return True

    monkeypatch.setitem(collect.TASK_EXECUTORS, "daily_sync", fake_daily)
    monkeypatch.setitem(collect.TASK_EXECUTORS, "etf_sync", fake_etf)
    monkeypatch.setitem(collect.TASK_EXECUTORS, "market_daily_sync", fake_watch)
    monkeypatch.setitem(collect.TASK_EXECUTORS, "holder_sync", fake_holder)

    # Note: fake_daily requeues task 1 to pending; run with max_tasks=4 stops after claiming all 4
    # Wait: task 1 becomes pending again, so let's test task 1 individually or order carefully.
    # Let's mark task 1 with retry delay concept: in real DB scheduled_for moves forward; here claim_next_task skips already-claimed in test if we only test 1-by-1.
    store.tasks = [tasks[0]]
    executed, should_fail = task_runner.run_pending_tasks(store, "w1", max_tasks=1, strict_source=False)
    assert executed == 1 and should_fail is False
    assert tasks[0]["status"] == "pending"  # requeued on attempt 1/3

    store.tasks = [tasks[1]]
    executed, should_fail = task_runner.run_pending_tasks(store, "w1", max_tasks=1, strict_source=True)
    assert executed == 1 and should_fail is True
    assert tasks[1]["status"] == "error"  # exhausted 3/3
    assert store.sync_errors and store.sync_errors[0][0] == "510300"

    store.tasks = [tasks[2]]
    executed, should_fail = task_runner.run_pending_tasks(store, "w1", max_tasks=1)
    assert executed == 1 and should_fail is True
    assert tasks[2]["status"] == "error"
    assert "RuntimeError: boom" in tasks[2]["errors_json"][0]

    store.tasks = [tasks[3]]
    executed, should_fail = task_runner.run_pending_tasks(store, "w1", max_tasks=1)
    assert executed == 1 and should_fail is False
    assert tasks[3]["status"] == "ok"
    assert tasks[3]["stats_json"]["no_new_report"] is True


def test_split_executors_daily_holder_etf_and_stats_isolation(monkeypatch):
    class _SplitStore:
        def __init__(self):
            self.upserted = []
            self.snapshots = 0

        def get_meta(self):
            return {"trade_date": "2026-11-27", "report_date": "2025-12-31", "holder_periods": ["2025-12-31"]}

        def get_etfs(self):
            return [{
                "code": "510300",
                "name": "300ETF",
                "exchange": "sh",
                "industry": "宽基",
                "index_name": "沪深300",
                "total_share": 5.0e10,
                "report_share": 5.0e10,
                "close": 4.0,
                "nt_amount": 1.0e10,
                "nt_amount_prev": 1.0e10,
                "nt_ratio": 20.0,
                "nt_ratio_prev": 20.0,
                "nt_value": 4.0e10,
                "is_new": False,
                "report_date": "2025-12-31",
                "prev_report_date": "2025-06-30",
                "nt_holders_json": [{"name": "中央汇金", "group": "中央汇金", "amount": 1.0e10, "ratio": 20.0, "prev_ratio": 20.0, "is_new": False, "delta_ratio": 0.0}],
                "all_holders_json": [],
            }]

        def get_series_for_codes(self, codes, since_date=None):
            return (
                {c: {"2026-11-27": 4.0} for c in codes},
                {c: {"2026-11-27": 5.0e10} for c in codes},
            )

        def upsert_daily_series(self, rows):
            self.upserted.extend(rows)

        def upsert_industry_trends(self, rows):
            pass

        def get_industry_id_map(self):
            return {"宽基": 0}

        def sync_full_snapshot(self, meta_row, industry_rows, etf_rows):
            self.snapshots += 1

        def get_market_etfs(self):
            return [{"code": "159516", "exchange": "sz", "sync_status": "synced", "is_active": True, "is_excluded": False}]

        def get_market_industries(self):
            return []

        def upsert_market_industries(self, rows):
            return len(rows)

        def upsert_market_etfs(self, rows):
            return len(rows)

        def enqueue_task(self, *args, **kwargs):
            return {"id": 999}

        def call_rpc(self, name, payload=None):
            return {"num_etfs": 1}

    monkeypatch.setattr(collect.S, "fetch_szse_list", lambda: {"159516": {"name": "半导体设备ETF", "share": 1e9}})
    monkeypatch.setattr(collect.S, "fetch_tdx_daily_closes", lambda td: {"510300": 4.1, "159516": 1.2})
    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: ("2026-11-30", {"510300": {"name": "300ETF", "share": 5.1e10}}))

    def fake_prices(etfs, beg="0", cap_date=None):
        if collect.RUN is not None:
            collect.RUN["stats"][collect._stat_key("price_ok")] = len(etfs)
            collect.RUN["stats"][collect._stat_key("price_total")] = len(etfs)
        return {r["code"]: [["2026-11-30", 4.1]] for r in etfs}

    def fake_shares(etfs, td, sd, existing_by_code=None, prefetched_sse=None):
        if collect.RUN is not None:
            collect.RUN["stats"][collect._stat_key("share_days_added")] = 1
        return {r["code"]: [["2026-11-30", 5.1e10]] for r in etfs}

    monkeypatch.setattr(collect, "collect_prices", fake_prices)
    monkeypatch.setattr(collect, "backfill_share_history", fake_shares)

    st = _SplitStore()
    res = collect.execute_daily_sync(st, payload={}, task={"id": 50})
    assert res is True
    assert st.snapshots == 1
    meta = collect.get_run_result()
    assert meta["stats"]["price_ok"] == 1
    assert meta["stats"]["market_etfs_synced"] == 2

    # holder_sync checks report dates and short-circuits if no new report
    monkeypatch.setattr(collect.S, "fetch_report_dates", lambda code: ["2025-12-31"])
    res_h = collect.execute_holder_sync(st, payload={"force": False}, task={"id": 51})
    assert res_h is True
    assert collect.get_run_result()["stats"]["no_new_report"] is True

    # etf_sync for SZSE-only ETF skips SSE and uses fetch_latest_trade_date_fallback
    sse_called = []
    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: (sse_called.append(True), (None, {}))[1])
    monkeypatch.setattr(collect.S, "fetch_latest_trade_date_fallback", lambda: "2026-11-30")
    res_e = collect.execute_etf_sync(st, payload={"codes": ["159516"], "start_date": "2026-11-01"}, task={"id": 52})
    assert res_e is True
    assert sse_called == []
    assert collect.get_run_result()["trade_date"] == "2026-11-30"

    # market_daily_sync uses SZSE fallback when SSE is unreachable
    res_w = collect.execute_market_daily_sync(st, payload={}, task={"id": 53})
    assert res_w is True
    assert collect.get_run_result()["stats"]["market_etfs_synced"] == 1
    assert collect.get_run_result()["trade_date"] == "2026-11-30"


def test_sources_sse_circuit_breaker_and_weekend_skip(monkeypatch):
    S.reset_source_breakers()
    called_dates = []

    def fake_sse(date_str):
        called_dates.append(date_str)
        # First date is a valid non-trading holiday (transport_ok=True, empty result)
        # Next 3 dates fail transport (transport_ok=False) -> trips fast fail
        if len(called_dates) == 1:
            return {}, True, ""
        return {}, False, "ConnectTimeout"

    class _MockDate:
        @classmethod
        def now(cls, tz=None):
            from datetime import datetime
            return datetime(2026, 12, 1, 10, 0, 0, tzinfo=tz)  # Tuesday

    monkeypatch.setattr(S, "datetime", _MockDate)
    monkeypatch.setattr(S, "fetch_trading_calendar", lambda y, m: None)
    monkeypatch.setattr(S, "fetch_sse_shares_with_status", fake_sse)

    td, data = S.fetch_sse_shares_latest(max_lookback=12)
    assert td is None and data == {}
    # 12/01 Tue -> checks 11/30 Mon (ok empty), skips 11/29 Sun & 11/28 Sat,
    # checks 11/27 Fri (err1), 11/26 Thu (err2), 11/25 Wed (err3 -> stop!)
    assert called_dates == ["2026-11-30", "2026-11-27", "2026-11-26", "2026-11-25"]
    for ds in called_dates:
        y, m, d = map(int, ds.split("-"))
        assert date(y, m, d).weekday() < 5


def test_sources_em_circuit_breaker_and_sina_retry(monkeypatch):
    S.reset_source_breakers()
    em_attempts = []
    sina_attempts = []

    class _FakeEMSession:
        def get(self, url, **kwargs):
            em_attempts.append(url)
            raise requests.exceptions.ConnectTimeout("EM blocked")

    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _FakeEMSession())
    monkeypatch.setattr(S, "_reset_thread_session", lambda kind: None)
    monkeypatch.setattr(S.subprocess, "run", lambda *a, **kw: (_ for _ in ()).throw(RuntimeError("curl timeout")))
    monkeypatch.setattr(S.time, "sleep", lambda _: None)
    monkeypatch.setattr(S, "fetch_kline_sina_closes", lambda code, ex, beg="0": (sina_attempts.append(code), [["2026-11-30", 4.0]])[1])

    # 3 failed EM calls open the circuit breaker
    for code in ("510300", "510310", "510330"):
        series, src = S.fetch_close_series(code, "sh")
        assert src == "sina" and series == [["2026-11-30", 4.0]]

    calls_before_open = len(em_attempts)
    assert S._EM_BREAKER.is_open() is True

    # 4th call bypasses EM completely and goes straight to Sina
    series4, src4 = S.fetch_close_series("510500", "sh")
    assert src4 == "sina"
    assert len(em_attempts) == calls_before_open
    assert sina_attempts == ["510300", "510310", "510330", "510500"]

    # Test Sina retry helper recovers on 2nd attempt
    S.reset_source_breakers()
    sina_calls = []

    class _FlakySinaSess:
        def get(self, url, **kwargs):
            sina_calls.append(url)
            if len(sina_calls) == 1:
                raise requests.exceptions.ConnectionError("reset by peer")
            resp = _FakeResp(
                200,
                payload={"result": {"data": [{"cyrmc": "中央汇金投资有限责任公司", "cyfe": "1000", "zfeb": "10.5"}]}},
                text="ok",
            )
            return resp

    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _FlakySinaSess())
    holders = S.fetch_holders("510300", "2025-12-31")
    assert len(sina_calls) == 2
    assert len(holders) == 1 and holders[0]["name"] == "中央汇金投资有限责任公司"
