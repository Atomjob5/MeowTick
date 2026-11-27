#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
MeowTick 交互式密钥配置与 Supabase 同步向导

功能：
  - 将 SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY / SUPABASE_ANON_KEY（可选）
    保存到工作区根目录 .env（已在 .gitignore 中忽略，权限 0600）。
  - 提供菜单：
      1) 极速初始化核心快照（--snapshot-only，约 1-2 秒）
      2) 全量初始化（推荐：核心快照 + 10 年历史日频，6 线程并发）
      3) 自定义起始日初始化（输入 --since YYYY-MM-DD）
      4) 执行每日增量采集（collector/daily.py）
      5) 测试 Supabase 连通性与 RPC 返回
      6) 重新配置 .env 密钥
      0) 退出
"""
import os
import sys
import time
import getpass
import tempfile
import subprocess
from datetime import datetime

import requests

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENV_PATH = os.path.join(ROOT_DIR, ".env")
SEED_SCRIPT = os.path.join(ROOT_DIR, "collector", "seed_from_reference.py")
DAILY_SCRIPT = os.path.join(ROOT_DIR, "collector", "daily.py")


def mask_secret(val: str) -> str:
    val = (val or "").strip()
    if not val:
        return "(未设置)"
    if len(val) <= 12:
        return val[:2] + "*" * (len(val) - 4) + val[-2:]
    return f"{val[:6]}...{val[-4:]}"


def load_env_file(path: str = ENV_PATH) -> dict:
    data = {}
    if not os.path.isfile(path):
        return data
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            if k:
                data[k] = v
    return data


def save_env_file(values: dict, path: str = ENV_PATH):
    lines = [
        "# MeowTick 本地环境变量（已被 .gitignore 忽略，请勿提交到仓库）",
        f'SUPABASE_URL="{values.get("SUPABASE_URL", "").strip().rstrip("/")}"',
        f'SUPABASE_SERVICE_ROLE_KEY="{values.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()}"',
        f'SUPABASE_ANON_KEY="{values.get("SUPABASE_ANON_KEY", "").strip()}"',
        "",
    ]
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass


def get_merged_config(env_path: str = ENV_PATH) -> dict:
    file_vals = load_env_file(env_path)
    return {
        "SUPABASE_URL": (os.environ.get("SUPABASE_URL") or file_vals.get("SUPABASE_URL", "")).strip().rstrip("/"),
        "SUPABASE_SERVICE_ROLE_KEY": (
            os.environ.get("SUPABASE_SERVICE_ROLE_KEY") or file_vals.get("SUPABASE_SERVICE_ROLE_KEY", "")
        ).strip(),
        "SUPABASE_ANON_KEY": (
            os.environ.get("SUPABASE_ANON_KEY") or file_vals.get("SUPABASE_ANON_KEY", "")
        ).strip(),
    }


def prompt_configure(current: dict, env_path: str = ENV_PATH) -> dict:
    print("\n=== 配置 Supabase 连接参数（直接回车保留当前值）===")
    cur_url = current.get("SUPABASE_URL", "")
    while True:
        hint = f" [{cur_url}]" if cur_url else " (例: https://xxxx.supabase.co)"
        raw_url = input(f"SUPABASE_URL{hint}: ").strip()
        new_url = (raw_url or cur_url).strip().rstrip("/")
        if new_url.startswith("http://") or new_url.startswith("https://"):
            break
        print("  输入无效：URL 必须以 https:// 或 http:// 开头，请重试。")

    cur_srk = current.get("SUPABASE_SERVICE_ROLE_KEY", "")
    while True:
        raw_srk = getpass.getpass(f"SUPABASE_SERVICE_ROLE_KEY [{mask_secret(cur_srk)}] (输入不回显): ").strip()
        new_srk = raw_srk or cur_srk
        if new_srk:
            break
        print("  service_role key 不能为空，请重试。")

    cur_anon = current.get("SUPABASE_ANON_KEY", "")
    raw_anon = getpass.getpass(f"SUPABASE_ANON_KEY (可选，供连通性测试) [{mask_secret(cur_anon)}]: ").strip()
    new_anon = raw_anon or cur_anon

    updated = {
        "SUPABASE_URL": new_url,
        "SUPABASE_SERVICE_ROLE_KEY": new_srk,
        "SUPABASE_ANON_KEY": new_anon,
    }
    save_env_file(updated, env_path)
    print(f"已保存配置到 {env_path}（权限 0600）。\n")
    return updated


def run_child_script(cmd: list, cfg: dict) -> int:
    env = os.environ.copy()
    env["SUPABASE_URL"] = cfg["SUPABASE_URL"]
    env["SUPABASE_SERVICE_ROLE_KEY"] = cfg["SUPABASE_SERVICE_ROLE_KEY"]
    if cfg.get("SUPABASE_ANON_KEY"):
        env["SUPABASE_ANON_KEY"] = cfg["SUPABASE_ANON_KEY"]
    env["PYTHONUNBUFFERED"] = "1"
    print(f"\n执行：{' '.join(cmd)}\n" + "-" * 56)
    proc = subprocess.run(cmd, cwd=ROOT_DIR, env=env)
    print("-" * 56)
    return proc.returncode


def test_connectivity(cfg: dict):
    url = cfg["SUPABASE_URL"].rstrip("/")
    srk = cfg["SUPABASE_SERVICE_ROLE_KEY"]
    anon = cfg.get("SUPABASE_ANON_KEY") or srk
    key_label = "ANON_KEY" if cfg.get("SUPABASE_ANON_KEY") else "SERVICE_ROLE_KEY"

    print(f"\n正在测试 Supabase 连通性（{url}，使用 {key_label}）...")
    headers = {
        "apikey": anon,
        "Authorization": f"Bearer {anon}",
        "Content-Type": "application/json",
    }
    try:
        t0 = time.time()
        r_meta = requests.get(
            f"{url}/rest/v1/radar_meta",
            params={"select": "trade_date,num_nt_etfs,num_industries,generated_at", "id": "eq.1"},
            headers=headers,
            timeout=15,
        )
        ms_meta = int((time.time() - t0) * 1000)
        print(f"  1) GET /rest/v1/radar_meta -> HTTP {r_meta.status_code} ({ms_meta}ms) | {r_meta.text[:160]}")

        t1 = time.time()
        r_snap = requests.post(f"{url}/rest/v1/rpc/get_radar_snapshot", headers=headers, json={}, timeout=20)
        ms_snap = int((time.time() - t1) * 1000)
        if r_snap.ok:
            data = r_snap.json() or {}
            inds = len(data.get("industries") or [])
            etfs = len(data.get("etf_briefs") or [])
            runs = len(data.get("recent_runs_16") or [])
            print(f"  2) POST /rest/v1/rpc/get_radar_snapshot -> HTTP {r_snap.status_code} ({ms_snap}ms) "
                  f"| industries={inds}, etfs={etfs}, runs={runs}, size={len(r_snap.content)}B")
        else:
            print(f"  2) POST /rest/v1/rpc/get_radar_snapshot -> HTTP {r_snap.status_code} ({ms_snap}ms) | {r_snap.text[:200]}")

        t2 = time.time()
        r_wgt = requests.post(f"{url}/rest/v1/rpc/get_widget_signals", headers=headers, json={}, timeout=20)
        ms_wgt = int((time.time() - t2) * 1000)
        if r_wgt.ok:
            w = r_wgt.json() or {}
            print(f"  3) POST /rest/v1/rpc/get_widget_signals -> HTTP {r_wgt.status_code} ({ms_wgt}ms) "
                  f"| top_anomalies={len(w.get('top_anomalies') or [])}, size={len(r_wgt.content)}B")
        else:
            print(f"  3) POST /rest/v1/rpc/get_widget_signals -> HTTP {r_wgt.status_code} ({ms_wgt}ms) | {r_wgt.text[:200]}")
    except requests.RequestException as exc:
        print(f"  连接异常：{exc}")


def run_self_test():
    with tempfile.TemporaryDirectory() as tmp:
        tmp_env = os.path.join(tmp, ".env")
        sample = {
            "SUPABASE_URL": "https://demo.supabase.co/",
            "SUPABASE_SERVICE_ROLE_KEY": "srk_test_1234567890",
            "SUPABASE_ANON_KEY": "anon_test_1234567890",
        }
        save_env_file(sample, tmp_env)
        loaded = load_env_file(tmp_env)
        assert loaded["SUPABASE_URL"] == "https://demo.supabase.co"
        assert loaded["SUPABASE_SERVICE_ROLE_KEY"] == "srk_test_1234567890"
        assert loaded["SUPABASE_ANON_KEY"] == "anon_test_1234567890"
        assert mask_secret(loaded["SUPABASE_SERVICE_ROLE_KEY"]) == "srk_te...7890"

    rc = subprocess.run(
        [sys.executable, SEED_SCRIPT, "--push-supabase", "--dry-run"],
        cwd=ROOT_DIR,
        capture_output=True,
        text=True,
    )
    assert rc.returncode == 0, rc.stderr
    print("sync_supabase.py --self-test PASSED")


def interactive_loop():
    cfg = get_merged_config(ENV_PATH)
    if not cfg["SUPABASE_URL"] or not cfg["SUPABASE_SERVICE_ROLE_KEY"]:
        print("检测到尚未配置完整的 Supabase 密钥，先进入初始配置：")
        cfg = prompt_configure(cfg, ENV_PATH)

    while True:
        print("\n================ MeowTick Supabase 同步工具 ================")
        print(f"当前 URL : {cfg['SUPABASE_URL']}")
        print(f"SRK Key  : {mask_secret(cfg['SUPABASE_SERVICE_ROLE_KEY'])}")
        print(f"Anon Key : {mask_secret(cfg.get('SUPABASE_ANON_KEY', ''))}")
        print("------------------------------------------------------------")
        print("  1. 极速初始化核心快照（本地 etf-radar -> Supabase，约 1-2 秒）")
        print("  2. 全量初始化（推荐：核心快照 + 10 年历史日频，6 线程并发）")
        print("  3. 自定义起始日初始化（本地 etf-radar，指定 --since 日期）")
        print("  4. 执行每日增量采集（联网抓取最新交易日 -> Supabase）")
        print("  5. 测试 Supabase 连通性与 RPC 返回")
        print("  6. 重新配置 .env 密钥")
        print("  0. 退出")
        choice = input("请选择 [0-6]: ").strip()

        if choice == "1":
            run_child_script([sys.executable, SEED_SCRIPT, "--push-supabase", "--snapshot-only"], cfg)
        elif choice == "2":
            run_child_script([sys.executable, SEED_SCRIPT, "--push-supabase"], cfg)
        elif choice == "3":
            since = input("请输入起始日期 YYYY-MM-DD [默认 2024-01-01]: ").strip() or "2024-01-01"
            try:
                datetime.strptime(since, "%Y-%m-%d")
            except ValueError:
                print("日期格式无效，应为 YYYY-MM-DD")
                continue
            run_child_script([sys.executable, SEED_SCRIPT, "--push-supabase", "--since", since], cfg)
        elif choice == "4":
            run_child_script([sys.executable, DAILY_SCRIPT], cfg)
        elif choice == "5":
            test_connectivity(cfg)
        elif choice == "6":
            cfg = prompt_configure(cfg, ENV_PATH)
        elif choice == "0":
            print("已退出。")
            break
        else:
            print("无效选项，请输入 0-6。")


def main():
    if "--self-test" in sys.argv:
        run_self_test()
        return
    try:
        interactive_loop()
    except KeyboardInterrupt:
        print("\n已取消退出。")


if __name__ == "__main__":
    main()
