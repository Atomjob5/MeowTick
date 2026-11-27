# -*- coding: utf-8 -*-
import os
import sys

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, COLLECTOR_DIR)

import seed_from_reference as SEED


def test_seed_from_reference_matches_upstream_totals():
    bundle = SEED.build_dataset_from_reference()
    snap = bundle["snapshot_json"]
    meta = snap["meta"]

    assert meta["trade_date"] == "2026-11-26"
    assert meta["num_nt_etfs"] == 52
    assert meta["num_industries"] == 19
    assert abs(meta["total_nt_value"] - 1284042126332.86) / 1284042126332.86 < 1e-4

    assert len(snap["industries"]) == 19
    assert len(snap["etf_briefs"]) == 52
    assert len(snap["recent_runs_16"]) == 16
    assert all("all_holders_json" not in b for b in snap["etf_briefs"])
    assert any(e["is_anomaly"] for e in snap["etf_briefs"])
    assert all(len(e["sparkline_10d"]) >= 1 for e in snap["etf_briefs"])
    assert len(bundle["daily_series_rows"]) > 50000
    assert len(bundle["holder_rows"]) > 100
    assert len(bundle["trend_rows"]) == 34229
    assert all(r["total_share"] is not None for r in bundle["trend_rows"])

    # Dry-run push smoke check
    SEED.push_to_supabase(bundle, batch_size=2000, workers=6, dry_run=True)
