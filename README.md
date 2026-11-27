# 喵票（MeowTick）

面向 iOS 26+ 的中国“国家队” ETF 持仓与行业资金动向雷达应用，基于 **GitHub Actions + Supabase Postgres + SwiftUI (零第三方依赖 · 零 App Group)** 构建。

> 参考基准：[etf-radar](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar)（严格只读保留，100% 沿用其 34 类行业分类、5 大机构分组、`NT_KEYWORDS`、UTC+8、T+1 口径与点位准确报告期逻辑）。

---

## 目录结构

```text
MeowTick/
├── .github/workflows/collect.yml       # 4 槽位错峰采集 + 写入 Supabase（天然保活）
├── supabase/migrations/001_init_schema.sql  # 一键建表 + RLS 只读 + 2 个轻量 RPC
├── collector/                          # Python 采集与异动信号引擎
│   ├── config.py                       # 国家队关键词/阈值/Supabase 配置
│   ├── industry.py                     # 34 类行业映射规则
│   ├── sources.py                      # 上交所/深交所/东财/新浪抓取与兜底
│   ├── signals.py                      # 4 条异动规则 + 10 日 Sparkline
│   ├── supabase_sync.py                # service_role 批量幂等 UPSERT
│   ├── collect.py / init.py / daily.py # 采集编排与 CLI 入口
│   ├── seed_from_reference.py          # 从 etf-radar 导入历史数据 / 导出 iOS 种子
│   └── tests/                          # pytest 单元测试
└── ios/                                # XcodeGen + Swift 6（无 App Group）
    ├── project.yml
    ├── Package.swift                   # SwiftPM 本地验证 Shared 层
    ├── Shared/                         # App 与 WidgetKit 共享层
    ├── MeowTick/                       # 方案三「晨雾鼠尾草 × 柔暗森系」主 App
    └── MeowTickWidget/                 # Small / Medium / Lock Screen 小组件
```

---

## 第一步：一键初始化 Supabase 数据库

1. 登录 [Supabase Dashboard](https://supabase.com/dashboard) 创建新项目（免费版即可，全库含 10 年日频数据仅约 **15–25 MB**）。
2. 打开左侧菜单 **SQL Editor → New Query**。
3. 复制 [001_init_schema.sql](file:///Users/chenzhenkai/dev/codex/MeowTick/supabase/migrations/001_init_schema.sql) 全部内容并点击 **Run**（脚本完全幂等，可重复执行）。
4. 验证建表与 RPC 是否就绪，可在 SQL Editor 执行：
   ```sql
   SELECT table_name FROM information_schema.tables WHERE table_schema = 'public';
   SELECT public.get_radar_snapshot();
   ```
5. 前往 **Project Settings → API** 记录以下 3 个值：
   - `Project URL`（形如 `https://xxxx.supabase.co`）
   - `anon / public` Key（只读，供 iOS App 与 Widget 使用）
   - `service_role` Key（高权限写入，**仅配置到 GitHub Actions Secrets，绝不写入客户端代码**）

---

## 第二步：导入历史基线数据 & 配置 GitHub Actions

### 2.1 一键导入 10 年历史基线数据（本地一次性）
```bash
cd /Users/chenzhenkai/dev/codex/MeowTick
pip install -r collector/requirements.txt
export SUPABASE_URL="https://xxxx.supabase.co"
export SUPABASE_SERVICE_ROLE_KEY="eyJhbGciOi..."
python3 collector/seed_from_reference.py --push-supabase
```

### 2.2 配置 GitHub Secrets
在你的 GitHub 仓库进入 **Settings → Secrets and variables → Actions → New repository secret**，添加：
- `SUPABASE_URL`：你的 Supabase Project URL
- `SUPABASE_SERVICE_ROLE_KEY`：你的 Supabase `service_role` Key

工作流 [.github/workflows/collect.yml](file:///Users/chenzhenkai/dev/codex/MeowTick/.github/workflows/collect.yml) 会在每个交易日北京时间 **09:23 / 10:07 / 10:47 / 11:31** 自动运行增量采集并写入 `collector_runs` 心跳，既防交易所反爬封锁，又确保 Supabase 免费版全年活跃不休眠。也可以在 **Actions → MeowTick 采集国家队 ETF 数据 → Run workflow** 手动触发 `daily` 或 `init`。

---

## 第三步：生成 iOS 工程并使用免费个人 Apple ID 真机部署

1. 安装 Xcode 与 XcodeGen：
   ```bash
   brew install xcodegen
   ```
2. 填入只读客户端配置（方式二选一）：
   - **构建前写入**：在 [ios/MeowTick/Info.plist](file:///Users/chenzhenkai/dev/codex/MeowTick/ios/MeowTick/Info.plist) 与 [ios/MeowTickWidget/Info.plist](file:///Users/chenzhenkai/dev/codex/MeowTick/ios/MeowTickWidget/Info.plist) 中填入 `SUPABASE_URL` 与 `SUPABASE_ANON_KEY`；
   - **或真机运行后配置**：直接在 App「设置 → Supabase Postgres」页面填入并点击「保存并测试同步」。
3. 生成 `.xcodeproj`：
   ```bash
   cd /Users/chenzhenkai/dev/codex/MeowTick/ios
   xcodegen generate
   open MeowTick.xcodeproj
   ```
4. 在 Xcode 中为 `MeowTick` 与 `MeowTickWidget` 两个 Target 分别勾选 **Signing & Capabilities → Automatically manage signing**，Team 选择你的免费个人 Apple ID（若 Bundle ID 提示占用，可将 `ios/project.yml` 中的 `bundleIdPrefix` 改为个人域名后重新执行 `xcodegen generate`）。
5. **注意**：本项目采用 **W1 零 App Group 架构**，仅使用 2 个 App ID，不申请任何受限权限，免费个人账号可一次签名运行主 App 与全部 3 款桌面/锁屏小组件。
