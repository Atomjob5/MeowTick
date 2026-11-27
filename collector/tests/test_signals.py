# -*- coding: utf-8 -*-
import os
import sys

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, COLLECTOR_DIR)

import signals as SIG
import collect


def _make_etf(code, name, industry, close=2.0, nt_amount=1e8, is_new=False):
    return {
        "code": code,
        "name": name,
        "exchange": "sh",
        "industry": industry,
        "close": close,
        "total_share": 1e9,
        "nt_amount": nt_amount,
        "nt_amount_prev": nt_amount,
        "nt_ratio": 10.0,
        "nt_ratio_prev": 10.0,
        "nt_value": nt_amount * close,
        "is_new": is_new,
        "nt_holders": [{"group": "中央汇金", "amount": nt_amount}],
    }


def test_four_anomaly_rules_and_min_prev_share_filter():
    # 1) 510300: +4% share_spike_1d AND flow_1d_high (>=1亿)
    # 2) 512010: small ETF prev_share < 1e8, +5% does NOT trigger share_spike_1d
    # 3) 512660: 5日涨幅 +9% -> trend_5d_surge
    # 4) 562600: is_new=True -> new_nt_entry
    etfs = [
        _make_etf("510300", "300ETF", "宽基", close=4.0, is_new=False),
        _make_etf("512010", "小规模ETF", "医药生物", close=0.5, is_new=False),
        _make_etf("512660", "军工ETF", "军工国防", close=1.0, is_new=False),
        _make_etf("562600", "医疗器械", "医药生物", close=0.7, is_new=True),
    ]
    share_hist = {
        "510300": [
            ["2026-11-20", 1.00e9],
            ["2026-11-23", 1.00e9],
            ["2026-11-24", 1.00e9],
            ["2026-11-25", 1.00e9],
            ["2026-11-26", 1.04e9],  # +4%, +0.4亿份 * 4.0 = +1.6亿元
        ],
        "512010": [
            ["2026-11-25", 5.0e7],   # < 1亿份过滤阈值
            ["2026-11-26", 5.25e7],  # +5%, 净流 125万 < 1亿
        ],
        "512660": [
            ["2026-11-19", 1.00e9],
            ["2026-11-20", 1.02e9],
            ["2026-11-23", 1.04e9],
            ["2026-11-24", 1.06e9],
            ["2026-11-25", 1.08e9],
            ["2026-11-26", 1.09e9],  # 5日 +9.0% (>=8%), 1日 +0.93%
        ],
        "562600": [
            ["2026-11-26", 2.0e8],
        ],
    }
    price_series = {
        "510300": [["2026-11-26", 4.0], ["2026-11-27", 9.9]],  # 未来日期应被忽略
        "512010": [["2026-11-26", 0.5]],
        "512660": [["2026-11-26", 1.0]],
        "562600": [["2026-11-26", 0.7]],
    }

    prev_td, anom_cnt, net_flow = SIG.compute_etf_signals(etfs, share_hist, price_series, "2026-11-26")
    assert prev_td == "2026-11-25"
    assert anom_cnt == 3
    assert set(etfs[0]["anomaly_tags"]) == {"share_spike_1d", "flow_1d_high"}
    assert etfs[1]["is_anomaly"] is False
    assert etfs[2]["anomaly_tags"] == ["trend_5d_surge"]
    assert etfs[3]["anomaly_tags"] == ["new_nt_entry"]
    assert len(etfs[2]["sparkline_10d"]) == 6
    assert abs(net_flow - (0.4e8 * 4.0 + 2.5e6 * 0.5 + 1.0e7 * 1.0)) < 1e-2


def test_min_daily_points_5_in_industry_timeseries_and_industry_signals():
    etfs = [
        _make_etf("510300", "300ETF", "宽基", close=4.0),
        _make_etf("159919", "深市300", "宽基", close=4.0),
    ]
    share_hist = {
        "510300": [
            ["2026-11-20", 5.0e10],
            ["2026-11-23", 5.1e10],
            ["2026-11-24", 5.2e10],
            ["2026-11-25", 5.3e10],
            ["2026-11-26", 5.4e10],
        ],
        "159919": [
            ["2026-11-26", 2.0e10],  # 仅1点 < MIN_DAILY=5，不得计入行业总份额时间序列
        ],
    }
    price_series = {
        "510300": [["2026-11-26", 4.0]],
        "159919": [["2026-11-26", 4.0]],
    }
    ts = collect.build_industry_timeseries(etfs, share_hist)
    assert ts["industries"]["宽基"]["daily_members"] == 1
    assert ts["industries"]["宽基"]["num_etfs"] == 2
    assert ts["industries"]["宽基"]["total_share"][-1] == 5.4e10

    SIG.compute_etf_signals(etfs, share_hist, price_series, "2026-11-26")
    industries = collect.aggregate_industries(etfs)
    cnt, id_map = SIG.compute_industry_signals(industries, etfs, ts, "2026-11-26", existing_id_map={"宽基": 0})
    assert cnt == 1
    assert id_map["宽基"] == 0
    assert industries[0]["is_anomaly"] is True
    assert "单日净流" in industries[0]["anomaly_reason"]
