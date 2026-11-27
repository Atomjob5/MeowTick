# -*- coding: utf-8 -*-
import os
import sys
import json

COLLECTOR_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT_DIR = os.path.dirname(COLLECTOR_DIR)
sys.path.insert(0, COLLECTOR_DIR)

import config as C
import industry as IND


def test_nt_keywords_and_groups_match_upstream():
    assert "证金" in C.NT_KEYWORDS
    assert "中央汇金" in C.NT_KEYWORDS
    assert C.normalize_nt_group("中央汇金投资有限责任公司") == "中央汇金"
    assert C.normalize_nt_group("中央汇金资产管理有限责任公司") == "汇金资管"
    assert C.normalize_nt_group("中国证券金融股份有限公司") == "证金公司"
    assert C.normalize_nt_group("中证金融科技主题指数") == "证金公司"  # 严格沿用上游口径
    assert C.normalize_nt_group("全国社保基金一一二组合") == "社保基金"
    assert C.normalize_nt_group("基本养老保险基金八零二组合") == "养老基金"
    assert C.normalize_nt_group("普通私募基金") == ""


def test_all_52_reference_etfs_classify_identically():
    ref_etfs_path = os.path.join(ROOT_DIR, "etf-radar", "docs", "data", "etfs.json")
    with open(ref_etfs_path, encoding="utf-8") as f:
        ref_etfs = json.load(f)

    assert len(ref_etfs) == 52
    for rec in ref_etfs:
        got = IND.classify(rec["name"], rec.get("index_name", ""))
        assert got == rec["industry"], f"{rec['code']} {rec['name']}: expected {rec['industry']}, got {got}"
