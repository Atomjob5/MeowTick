# -*- coding: utf-8 -*-
import os
import sys

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, COLLECTOR_DIR)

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

    def request(self, method, url, **kwargs):
        self.calls.append((method, url, kwargs))
        resp = self.responses.pop(0)
        return resp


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


def test_succeeded_today_and_dry_run():
    fake_sess = _FakeSession([
        _FakeResp(200, payload=[{"id": 1, "run_at_cn": "2026-11-27 17:47:45", "status": "ok"}], text="[...]"),
    ])
    store = SupabaseStore(url="https://demo.supabase.co", service_role_key="secret", session=fake_sess)
    assert store.succeeded_today("2026-11-27") is True

    dry = SupabaseStore(dry_run=True)
    assert dry.upsert_rows("etfs", [{"code": "510300"}], on_conflict="code") == 1
    assert dry.succeeded_today("2026-11-27") is False
