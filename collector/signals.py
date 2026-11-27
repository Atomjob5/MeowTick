# -*- coding: utf-8 -*-
"""
MeowTick 信号与异动引擎

计算每只 ETF 与每个行业的日/5日/20日份额变化、估算资金净流、10日 Sparkline，
并严格按 4 条规则自动判定异动信号。
"""
import config as C


def _pct(delta, base):
    if base is None or base <= 0 or delta is None:
        return None
    return round(delta / base * 100.0, 2)


def _format_yi_share(delta_share: float) -> str:
    sign = "+" if delta_share >= 0 else "-"
    return f"{sign}{abs(delta_share) / 1e8:.2f}亿份"


def _format_yi_yuan(flow_yuan: float) -> str:
    sign = "+" if flow_yuan >= 0 else "-"
    return f"{sign}{abs(flow_yuan) / 1e8:.2f}亿元"


def compute_etf_signals(etfs, share_hist, price_series, trade_date):
    """
    为每只 ETF 原地补充：
      delta_share_1d, delta_share_1d_pct, est_net_flow_1d,
      delta_share_5d_pct, delta_share_20d_pct,
      sparkline_10d, is_anomaly, anomaly_tags
    并返回 (prev_trade_date, anomaly_etf_count, total_net_flow_1d_yuan)。
    """
    prev_dates = []
    anomaly_count = 0
    total_net_flow = 0.0

    for rec in etfs:
        code = rec["code"]
        raw_shares = sorted(
            ((d, v) for d, v in share_hist.get(code, []) if d <= trade_date and v is not None),
            key=lambda x: x[0],
        )
        raw_prices = {
            d: v for d, v in price_series.get(code, []) if d <= trade_date and v is not None
        }

        latest_close = rec.get("close")
        if latest_close is None and raw_prices:
            latest_d = max(raw_prices.keys())
            latest_close = raw_prices[latest_d]
            rec["close"] = latest_close
            rec["nt_value"] = (rec["nt_amount"] * latest_close) if rec.get("nt_amount") is not None else None

        delta_1d = None
        delta_1d_pct = None
        est_flow_1d = None
        delta_5d_pct = None
        delta_20d_pct = None
        prev_share = None

        if len(raw_shares) >= 2:
            curr_d, curr_sh = raw_shares[-1]
            prev_d, prev_sh = raw_shares[-2]
            prev_share = prev_sh
            prev_dates.append(prev_d)
            delta_1d = round(curr_sh - prev_sh, 2)
            delta_1d_pct = _pct(delta_1d, prev_sh)
            px = raw_prices.get(curr_d) or latest_close
            if px is not None:
                est_flow_1d = round(delta_1d * px, 2)
                total_net_flow += est_flow_1d

        if len(raw_shares) >= 6:
            base_5d = raw_shares[-6][1]
            delta_5d_pct = _pct(raw_shares[-1][1] - base_5d, base_5d)

        if len(raw_shares) >= 21:
            base_20d = raw_shares[-21][1]
            delta_20d_pct = _pct(raw_shares[-1][1] - base_20d, base_20d)

        sparkline = [round(v, 2) for _, v in raw_shares[-10:]]

        # 4 条异动判定规则
        tags = []
        if (
            delta_1d_pct is not None
            and abs(delta_1d_pct) >= C.ANOMALY_SHARE_1D_PCT
            and prev_share is not None
            and prev_share >= C.ANOMALY_MIN_PREV_SHARE
        ):
            tags.append("share_spike_1d")
        if est_flow_1d is not None and abs(est_flow_1d) >= C.ANOMALY_FLOW_1D_YUAN:
            tags.append("flow_1d_high")
        if delta_5d_pct is not None and abs(delta_5d_pct) >= C.ANOMALY_SHARE_5D_PCT:
            tags.append("trend_5d_surge")
        if rec.get("is_new"):
            tags.append("new_nt_entry")

        is_anom = len(tags) > 0
        if is_anom:
            anomaly_count += 1

        rec["delta_share_1d"] = delta_1d
        rec["delta_share_1d_pct"] = delta_1d_pct
        rec["est_net_flow_1d"] = est_flow_1d
        rec["delta_share_5d_pct"] = delta_5d_pct
        rec["delta_share_20d_pct"] = delta_20d_pct
        rec["sparkline_10d"] = sparkline
        rec["is_anomaly"] = is_anom
        rec["anomaly_tags"] = tags

    prev_trade_date = max(prev_dates) if prev_dates else None
    return prev_trade_date, anomaly_count, round(total_net_flow, 2)


def compute_industry_signals(industries, etfs, industry_ts, trade_date, existing_id_map=None):
    """
    为每个行业补充：
      id (稳定序号), display_order, daily_members,
      delta_share_1d, delta_share_1d_pct, est_net_flow_1d,
      delta_share_5d_pct, sparkline_10d, is_anomaly, anomaly_reason
    并返回 (anomaly_industry_count, updated_id_map)。
    """
    name2id = dict(existing_id_map or {})
    next_id = (max(name2id.values()) + 1) if name2id else 0

    etfs_by_ind = {}
    for r in etfs:
        etfs_by_ind.setdefault(r["industry"], []).append(r)

    ts_dates = industry_ts.get("dates", [])
    ts_inds = industry_ts.get("industries", {})

    # 保持稳定的 id 分配（按行业排序先分配已有，再分配新增）
    anomaly_ind_count = 0
    for item in industries:
        ind = item["industry"]
        if ind not in name2id:
            name2id[ind] = next_id
            next_id += 1
        item["id"] = name2id[ind]
        item["display_order"] = item.get("order", 999)

        members = etfs_by_ind.get(ind, [])
        ts_entry = ts_inds.get(ind, {})
        item["daily_members"] = ts_entry.get("daily_members", 0)

        # 行业 1D 净流与份额变动：聚合具备当日信号的成员 ETF，保证与全市场净流口经加和自洽；
        # 同时使用 industry_ts 做 10 日 Sparkline 与 5D 变动兜底。
        member_d1 = [m["delta_share_1d"] for m in members if m.get("delta_share_1d") is not None]
        member_flow = [m["est_net_flow_1d"] for m in members if m.get("est_net_flow_1d") is not None]
        delta_1d = round(sum(member_d1), 2) if member_d1 else None
        est_flow_1d = round(sum(member_flow), 2) if member_flow else None

        # 行业级总份额历史（有效点 <= trade_date）
        series_vals = []
        raw_ts = ts_entry.get("total_share", [])
        for d, val in zip(ts_dates, raw_ts):
            if d <= trade_date and val is not None:
                series_vals.append(val)

        delta_1d_pct = None
        if delta_1d is not None:
            if len(series_vals) >= 2 and series_vals[-2] > 0:
                delta_1d_pct = _pct(series_vals[-1] - series_vals[-2], series_vals[-2])
            elif item.get("total_share"):
                prev_approx = item["total_share"] - delta_1d
                delta_1d_pct = _pct(delta_1d, prev_approx)

        delta_5d_pct = None
        if len(series_vals) >= 6 and series_vals[-6] > 0:
            delta_5d_pct = _pct(series_vals[-1] - series_vals[-6], series_vals[-6])

        sparkline = [round(v, 2) for v in series_vals[-10:]]
        if not sparkline and item.get("total_share"):
            sparkline = [round(item["total_share"], 2)]

        # 行业异动原因：任一成员 ETF 触发异动，或行业本身净流/振幅达到阈值
        anom_members = [m for m in members if m.get("is_anomaly")]
        reasons = []
        if est_flow_1d is not None and abs(est_flow_1d) >= C.ANOMALY_FLOW_1D_YUAN:
            reasons.append(f"单日净流{_format_yi_yuan(est_flow_1d)}")
        if delta_1d_pct is not None and abs(delta_1d_pct) >= C.ANOMALY_SHARE_1D_PCT and delta_1d is not None:
            reasons.append(f"单日份额{_format_yi_share(delta_1d)} ({delta_1d_pct:+.1f}%)")
        if delta_5d_pct is not None and abs(delta_5d_pct) >= C.ANOMALY_SHARE_5D_PCT:
            reasons.append(f"5日累计{delta_5d_pct:+.1f}%")
        if item.get("new_entries", 0) > 0:
            reasons.append(f"报告期新进{item['new_entries']}只")
        if not reasons and anom_members:
            top_m = max(
                anom_members,
                key=lambda x: abs(x.get("est_net_flow_1d") or 0.0),
            )
            if top_m.get("est_net_flow_1d") is not None:
                reasons.append(f"{top_m['name']} 净流{_format_yi_yuan(top_m['est_net_flow_1d'])}")
            elif "new_nt_entry" in top_m.get("anomaly_tags", []):
                reasons.append(f"{top_m['name']} 国家队新进")
            else:
                reasons.append(f"{top_m['name']} 份额异动")

        is_anom = bool(reasons or anom_members)
        if is_anom:
            anomaly_ind_count += 1

        item["delta_share_1d"] = delta_1d
        item["delta_share_1d_pct"] = delta_1d_pct
        item["est_net_flow_1d"] = est_flow_1d
        item["delta_share_5d_pct"] = delta_5d_pct
        item["sparkline_10d"] = sparkline
        item["is_anomaly"] = is_anom
        item["anomaly_reason"] = " · ".join(reasons[:2]) if reasons else None

    return anomaly_ind_count, name2id
