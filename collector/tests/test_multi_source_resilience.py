# -*- coding: utf-8 -*-
import io
import os
import sys
import struct
import zipfile
import calendar
from datetime import datetime

import requests

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, COLLECTOR_DIR)

import collect
import config as C
import sources as S


class _FakeResp:
    def __init__(self, status_code=200, payload=None, text=None, content=b""):
        self.status_code = status_code
        self._payload = payload
        self.text = text if text is not None else ("{}" if payload is not None else "")
        self.content = content

    def json(self):
        return self._payload


def _build_tdx_zip(ymd: str, sh_items: list[tuple[str, float]], sz_items: list[tuple[str, float]]) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for market, items in (("sh", sh_items), ("sz", sz_items)):
            cod_parts = []
            md1_parts = []
            for seq, (code, close) in enumerate(items):
                rec = bytearray(150)
                rec[0:6] = code.encode("ascii")
                rec[32:34] = struct.pack("<H", seq)
                cod_parts.append(bytes(rec))

                blk = bytearray(512)
                blk[36:44] = struct.pack("<d", close)
                md1_parts.append(bytes(blk))
            zf.writestr(f"{market}{ymd[2:]}.cod", b"".join(cod_parts))
            zf.writestr(f"{market}{ymd[2:]}.md1", b"".join(md1_parts))
    return buf.getvalue()


def test_tencent_kline_three_host_rotation_and_cooldown(monkeypatch):
    S.reset_source_breakers()
    called_urls = []

    class _MockTencentSess:
        def get(self, url, params=None, **kwargs):
            called_urls.append(url)
            if "web.ifzq.gtimg.cn" in url:
                # 模拟主入口被限流返回空 data
                return _FakeResp(200, payload={"code": 0, "data": {}}, text='{"code":0,"data":{}}')
            if "proxy.finance.qq.com" in url:
                return _FakeResp(
                    200,
                    payload={
                        "code": 0,
                        "data": {
                            "sh510300": {
                                "day": [
                                    ["2026-11-27", "4.01", "4.05", "4.08", "3.99", "10000"],
                                    ["2026-11-30", "4.06", "4.12", "4.15", "4.04", "12000"],
                                ]
                            }
                        },
                    },
                    text='{"code":0}',
                )
            raise AssertionError(f"Unexpected host: {url}")

    class _MockNow:
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 1, 10, 0, 0, tzinfo=tz)

        @classmethod
        def strptime(cls, s, fmt):
            return datetime.strptime(s, fmt)

    monkeypatch.setattr(S, "datetime", _MockNow)
    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _MockTencentSess())
    monkeypatch.setattr(S, "_reset_thread_session", lambda kind: None)

    series, src = S.fetch_close_series("510300", "sh", beg="20261101")
    assert src == "tencent"
    assert series == [["2026-11-27", 4.05], ["2026-11-30", 4.12]]
    assert len(called_urls) == 2
    assert "web.ifzq.gtimg.cn" in called_urls[0]
    assert "proxy.finance.qq.com" in called_urls[1]

    # 第二次请求时，第一个入口仍在冷却中，直接命中第二个入口
    series2, src2 = S.fetch_close_series("510300", "sh", beg="20261101")
    assert src2 == "tencent" and series2 == series
    assert len(called_urls) == 3
    assert "proxy.finance.qq.com" in called_urls[2]


def test_em_403_trips_breaker_immediately_without_retry(monkeypatch):
    S.reset_source_breakers()
    em_calls = []
    curl_called = []

    class _Mock403Sess:
        def get(self, url, **kwargs):
            em_calls.append(url)
            return _FakeResp(403, payload={}, text="Forbidden")

    monkeypatch.setattr(S, "PRICE_SOURCE_ORDER", ("em", "sina"))
    monkeypatch.setattr(S, "EM_MIN_INTERVAL", 0.0)
    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _Mock403Sess())
    monkeypatch.setattr(S, "_reset_thread_session", lambda kind: None)
    monkeypatch.setattr(S.subprocess, "run", lambda *a, **kw: curl_called.append(True))
    monkeypatch.setattr(S, "fetch_kline_sina_closes", lambda code, ex, beg="0": [["2026-11-30", 3.88]])

    series, src = S.fetch_close_series("510300", "sh")
    assert src == "sina"
    assert series == [["2026-11-30", 3.88]]
    # 403 不重试、不走 curl，且 1 次即熔断
    assert len(em_calls) == 1
    assert curl_called == []
    assert S._EM_BREAKER.is_open() is True


def test_tdx_daily_package_parse_and_daily_sync_acceleration(monkeypatch):
    S.reset_source_breakers()
    monkeypatch.setattr(S, "_TDX_MIN_PRICED", {"sh": 2, "sz": 2})

    raw_zip = _build_tdx_zip(
        "20261130",
        sh_items=[("510300", 4.15), ("510500", 6.22), ("880001", 0.0)],
        sz_items=[("159915", 2.11), ("159919", 4.08)],
    )

    class _MockTdxSess:
        def get(self, url, **kwargs):
            return _FakeResp(200, content=raw_zip)

    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _MockTdxSess())
    closes = S.fetch_tdx_daily_closes("2026-11-30")
    assert closes == {"510300": 4.15, "510500": 6.22, "159915": 2.11, "159919": 4.08}
    assert "880001" not in closes  # 0 价自编板块过滤

    # 损坏 zip 返回空字典（快速回落，不抛异常）
    assert S._parse_tdx_daily_zip(b"not-a-zip", "20261130") == {}

    # 验证 execute_daily_sync 对已有充足历史的 ETF 走 TDX 批采，不逐只请求 K 线
    class _TdxStore:
        def get_meta(self):
            return {"trade_date": "2026-11-27", "report_date": "2025-12-31", "holder_periods": ["2025-12-31"]}

        def get_etfs(self):
            return [
                {
                    "code": "510300", "name": "300ETF", "exchange": "sh", "industry": "宽基",
                    "total_share": 5.0e10, "report_share": 5.0e10, "close": 4.0,
                    "nt_amount": 1.0e10, "nt_amount_prev": 1.0e10, "nt_ratio": 20.0, "nt_ratio_prev": 20.0,
                    "nt_value": 4.0e10, "is_new": False, "report_date": "2025-12-31", "prev_report_date": "2025-06-30",
                    "nt_holders_json": [{"name": "中央汇金", "group": "中央汇金", "amount": 1.0e10, "ratio": 20.0, "prev_ratio": 20.0, "is_new": False, "delta_ratio": 0.0}],
                    "all_holders_json": [],
                }
            ]

        def get_series_for_codes(self, codes, since_date=None):
            # 6 个历史点 >= MIN_DAILY_POINTS (5)
            pts = {
                "2026-11-20": 3.9, "2026-11-23": 3.92, "2026-11-24": 3.95,
                "2026-11-25": 3.97, "2026-11-26": 3.99, "2026-11-27": 4.0,
            }
            return ({"510300": dict(pts)}, {"510300": {d: 5.0e10 for d in pts}})

        def upsert_daily_series(self, rows):
            pass

        def upsert_industry_trends(self, rows):
            pass

        def get_industry_id_map(self):
            return {"宽基": 0}

        def sync_full_snapshot(self, meta_row, industry_rows, etf_rows):
            pass

        def get_market_etfs(self):
            return []

        def call_rpc(self, name, payload=None):
            return {}

    per_symbol_called = []
    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: ("2026-11-30", {"510300": {"name": "300ETF", "share": 5.1e10}}))
    monkeypatch.setattr(collect.S, "fetch_tdx_daily_closes", lambda td: {"510300": 4.15})
    monkeypatch.setattr(collect, "collect_prices", lambda etfs, beg="0", cap_date=None: (per_symbol_called.append(etfs), {})[1])
    monkeypatch.setattr(collect, "backfill_share_history", lambda etfs, td, sd, existing_by_code=None, prefetched_sse=None: {"510300": [["2026-11-30", 5.1e10]]})

    res = collect.execute_daily_sync(_TdxStore(), payload={}, task={"id": 99})
    assert res is True
    assert per_symbol_called == []
    stats = collect.get_run_result()["stats"]
    assert stats["price_from_tdx"] == 1
    assert stats["price_ok"] == 1


def test_szse_trading_calendar_skips_holiday_and_rejects_incomplete_month(monkeypatch):
    S.reset_source_breakers()
    days_in_nov = calendar.monthrange(2026, 11)[1]
    # 假设 2026-11-30 (周一) 是法定节假日 (jybz="0")，2026-11-27 (周五) 是交易日 (jybz="1")
    nov_data = [
        {"jyrq": f"2026-11-{d:02d}", "jybz": "0" if d in (28, 29, 30) else "1"}
        for d in range(1, days_in_nov + 1)
    ]

    class _MockCalSess:
        def get(self, url, params=None, **kwargs):
            if params["month"] == "2026-11":
                return _FakeResp(200, payload={"data": nov_data})
            # 2026-10 模拟残缺月（只返回 1 天）
            return _FakeResp(200, payload={"data": [{"jyrq": "2026-10-01", "jybz": "0"}]})

    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _MockCalSess())

    assert S.is_trading_day("2026-11-30") is False
    assert S.is_trading_day("2026-11-27") is True
    # 残缺月返回 None（不误判全月休市）
    assert S.fetch_trading_calendar(2026, 10) is None

    # fetch_sse_shares_latest 应直接跳过 11-30 假期，首查 11-27
    probed = []
    class _MockDate:
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 1, 10, 0, 0, tzinfo=tz)

    monkeypatch.setattr(S, "datetime", _MockDate)
    monkeypatch.setattr(
        S,
        "fetch_sse_shares_with_status",
        lambda ds: (probed.append(ds), ({"510300": {"name": "300ETF", "share": 1e9}}, True, ""))[1],
    )
    td, data = S.fetch_sse_shares_latest(max_lookback=5)
    assert td == "2026-11-27"
    assert probed == ["2026-11-27"]


def test_sse_auto_pagination_and_integrity_validation(monkeypatch):
    S.reset_source_breakers()

    # 1. 自动翻页（模拟 total=2，每页 1 条）
    def fake_sse_paginated(url):
        if "pageNo=1" in url:
            return {
                "pageHelp": {"total": 2, "pageSize": 1},
                "result": [{"STAT_DATE": "2026-11-30", "SEC_CODE": "510300", "SEC_NAME": "300ETF", "TOT_VOL": "100"}],
            }, True, ""
        return {
            "pageHelp": {"total": 2, "pageSize": 1},
            "result": [{"STAT_DATE": "2026-11-30", "SEC_CODE": "510500", "SEC_NAME": "500ETF", "TOT_VOL": "200"}],
        }, True, ""

    monkeypatch.setattr(S, "_sse_get_json", fake_sse_paginated)
    out, ok, err = S.fetch_sse_shares_with_status("2026-11-30")
    assert ok is True and err == ""
    assert set(out.keys()) == {"510300", "510500"}

    # 2. 串日数据拦截
    monkeypatch.setattr(
        S,
        "_sse_get_json",
        lambda url: (
            {
                "pageHelp": {"total": 1},
                "result": [{"STAT_DATE": "2026-11-27", "SEC_CODE": "510300", "SEC_NAME": "300ETF", "TOT_VOL": "100"}],
            },
            True,
            "",
        ),
    )
    out2, ok2, err2 = S.fetch_sse_shares_with_status("2026-11-30")
    assert ok2 is False and out2 == {} and "串日" in err2


def test_szse_list_fallback_chain_1945_to_1000lf_and_em_push2delay(monkeypatch):
    S.reset_source_breakers()
    monkeypatch.setattr(S.time, "sleep", lambda _: None)

    # Case A: 1945 第 2 页缺失 -> 不返回残缺快照 -> 降级 fund.szse.cn (1000_lf) 成功
    def fake_szse_get(url, params, tag, kind="szse", headers=None, warmup=None):
        if params.get("CATALOGID") == "1945":
            if params.get("PAGENO") == "1":
                return [{"metadata": {"pagecount": 2, "recordcount": 2}, "data": [{"sys_key": "<u>159915</u>", "kzjcurl": "<u>创业板ETF</u>", "nhzs": "399006 创业板指", "dqgm": "100"}]}]
            return None  # 第 2 页失败
        if params.get("CATALOGID") == "1000_lf":
            return [{
                "metadata": {"subname": "2026-11-30", "pagecount": 1, "recordcount": 2},
                "data": [
                    {"sys_key": "<u>159915</u>", "jjjcurl": "<u>创业板ETF</u>", "dqgm": "<a href='#'>100.5</a>"},
                    {"sys_key": "<u>159919</u>", "jjjcurl": "<u>300ETF</u>", "dqgm": "<a href='#'>200.0</a>"},
                ],
            }]
        return None

    monkeypatch.setattr(S, "_szse_get_json", fake_szse_get)
    res = S.fetch_szse_list()
    assert set(res.keys()) == {"159915", "159919"}
    assert res["159915"]["share"] == 100.5 * 10000

    # Case B: 1945 与 1000_lf 均失败，东财 push2 失败 -> 自动切换 push2delay 成功
    monkeypatch.setattr(S, "_szse_get_json", lambda *a, **kw: None)
    monkeypatch.setattr(S, "EM_MIN_INTERVAL", 0.0)
    em_hosts_tried = []

    class _MockEmClistSess:
        def get(self, url, **kwargs):
            em_hosts_tried.append(url)
            if "push2.eastmoney.com" in url:
                raise requests.exceptions.ConnectTimeout("push2 down")
            return _FakeResp(
                200,
                payload={
                    "rc": 0,
                    "data": {
                        "total": 1,
                        "diff": [{"f12": "159915", "f14": "创业板ETF", "f2": 2000, "f1": 3, "f20": 200000000.0}],
                    },
                },
            )

    monkeypatch.setattr(S, "_get_thread_session", lambda kind, headers, warmup_url=None, verify=True: _MockEmClistSess())
    monkeypatch.setattr(S, "_reset_thread_session", lambda kind: None)

    res2 = S.fetch_szse_list()
    assert "159915" in res2
    assert any("push2.eastmoney.com" in u for u in em_hosts_tried)
    assert any("push2delay.eastmoney.com" in u for u in em_hosts_tried)


def test_manual_vs_scheduled_include_today_at_2330(monkeypatch):
    S.reset_source_breakers()

    class _MockNight:
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 11, 30, 23, 30, 0, tzinfo=tz)  # 周一 23:30

    monkeypatch.setattr(S, "datetime", _MockNight)
    monkeypatch.setattr(S, "fetch_trading_calendar", lambda y, m: None)

    probed_sched = []
    monkeypatch.setattr(
        S,
        "fetch_sse_shares_with_status",
        lambda ds: (probed_sched.append(ds), ({"510300": {"name": "300ETF", "share": 1e9}}, True, ""))[1],
    )
    td_sched, _ = S.fetch_sse_shares_latest(max_lookback=5, include_today=False)
    assert td_sched == "2026-11-27"
    assert probed_sched == ["2026-11-27"]

    probed_manual = []
    monkeypatch.setattr(
        S,
        "fetch_sse_shares_with_status",
        lambda ds: (probed_manual.append(ds), ({"510300": {"name": "300ETF", "share": 1e9}}, True, ""))[1],
    )
    td_manual, _ = S.fetch_sse_shares_latest(max_lookback=5, include_today=True)
    assert td_manual == "2026-11-30"
    assert probed_manual == ["2026-11-30"]

    assert collect._is_manual_trigger(task={"trigger_source": "workflow_dispatch"}) is True
    assert collect._is_manual_trigger(task={"trigger_source": "edge_function"}) is True
    assert collect._is_manual_trigger(task={"trigger_source": "manual"}) is True
    assert collect._is_manual_trigger(task={"trigger_source": "cli"}) is True
    assert collect._is_manual_trigger(task=None) is True
    assert collect._is_manual_trigger(task={"trigger_source": "schedule"}) is False
    assert collect._is_manual_trigger(task={"trigger_source": "auto_watch"}) is False
    assert collect._is_manual_trigger(task={"trigger_source": "schedule"}, payload={"include_today": True}) is True


def test_daily_sync_szse_share_gap_prevents_short_circuit(monkeypatch):
    class _GapStore:
        def __init__(self, sz_has_today=False):
            self.sz_has_today = sz_has_today
            self.snapshots = 0

        def get_meta(self):
            return {"trade_date": "2026-11-30", "report_date": "2025-12-31", "holder_periods": ["2025-12-31"]}

        def get_etfs(self):
            return [
                {
                    "code": "510300", "name": "300ETF", "exchange": "sh", "industry": "宽基",
                    "total_share": 5.0e10, "report_share": 5.0e10, "close": 4.0,
                    "nt_amount": 1.0e10, "nt_amount_prev": 1.0e10, "nt_ratio": 20.0, "nt_ratio_prev": 20.0,
                    "nt_value": 4.0e10, "is_new": False, "report_date": "2025-12-31", "prev_report_date": "2025-06-30",
                    "nt_holders_json": [{"name": "中央汇金", "group": "中央汇金", "amount": 1.0e10, "ratio": 20.0, "prev_ratio": 20.0, "is_new": False, "delta_ratio": 0.0}],
                    "all_holders_json": [],
                },
                {
                    "code": "159915", "name": "创业板ETF", "exchange": "sz", "industry": "宽基",
                    "total_share": 2.0e10, "report_share": 2.0e10, "close": 2.1,
                    "nt_amount": 0.5e10, "nt_amount_prev": 0.5e10, "nt_ratio": 25.0, "nt_ratio_prev": 25.0,
                    "nt_value": 1.05e10, "is_new": False, "report_date": "2025-12-31", "prev_report_date": "2025-06-30",
                    "nt_holders_json": [{"name": "中央汇金", "group": "中央汇金", "amount": 0.5e10, "ratio": 25.0, "prev_ratio": 25.0, "is_new": False, "delta_ratio": 0.0}],
                    "all_holders_json": [],
                },
            ]

        def get_series_for_codes(self, codes, since_date=None):
            prices = {c: {"2026-11-27": 4.0, "2026-11-30": 4.1} for c in codes}
            shares = {}
            for c in codes:
                if c == "159915" and not self.sz_has_today:
                    shares[c] = {"2026-11-27": 2.0e10}
                else:
                    shares[c] = {"2026-11-27": 2.0e10, "2026-11-30": 2.1e10}
            return prices, shares

        def upsert_daily_series(self, rows):
            pass

        def upsert_industry_trends(self, rows):
            pass

        def get_industry_id_map(self):
            return {"宽基": 0}

        def sync_full_snapshot(self, meta_row, industry_rows, etf_rows):
            self.snapshots += 1

        def get_market_etfs(self):
            return []

        def call_rpc(self, name, payload=None):
            return {}

    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: ("2026-11-30", {"510300": {"name": "300ETF", "share": 5.1e10}}))
    monkeypatch.setattr(collect, "collect_prices", lambda etfs, beg="0", cap_date=None: {r["code"]: [["2026-11-30", 4.1]] for r in etfs})

    # 场景 1：00:07 跑完时深市 159915 仍缺 11-30 份额 -> 不短路，且状态记为 warning（让 03:07 槽位继续自动入队）
    monkeypatch.setattr(
        collect,
        "backfill_share_history",
        lambda etfs, td, sd, existing_by_code=None, prefetched_sse=None: {"510300": [["2026-11-30", 5.1e10]], "159915": []},
    )
    st1 = _GapStore(sz_has_today=False)
    assert collect.execute_daily_sync(st1, payload={}, task={"id": 101, "trigger_source": "schedule"}) is True
    assert st1.snapshots == 1
    meta1 = collect.get_run_result()
    assert meta1["status"] == "warning"
    assert meta1["stats"]["szse_missing_trade_date"] == 1

    # 场景 2：03:07 再次执行，深市 159915 份额已发布 -> 不短路，成功补齐并记为 ok
    monkeypatch.setattr(
        collect,
        "backfill_share_history",
        lambda etfs, td, sd, existing_by_code=None, prefetched_sse=None: {"510300": [["2026-11-30", 5.1e10]], "159915": [["2026-11-30", 2.1e10]]},
    )
    st2 = _GapStore(sz_has_today=False)
    assert collect.execute_daily_sync(st2, payload={}, task={"id": 102, "trigger_source": "schedule"}) is True
    assert st2.snapshots == 1
    meta2 = collect.get_run_result()
    assert meta2["status"] == "ok"
    assert "szse_missing_trade_date" not in meta2["stats"]

    # 场景 3：深市当日份额已齐全时 -> 正常短路
    st3 = _GapStore(sz_has_today=True)
    assert collect.execute_daily_sync(st3, payload={}, task={"id": 103, "trigger_source": "schedule"}) is True
    assert st3.snapshots == 0
    assert collect.get_run_result()["stats"]["already_latest"] is True


def test_daily_sync_reports_steps_via_heartbeat(monkeypatch):
    heartbeats = []

    class _StepStore:
        def get_meta(self):
            return {"trade_date": "2026-11-27", "report_date": "2025-12-31", "holder_periods": ["2025-12-31"]}

        def get_etfs(self):
            return [{
                "code": "510300", "name": "300ETF", "exchange": "sh", "industry": "宽基",
                "total_share": 5.0e10, "report_share": 5.0e10, "close": 4.0,
                "nt_amount": 1.0e10, "nt_amount_prev": 1.0e10, "nt_ratio": 20.0, "nt_ratio_prev": 20.0,
                "nt_value": 4.0e10, "is_new": False, "report_date": "2025-12-31", "prev_report_date": "2025-06-30",
                "nt_holders_json": [{"name": "中央汇金", "group": "中央汇金", "amount": 1.0e10, "ratio": 20.0, "prev_ratio": 20.0, "is_new": False, "delta_ratio": 0.0}],
                "all_holders_json": [],
            }]

        def get_series_for_codes(self, codes, since_date=None):
            return ({"510300": {"2026-11-27": 4.0}}, {"510300": {"2026-11-27": 5.0e10}})

        def upsert_daily_series(self, rows):
            pass

        def upsert_industry_trends(self, rows):
            pass

        def get_industry_id_map(self):
            return {"宽基": 0}

        def sync_full_snapshot(self, meta_row, industry_rows, etf_rows):
            pass

        def get_market_etfs(self):
            return []

        def call_rpc(self, name, payload=None):
            return {}

        def heartbeat_task(self, task_id, worker_id=None, stats=None):
            heartbeats.append((task_id, list((stats or {}).get("steps", []))))

    monkeypatch.setattr(collect.S, "fetch_sse_shares_latest", lambda: ("2026-11-30", {"510300": {"name": "300ETF", "share": 5.1e10}}))
    monkeypatch.setattr(collect.S, "fetch_szse_list", lambda: {})
    monkeypatch.setattr(collect.S, "fetch_tdx_daily_closes", lambda td: {"510300": 4.1})
    monkeypatch.setattr(collect, "collect_prices", lambda etfs, beg="0", cap_date=None: {"510300": [["2026-11-30", 4.1]]})
    monkeypatch.setattr(collect, "backfill_share_history", lambda etfs, td, sd, existing_by_code=None, prefetched_sse=None: {"510300": [["2026-11-30", 5.1e10]]})

    assert collect.execute_daily_sync(_StepStore(), payload={}, task={"id": 201, "trigger_source": "schedule"}) is True
    assert len(heartbeats) >= 5
    steps = collect.get_run_result()["stats"]["steps"]
    assert [s["key"] for s in steps] == ["trade_date", "prices", "shares", "snapshot", "etf_market"]
    assert all(s["status"] == "done" for s in steps)
