# -*- coding: utf-8 -*-
import os
import sys
import threading

import requests

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, COLLECTOR_DIR)

import collect
from supabase_sync import SupabaseStore


class _FakeResp:
    def __init__(self, status_code, payload=None, text=""):
        self.status_code = status_code
        self._payload = payload
        self.text = text

    def json(self):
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


def test_upsert_batches_and_retries_on_503():
    # 1200 rows -> 3 chunks (500, 500, 200); first call returns 503 then 201
    fake_sess = _FakeSession([
        _FakeResp(503, text="Service Unavailable"),
        _FakeResp(201, text=""),
        _FakeResp(201, text=""),
        _FakeResp(201, text=""),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)
    rows = [{"code": f"{i:06d}", "trade_date": "2026-11-26"} for i in range(1200)]
    count = store.upsert_rows("etf_daily_series", rows, on_conflict="code,trade_date", batch_size=500)
    assert count == 1200
    assert len(fake_sess.calls) == 4
    _, url, kw = fake_sess.calls[1]
    assert url == "https://demo.supabase.co/rest/v1/etf_daily_series"
    assert kw["params"] == {"on_conflict": "code,trade_date"}
    assert kw["headers"]["Prefer"] == "resolution=merge-duplicates,return=minimal"
    assert len(kw["json"]) == 500


def test_retry_recovers_from_ssl_error():
    fake_sess = _FakeSession([
        requests.exceptions.SSLError("EOF occurred in violation of protocol"),
        _FakeResp(201, text=""),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)
    count = store.upsert_rows("etf_daily_series", [{"code": "510300", "trade_date": "2026-11-26"}], on_conflict="code,trade_date")
    assert count == 1
    assert len(fake_sess.calls) == 2


def test_concurrent_upsert_and_batch_collector_runs():
    fake_sess = _FakeSession([
        _FakeResp(201, text=""),
        _FakeResp(201, text=""),
        _FakeResp(201, text=""),
        _FakeResp(200, payload=[], text="[]"),
        _FakeResp(201, text=""),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)
    rows = [{"code": f"{i:06d}", "trade_date": "2026-11-26"} for i in range(1200)]
    progress = []
    count = store.upsert_rows(
        "etf_daily_series",
        rows,
        on_conflict="code,trade_date",
        batch_size=500,
        workers=4,
        progress_cb=lambda done, total: progress.append((done, total)),
    )
    assert count == 1200
    assert progress[-1] == (1200, 1200)
    assert store.has_collector_runs() is False
    inserted = store.insert_collector_runs([{"run_at_cn": "2026-11-27 21:00:14", "mode": "daily", "status": "ok"}])
    assert inserted == 1


def test_series_upsert_rows_uniform_keys_and_preserves_existing_share():
    etfs = [{"code": "510300"}]
    # 价格有 10-15（仅价格窗口）与 11-26，份额有 11-26（已合并历史保留了 10-15 原份额）
    new_prices = {"510300": [["2026-10-15", 3.90], ["2026-11-26", 3.959]]}
    new_shares = {"510300": [["2026-11-26", 5.61e10]]}
    merged_prices = {"510300": [["2026-10-15", 3.90], ["2026-11-26", 3.959]]}
    merged_shares = {"510300": [["2026-10-15", 5.20e10], ["2026-11-26", 5.61e10]]}

    rows = collect._series_upsert_rows(
        etfs, new_prices, new_shares, "2026-11-26",
        merged_prices=merged_prices, merged_shares=merged_shares,
    )
    assert len(rows) == 2
    assert set(rows[0].keys()) == {"code", "trade_date", "close_price", "total_share"}
    assert set(rows[1].keys()) == {"code", "trade_date", "close_price", "total_share"}
    assert rows[0]["total_share"] == 5.20e10  # 不被覆盖成 None
    assert rows[1]["close_price"] == 3.959
    assert rows[1]["total_share"] == 5.61e10


def test_succeeded_today_and_dry_run():
    fake_sess = _FakeSession([
        _FakeResp(200, payload=[{"id": 1, "run_at_cn": "2026-11-27 17:47:45", "status": "ok"}], text="[...]"),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)
    assert store.succeeded_today("2026-11-27") is True

    dry = SupabaseStore(dry_run=True)
    assert dry.upsert_rows("etfs", [{"code": "510300"}], on_conflict="code") == 1
    assert dry.succeeded_today("2026-11-27") is False
    assert dry.has_collector_runs() is False


def test_watch_pool_rpc_and_backfill_dry_run(monkeypatch):
    fake_sess = _FakeSession([
        _FakeResp(200, payload=[{"code": "588000", "industry": "科创宽基", "sync_status": "pending_backfill"}], text="[...]"),
        _FakeResp(200, payload={"num_etfs": 1, "num_industries": 1, "total_market_value": 100.0}, text="{...}"),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)
    watch = store.get_watch_etfs()
    assert len(watch) == 1 and watch[0]["code"] == "588000"
    res = store.call_rpc("recompute_watch_aggregates")
    assert res["num_etfs"] == 1
    _, rpc_url, _ = fake_sess.calls[1]
    assert rpc_url == "https://demo.supabase.co/rest/v1/rpc/recompute_watch_aggregates"

    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: ("2026-11-27", {"588000": {"name": "科创50ETF", "share": 1e9}}))
    monkeypatch.setattr(collect, "collect_prices", lambda etfs, beg="0", cap_date=None: {"588000": [["2026-11-27", 1.084]]})
    monkeypatch.setattr(collect, "backfill_share_history", lambda etfs, td, sd, existing_by_code=None: {"588000": [["2026-11-27", 1e9]]})
    assert collect.run_backfill_codes(["588000", "bad", "588000"], start_date="2026-11-20", dry_run=True) is True


def test_clamp_start_date_and_per_etf_backfill_range(monkeypatch):
    assert collect._clamp_start_date("2010-05-01") == "2016-01-01"
    assert collect._clamp_start_date("2016-01-01") == "2016-01-01"
    assert collect._clamp_start_date("2025-06-01") == "2025-06-01"
    assert collect._clamp_start_date("invalid") == "2016-01-01"
    assert collect._clamp_start_date(None) == "2016-01-01"

    captured_begs = []
    captured_starts = []

    class _FakeWatchStore:
        def get_watch_etfs(self):
            return [
                {"code": "159516", "exchange": "sz", "sync_status": "pending_backfill", "backfill_start_date": "2025-10-28"},
                {"code": "588000", "exchange": "sh", "sync_status": "pending_backfill", "backfill_start_date": "2012-01-01"},
            ]

        def get_series_for_codes(self, codes, since_date=None):
            return ({c: {} for c in codes}, {c: {} for c in codes})

        def upsert_daily_series(self, rows):
            return len(rows)

        def call_rpc(self, name, payload=None):
            return {"num_etfs": 2}

    monkeypatch.setattr(collect, "collect_prices", lambda etfs, beg="0", cap_date=None: (captured_begs.append(beg), {r["code"]: [["2026-11-27", 1.0]] for r in etfs})[1])
    monkeypatch.setattr(collect, "backfill_share_history", lambda etfs, td, sd, existing_by_code=None: (captured_starts.append(sd), {r["code"]: [["2026-11-27", 1e8]] for r in etfs})[1])

    cnt = collect.sync_watch_pool(_FakeWatchStore(), "2026-11-27", only_pending=True)
    assert cnt == 2
    assert captured_starts == ["2016-01-01", "2025-10-28"]
    assert captured_begs == ["20160101", "20251028"]

    captured_starts.clear()
    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: ("2026-11-27", {}))
    assert collect.run_backfill_codes(["159516"], start_date="2014-03-01", dry_run=True) is True
    assert captured_starts == ["2016-01-01"]
