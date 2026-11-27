# 喵票（MeowTick）详细设计报告（终版）

> **项目定位**：面向 iOS 的“国家队”ETF 持仓与行业资金动向雷达应用
> **参考基准**：[etf-radar](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar)（H-Jett 开源版本）
> **Slogan**：*“瞄一眼大资金的票”*

---

## 1. 项目总览与核心拍板结论

经过多轮架构与视觉推演，**喵票（MeowTick）** 的所有技术选型、数据口径与视觉风格已全部锁定：

| 决策维度 | 最终锁定方案 | 核心价值与考量 |
| :--- | :--- | :--- |
| **后端与托管架构** | **GitHub Actions + Supabase（Postgres 关系表 + 轻量化视图/RPC）** | 每个交易日 Actions 自动采集并 `UPSERT` 写入 Postgres，**免费版天然保活不休眠**；iOS 零第三方 SDK，通过系统代理直连 Supabase PostgREST/RPC + 本地磁盘缓存离线兜底 |
| **账号与本地数据** | **免登录，自选存本地（`SwiftData`）** | 打开即用，无注册门槛；个人自选与偏好配置完全存于本地设备 |
| **目标系统与签名** | **iOS 26.0+**（真机实测 **iOS 27.2.1**）+ **免费个人 Apple ID** | 原生 Liquid Glass 与 Swift 6；7 天周期覆盖续签（保留本地自选与小组件配置） |
| **桌面与锁屏小组件** | **W1 零 App Group 架构**（Small 2×2 + Medium 4×2 + 锁屏矩形） | 严格规避免费账号不支持 `App Groups` 的限制；小组件独立直连 `get_widget_signals()` RPC（约 12 KB）并支持 `AppIntent` 长按配置 |
| **上游口径一致性** | **100% 沿用 `H-Jett/etf-radar` 原始口径** | 保留原有 34 类行业分类、5 大机构分组及 `"证金"` 关键词规则**不做修改**，确保与原项目数字完全对齐 |
| **UI / UX 设计方案** | **方案三：晨雾鼠尾草 × 轻盈手账雷达**（附**柔暗森系夜间模式**） | 由工作区 4 个专业设计 Skill 联合重塑：清透晨雾浅色基底 + 鼠尾草青 + 异动横向滑卡 + 布局 A 空气悬浮卡片流 |

---

## 2. 上游 `H-Jett/etf-radar` 深度审计与口径对齐

基于本地仓库 [etf-radar](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar) 的源码与快照数据，本项目在迁移至 Supabase 时严格遵守以下核心口径：

### 2.1 时间与计算口径（Single Source of Truth）

1. **时区统一**：所有交易日与运行日志时间戳严格采用**北京时间（UTC+8）**。
2. **份额 T+1 原则**：沪深交易所盘后次日才会披露前一交易日的完整 ETF 份额，因此“行情日（`trade_date`）”永远为**最近一个已披露份额的交易日**；收盘价强制对齐到该行情日（`d <= trade_date`）。
3. **持仓占比 = 报告期点位准确口径**：
   - 十大持有人仅在基金**半年报（`06-30`）**与**年报（`12-31`）**披露，最长滞后约 6 个月；
   - 历史各期持仓按每期实际持有 ETF（含后续退出标的）独立留存在 `etf_holder_periods` 表中，确保历史曲线点位准确；
   - **持有市值（`nt_value`）** $\approx$ 报告期持有份额 $\times$ 最新行情日收盘价（近似估算值）。
4. **行业总线统计守则**：参考 [collect.py](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar/collector/collect.py#L774-L856)，逐日份额点数少于 5 个（`MIN_DAILY = 5`）的新上市或深市缺口 ETF 不计入行业总份额时间序列（防止曲线末端突变），但在行业成员列表中照常展示。

### 2.2 基准数据池与数据源矩阵

* **基准池规模**（截至行情日 `2026-11-26` / 报告期 `2025-12-31`）：**52 只**国家队 ETF、**19 个**当前有持仓行业（[industry.py](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar/collector/industry.py) 共定义 34 条规则）、**5 大机构分组**（`中央汇金`、`汇金资管`、`证金公司`、`社保基金`、`养老基金`），估算总市值约 **¥1.28 万亿**。
* **上游关键词保持说明**：[config.py](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar/collector/config.py#L49) 中的 `("证金公司", ["证金", "中国证券金融"])` 规则会同步命中部分名称含“中证金融科技”的联接基金（如 `159851`、`516860`）。按你的确认，**本项目采集层将原封不动保留该规则**，确保所有统计指标与 `H-Jett/etf-radar` 原版保持一致；个股板块（`stock/`）暂不纳入 MVP。

| 数据维度 | 主数据源 | 兜底数据源 | 反爬与并发策略 |
| :--- | :--- | :--- | :--- |
| **上交所逐日份额** | `query.sse.com.cn` (`ETFGM_SEARCH_L`) | `curl` 带 Cookie 子进程 | 复用主站 Cookie 会话；单次回看最多 12 天 |
| **深交所列表与规模** | `www.szse.cn` (`CATALOGID=1945`) | 东方财富 `clist/get` | 境外 IP 重置时切东财按规模/净值估算 |
| **深交所逐日份额** | `fund.szse.cn` (`CATALOGID=fund_jjgm`) | — | 单窗上限约 110 交易日，自动分窗分页抓取 |
| **每日收盘价** | 东方财富 `push2his.eastmoney.com` | 新浪 `getKLineData` | 东财并发 6 线程；被封 IP 时无缝切新浪兜底 |
| **十大持有人** | 新浪财经 `CaihuiFundInfoService` | — | 12 线程 + 0.15s 随机延迟；众数判定新报告期 |

---

## 3. 整体系统架构与 Supabase 链路

```mermaid
flowchart TD
    subgraph Sources["外部公开数据源 (UTC+8)"]
        SSE["上交所 ETF 份额接口"]
        SZSE["深交所列表与 fund_jjgm 接口"]
        EM["东方财富 K 线 (新浪兜底)"]
        SINA["新浪基金十大持有人接口"]
    end

    subgraph CI["GitHub Actions 采集流水线"]
        CRON["4 个错峰定时槽位 (09:23 / 10:07 / 10:47 / 11:31)"]
        PY["Python 采集与信号引擎 (18分钟预算 + 幂等去重)"]
        UPSERT["Supabase PostgREST 批量 Upsert (service_role key)"]
    end

    subgraph Supabase["Supabase 后端 (免费版自动保活)"]
        PG["Postgres 关系表 (约 15-25 MB)"]
        RPC["轻量化视图 / SQL RPC (get_radar_snapshot / get_widget_signals)"]
        RLS["RLS 行级只读策略 (仅开放 anon SELECT 与 RPC)"]
    end

    subgraph Client["iOS 26/27 客户端 (无 App Group · 免登录)"]
        APP["喵票主 App (URLSession 经代理直连 + 磁盘缓存 + SwiftData 自选)"]
        WGT["WidgetKit 扩展 (独立调用 get_widget_signals + 沙盒缓存)"]
    end

    SSE & SZSE & EM & SINA --> PY
    CRON --> PY --> UPSERT --> PG
    PG --> RPC
    PG --> RLS
    RPC -->|"经系统代理 HTTPS (失败降级本地缓存)"| APP
    RPC -->|"经系统代理 HTTPS (约 12KB)"| WGT
```

### 3.1 关键工程特性

1. **免费版天然保活（Zero Sleep）**：Supabase 免费套餐在连续 7 天无请求时会自动暂停项目；GitHub Actions 每天北京时间 `09:23 / 10:07 / 10:47 / 11:31` 四个错峰槽位均会执行数据库读写与心跳落库，确保数据库**全年 365 天活跃不休眠**。
2. **安全隔离**：
   - 写入权限仅属于持 `SUPABASE_SERVICE_ROLE_KEY`（存入 GitHub Repository Secrets）的 Actions 脚本；
   - iOS 主 App 与小组件仅内置公开可嵌入的 `SUPABASE_ANON_KEY`，受 Postgres **RLS（Row Level Security）** 严格限制为**全表只读**，即使反编译客户端也无法篡改任何数据。
3. **代理访问与断网容错**：iOS 客户端通过系统级代理访问 Supabase HTTPS 接口（`URLSession` 原生支持系统代理，无需额外配置）；若在无代理环境或飞行模式下打开，自动秒读本地磁盘缓存并提示“离线缓存模式（数据截至 XX-XX）”。

---

## 4. Supabase Postgres 表结构、轻量化 RPC 与异动规则

### 4.1 空间占用估算

* `52` 只 ETF × 10 年（约 `2,430` 交易日）日频表 `etf_daily_series` 约 **12.6 万行**；
* 全部关系表 + B-Tree 索引总占用约 **15 ~ 25 MB**，远低于 Supabase 免费版 **500 MB** 上限，支持轻松回溯 10 年历史。

### 4.2 核心关系表设计（DDL 摘要）

| 表名 | 主键 / 唯一约束 | 核心字段 | 消费场景 |
| :--- | :--- | :--- | :--- |
| `radar_meta` | `id = 1` (单行) | `trade_date`, `prev_trade_date`, `report_date`, `prev_report_date`, `num_nt_etfs`, `num_industries`, `total_nt_amount`, `total_nt_value`, `anomaly_industry_count`, `anomaly_etf_count`, `net_flow_1d_yuan`, `industry_order[]`, `generated_at_iso` | 版本探测（秒比对是否有新交易日）与首页 Hero 总览 |
| `industries` | `industry` (PK) | `id` (稳定复用序号), `display_order`, `num_etfs`, `daily_members`, `nt_amount`, `nt_amount_prev`, `nt_value`, `nt_ratio`, `total_share`, `report_share`, `groups_json`, `delta_share_1d`, `delta_share_1d_pct`, `est_net_flow_1d`, `delta_share_5d_pct`, `is_anomaly`, `anomaly_reason` | 雷达首页（布局 A）与行业流向聚合 |
| `etfs` | `code` (PK) | `name`, `exchange`, `industry`, `index_name`, `close`, `total_share`, `report_share`, `nt_amount`, `nt_amount_prev`, `nt_ratio`, `nt_ratio_prev`, `nt_value`, `is_new`, `report_date`, `prev_report_date`, `nt_holders_json`, `all_holders_json`, `delta_share_1d`, `delta_share_1d_pct`, `est_net_flow_1d`, `delta_share_5d_pct`, `delta_share_20d_pct`, `sparkline_10d[]`, `is_anomaly`, `anomaly_tags[]` | 行业详情、ETF 详情、自选卡片 Sparkline 与搜索 |
| `etf_daily_series` | `(code, trade_date)` | `close_price`, `total_share` | ETF 详情页 `1M / 3M / 6M / 1Y / 全部` 按日期区间精准查询（无需下载整年文件） |
| `industry_daily_trends` | `(industry, trade_date)` | `total_share`, `num_etfs`, `daily_members` | 「走势」Tab 行业总份额日/周/月多线对比 |
| `etf_holder_periods` | `(code, report_date)` | `name`, `industry`, `nt_amount`, `nt_ratio`, `report_share` | 「走势」Tab 报告期点位准确序列 & 单只 ETF 历次持仓变化 |
| `collector_runs` | `id` (BIGSERIAL) | `run_at`, `mode`, `status`, `trade_date`, `is_new_trading_day`, `duration_sec`, `warnings_json`, `errors_json`, `stats_json` | 「设置」页 16 格采集心跳条与运行日志 |

### 4.3 轻量化视图与 SQL RPC 接口

为避免客户端每次启动发送 5~6 次零散 HTTP 请求，我们在 Postgres 中定义 2 个聚合 RPC 函数（通过 `POST /rest/v1/rpc/<name>` 或 `GET` 只读调用）：

1. **`get_radar_snapshot()`（预计约 25~35 KB，主 App 首屏单请求完成）**
   - 一次返回 JSON：`{ meta, industries, etf_briefs, recent_runs_16 }`；
   - 其中 `etf_briefs` 包含 52 只 ETF 的基础行情、`sparkline_10d`、`nt_holders_json`（供首页机构过滤实时重算），剔除冗长的 `all_holders_json`（进详情页再按 `code` 单查）。
2. **`get_widget_signals()`（预计约 10~15 KB，专为 WidgetKit 打造）**
   - 仅返回 `{ trade_date, generated_at_iso, top_anomalies[5], industry_briefs[19], etf_signals[52] }`；
   - 字段极度精简，让小组件在 30 MB 内存限制内毫秒级完成解码渲染。
3. **详情与走势按需查询（PostgREST 标准查询）**：
   - ETF 历史曲线：`GET /rest/v1/etf_daily_series?code=eq.510300&trade_date=gte.2026-08-26&order=trade_date.asc`
   - 行业走势对比：`GET /rest/v1/industry_daily_trends?trade_date=gte.2025-11-26&order=trade_date.asc`
   - 报告期点位序列视图 `v_industry_holder_periods`：在 SQL 视图层直接完成按 `(industry, report_date)` 点位聚合。

### 4.4 异动信号自动判定规则

Python 信号引擎在 `UPSERT` 前计算以下 4 项规则，**满足任意一条**即打上 `is_anomaly = true` 与对应标签：

1. **单日份额突变（`share_spike_1d`）**：$|\text{delta\_share\_1d\_pct}| \ge 3.0\%$ 且前一日总份额 $\ge 1\text{ 亿份}$（过滤极小规模 ETF 噪点）。
2. **大额资金申赎（`flow_1d_high`）**：$|\text{est\_net\_flow\_1d}| = |\text{delta\_share\_1d} \times \text{close}| \ge 1.0\text{ 亿元}$。
3. **五日连续异动（`trend_5d_surge`）**：近 5 个交易日累计份额变动率 $|\text{delta\_share\_5d\_pct}| \ge 8.0\%$。
4. **报告期新进重仓（`new_nt_entry`）**：最新半年报/年报中首次出现国家队新进持有（`is_new == true`）。

---

## 5. UI / UX 设计系统（方案三：晨雾鼠尾草 × 轻盈手账雷达）

本项目已在工作区 [.agents/skills/](file:///Users/chenzhenkai/dev/codex/MeowTick/.agents/skills) 完整安装并串联执行了 4 个设计 Skill，结合最终选定的**方案三（小清新晨雾鼠尾草 + 同色系柔暗森系夜间模式）**完成全面视觉重构：

| 顺序 | 已安装 Skill | 在方案三中承担的设计职责 | 核心落地成果 |
| :---: | :--- | :--- | :--- |
| **1** | `ui-ux-pro-max` | 设计系统、日夜对比度校验、语义 Token、SwiftUI 导航规范 | 校准浅色/柔暗双套高对比 Token（文本 $\ge 5.2:1$）、44pt 触控热区、零 Emoji 矢量图标体系 |
| **2** | `frontend-design` | 整体视觉创意与差异化人格 | 打破沉重金融终端套路，确立**「晨雾鼠尾草轻盈手账雷达」**美学，以异动横向滑卡 + 布局 A 空气悬浮卡区分信息主次 |
| **3** | `taste-skill` | 抗模板化（Anti-Slop）与版面细节打磨 | 去掉生硬灰边框与图表霓虹发光，采用同心圆角棉纸阴影卡、单行机构切换胶囊、单行 16 格采集心跳条与一致 4-Tab 悬浮栏 |
| **4** | `emil-design-eng` | 动画曲线、按压反馈与微交互工程规范 | 定义气囊按压 `scale(0.972)`、数字翻滚 `.numericText()`、中轴触感反馈与无障碍降级策略 |

### 5.1 双主题视觉 Design Token 表（日间晨雾浅色 / 夜间柔暗森系）

| Token 角色 | 晨雾浅色（Light 默认） | 柔暗森系（Dark 夜间） | 使用场景与对比度说明 |
| :--- | :--- | :--- | :--- |
| **主画布** `bg.canvas` | `#F3F7F5` | `#0E1512` | 带清晨薄雾青调的柔白 / 深松林暗底，长时间看盘不累眼 |
| **悬浮卡面** `bg.surface` | `#FFFFFF` | `#16211C` | 浅色靠柔和苔藓扩散影分层（无硬边框）；深色附 `0.5pt` 顶部高光 |
| **Hero 氛围底** `bg.hero` | `#E2EFE8 → #F1F6F3` | `#1B2C24 → #141F1A` | 极浅鼠尾草晨雾柔光底，右上角嵌 9% 透明猫耳雷达水印 |
| **主/次文字** `ink.1 / ink.2` | `#1A2B24` / `#5A6E65` | `#ECF4F0` / `#8FA69B` | 深松墨绿灰替代刺眼纯黑，对比度均超过 `5.2:1`（主字 $>13:1$） |
| **A 股涨/净流入** `semantic.up` | `#DF4F52`（底 `#FDEFEF`） | `#F26468`（底 `rgba(242,100,104,0.14)`） | 柔和珊瑚赤红，醒目而不尖锐刺眼（支持一键切换国际绿涨红跌） |
| **A 股跌/净赎回** `semantic.down` | `#229970`（底 `#EAF7F2`） | `#35C996`（底 `rgba(53,201,150,0.14)`） | 青松薄荷绿，用于份额净赎回、采集正常圆点与 Supabase 延迟 |
| **品牌主色** `brand.sage` | `#2E8B6A`（底 `#E5F3ED`） | `#4CC398`（底 `rgba(76,195,152,0.16)`） | 线性猫耳雷达徽标、机构激活胶囊、底部 Tab 选中态 |
| **点缀暖金** `brand.malt` | `#C98E36`（底 `#FDF5E8`） | `#E0AD56`（底 `rgba(224,173,86,0.15)`） | 暖麦芽金，用于`国家队`、`新进`徽章、收藏星标与告警格 |
| **圆润数字** `font.rounded` | `SF Pro Rounded` + `.monospacedDigit()` | 同左 | 苹果原生圆润字体赋予清透友好质感，同时严格等宽防跳动 |

### 5.2 v2 → 方案三（v3）视觉重构评审表（Before / After）

| Before（v2 传统暗黑工具） | After（v3 晨雾鼠尾草方案三） | Why（设计工程依据） |
| :--- | :--- | :--- |
| 常规深灰黑列表，缺少一眼区分“今日异动”与“常规行业”的构图层次 | 引入**「今日资金异动」横向磁吸滑卡（露半张引导滑动）**，下方再用布局 A 空气悬浮卡承接全部行业 | 建立强弱有致的视觉节奏，打开 App 0.5 秒直达今日核心异动（`frontend-design` + `taste-skill`） |
| 机构筛选条孤立浮在列表中段 | 将单行机构切换白色小胶囊**直接内嵌进晨雾 Hero 主卡底部**，右侧自然渐隐 | 减少页面碎片感，强化“总市值 + 筛选器”的因果联动关系（`frontend-design`） |
| 行业图标缺失，全靠纯文字扫描 | 为每个行业配低饱和**莫兰迪粉彩圆底 + `1.7pt` 线性矢量图标**，零 Emoji | 提升小清新辨识度与视觉呼吸感，同时保持图标系统统一（`ui-ux-pro-max`） |
| 仅单一暗黑外观 | 完整建立**「晨雾浅色 + 柔暗森系」**同源双色主题，日间治愈、夜间护眼 | 兼顾白天通勤看盘与晚间复盘习惯，完美融入 iOS 系统外观切换 |

### 5.3 交互与动效工程规范（Emil Kowalski 准则）

| 交互场景 | SwiftUI 实现方式 | 时长与曲线 | 设计依据 |
| :--- | :--- | :--- | :--- |
| **悬浮白卡 / 胶囊按压** | 自定义 `AiryPressButtonStyle`：`scaleEffect(isPressed ? 0.972 : 1.0)` | `145ms` `timingCurve(0.23, 1, 0.32, 1)`（强 `ease-out`） | 轻盈气囊回弹手感，不改变卡片布局边界 |
| **异动横卡横向滑动** | `ScrollView(.horizontal)` + `.scrollTargetBehavior(.viewAligned)` | 原生惯性磁吸 | 顺滑卡位，露出右侧卡片提示可滑动 |
| **机构切换数值过渡** | `.contentTransition(.numericText(value:))` | `180ms` `easeOut` | 高频过滤切换极速响应，数字平滑滚动 |
| **页面推入与详情弹出** | `NavigationStack` / `.sheet` | `spring(duration: 0.26, bounce: 0.14)` | 呼应小清新灵动感，回弹克制不晃眼 |
| **图表拖拽游标** | `.chartXSelection(value:)` + `.sensoryFeedback(.selection)` | 零延迟实时跟随（Tooltip 退场 `120ms`） | 金融数据精确读数不加虚假延迟 |
| **下拉刷新猫耳彩蛋** | 顶部线性猫耳随下拉进度舒展 + `.sensoryFeedback(.impact(flexibility: .soft))` | 跟手形变，松手 `200ms` 复位 | 在不打扰读数的前提下强化“喵票”趣味记忆点 |
| **减少动态效果适配** | `@Environment(\.accessibilityReduceMotion)` | 禁用缩放与位移，保留 `160ms` 淡入淡出 | 遵守无障碍规范 |

### 5.4 信息架构与页面跳转流

```mermaid
flowchart LR
    subgraph Tabs["底部悬浮浅色 Liquid Glass Tab Bar"]
        T1["雷达 (晨雾 Hero + 异动滑卡 + 布局 A)"]
        T2["走势 (行业日/周/月 + 报告期点位序列)"]
        T3["自选 (本地 SwiftData 免登录收藏)"]
        T4["设置 (Actions→Supabase 健康与主题)"]
    end

    subgraph Details["下钻详情页"]
        D_IND["行业详情页 (成员趋势 + 机构分布)"]
        D_ETF["ETF 详情页 (平滑图表 + 十大持有人)"]
        D_LOG["采集日志页 (collector_runs 记录)"]
    end

    subgraph Widgets["桌面与锁屏 WidgetKit (W1 零 App Group)"]
        W_S["Small 2x2 晨雾便签"]
        W_M["Medium 4x2 Top3 异动"]
        W_L["Lock Screen 矩形雷达"]
    end

    T1 -->|"点击行业卡/异动滑卡"| D_IND
    D_IND -->|"点击成员 ETF"| D_ETF
    T3 -->|"点击自选 ETF"| D_ETF
    T4 -->|"查看采集日志"| D_LOG
    W_S -->|"meowtick://etf/code"| D_ETF
    W_M -->|"点击行直达对应 ETF"| D_ETF
    W_L -->|"meowtick://radar"| T1
```

### 5.5 方案三（v3）高保真界面效果图展示

> [!TIP]
> 以下 5 组效果图均严格基于上述 Token、布局与交互规范在 Retina（2x）无头浏览器中渲染而成。你可以直接打开可交互原型 [meowtick_ui_v3_sage.html](./ui/meowtick_ui_v3_sage.html) 点击体验机构切换与图表周期切换效果。

#### ① 雷达首页（晨雾鼠尾草 + 横向异动滑卡 + 布局 A 悬浮卡片流）

![雷达首页 v3 效果图](./ui/ui_v3_radar_home.png)

* **晨雾 Hero 风向卡**：淡鼠尾草薄雾渐变底配合右上角猫耳雷达暗纹，顶部直接点明全市场总市值（`¥1.28 万亿`）与当日净流（`+68.5亿`），底部内嵌单行白色机构切换胶囊。
* **今日资金异动滑卡**：将今日触发异动的 3 个行业以横向磁吸卡片置顶（右侧露半张引导滑动），直接给出份额增减与柔和迷你趋势弧线。
* **全部行业（布局 A）**：下方以纯白棉纸浮卡按持仓市值排序展示常规行业，配低饱和粉彩圆底矢量图标与鼠尾草青占比条。

---

#### ② 行业详情页 & ETF 详情页

![行业详情与 ETF 详情 v3 效果图](./ui/ui_v3_industry_and_etf_detail.png)

* **行业详情页（左）**：仿 *Apple Health* 风格的纯白圆弧折线图卡片、清晰标注 `异动` 与 `新进` 的成分 ETF 列表，以及底部直观的报告期国家队机构占比条。
* **ETF 详情页（右）**：十字发丝线分隔的 2×2 指标卡片、鼠尾草青平滑趋势图（含垂直游标线与 `11-26 · 561.0亿份` 浮窗）、以及用极淡薄荷底色（`#F4FAF7`）温柔高亮国家队席位的十大持有人清单。

---

#### ③ 桌面与锁屏小组件全家福（WidgetKit）

![WidgetKit 小清新桌面与锁屏效果图](./ui/ui_v3_widgets_showcase.png)

* **Small 2×2 小组件**：奶白到淡鼠尾草柔光便签质感，精准聚焦单只关注 ETF 或今日异动榜首。
* **Medium 4×2 小组件**：展示“今日国家队异动 Top 3”，左侧 `3.5px` 圆头珊瑚/青松信号柱清晰直观，支持点击直达对应 ETF 详情。
* **Lock Screen 矩形小组件**：通透磨砂浅色玻璃条，紧贴锁屏时间下方展示今日榜首与活跃行业动向。
* **App Icon**：晨雾鼠尾草渐层底色（`#359D78 → #247458`）搭配纯白线性猫耳雷达图标，识别度极高。

---

#### ④ 本地自选页 & 设置与 Supabase 同步健康页

![自选与设置页 v3 效果图](./ui/ui_v3_watchlist_and_settings.png)

* **本地自选页（左）**：免登录直接通过 `SwiftData` 持久化，内置 `10 日平滑 Sparkline`，底部以极简猫耳分割线温和提示桌面小组件可通过长按独立配置。
* **设置页（右）**：清晰展示 `Actions → Supabase` 同步健康度（单行 16 格胶囊心跳条）、`Supabase Postgres` 代理直连状态与毫秒延迟、本地磁盘缓存管理、外观主题与红绿配色开关。

---

#### ⑤ 日夜双色主题对比（晨雾浅色 vs 柔暗森系）

![晨雾浅色与柔暗森系双主题对比](./ui/ui_v3_light_dark_comparison.png)

* 完美支持 iOS 系统日夜外观自动切换（或在设置页手动锁定）：白天是清透治愈的**晨雾鼠尾草**，夜间自动过渡到低眩光的**柔暗森系**，整套设计语言与信息层级完全同源统一。

---

## 6. iOS 客户端技术架构（SwiftUI + Swift 6 · 零第三方 SDK）

### 6.1 工程组织结构（Monorepo + XcodeGen）

```text
MeowTick/
├── .agents/skills/                 # 已安装的 4 个项目级设计 Skill
├── .github/workflows/
│   └── collect.yml                 # 4槽位错峰定时采集 + 幂等 Upsert 写入 Supabase
├── collector/                      # Python 采集与信号引擎 (requests + supabase REST)
│   ├── config.py                   # 100% 保留原项目国家队关键词、机构分组与并发参数
│   ├── industry.py                 # 34类行业/主题映射规则
│   ├── sources.py                  # 上交所/深交所/东财/新浪抓取与兜底
│   ├── collect.py                  # init / daily / 历史报告期计算逻辑
│   ├── signals.py                  # 异动信号(4规则)与 10日 Sparkline 计算
│   ├── supabase_sync.py            # 使用 SUPABASE_SERVICE_ROLE_KEY 批量幂等 Upsert
│   ├── init.py
│   ├── daily.py
│   └── requirements.txt
├── supabase/
│   └── migrations/
│       └── 001_init_schema.sql     # Postgres 建表 DDL + 索引 + RLS只读策略 + 2个轻量化 RPC
└── ios/
    ├── project.yml                 # XcodeGen 配置 (MeowTick App + MeowTickWidget)
    ├── Shared/                     # 主 App 与小组件共享编译代码 (零第三方依赖)
    │   ├── Config/                 # SupabaseConfig.swift (URL + 公开只读 anon key)
    │   ├── Models/                 # Codable & Sendable 模型 (RadarSnapshot, WidgetSignals...)
    │   ├── Networking/             # actor SupabaseClient (纯 URLSession 走系统代理调 RPC/REST)
    │   ├── Cache/                  # actor DiskCacheStore (独立容器离线缓存)
    │   └── Utils/                  # 亿/万亿格式化、DeepLink 路由、主题色板 Token
    ├── MeowTick/                   # 主 App Target (iOS 26.0+, Swift 6)
    │   ├── App/                    # MeowTickApp.swift, RootTabView.swift, DeepLinkRouter.swift
    │   ├── Persistence/            # SwiftData 模型 (WatchlistItem) + AppStorage 偏好
    │   ├── DesignSystem/           # 晨雾浅色/柔暗森系双色 Token、AiryPressButtonStyle、猫耳矢量组件
    │   └── Features/
    │       ├── Radar/              # 晨雾 Hero + 异动横向滑卡 + 布局 A 行业流 + 行业详情
    │       ├── Trends/             # 行业日/周/月走势 + 报告期点位准确序列
    │       ├── ETFDetail/          # Swift Charts 交互走势 + 十大持有人
    │       ├── Watchlist/          # 免登录本地自选 + 搜索添加 + Sparkline
    │       └── Settings/           # Supabase 状态、16格心跳、采集日志、外观与缓存管理
    └── MeowTickWidget/             # WidgetKit Extension Target (零 App Group)
        ├── MeowTickWidgetBundle.swift
        ├── Intents/                # SelectRadarModeIntent, IndustryEntity, ETFEntity
        ├── Providers/              # RadarTimelineProvider (调用 get_widget_signals RPC)
        └── Views/                  # SmallWidgetView, MediumWidgetView, LockScreenWidgetView
```

### 6.2 离线优先与代理请求时序图

```mermaid
sequenceDiagram
    participant View as "SwiftUI 视图层"
    participant Store as "RadarStore (@Observable)"
    participant Disk as "本地磁盘缓存 (Caches/)"
    participant SB as "SupabaseClient (URLSession 经系统代理)"

    View->>Store: "App 启动 / 下拉刷新"
    Store->>Disk: "1. 读取本地缓存的 radar_snapshot.json"
    Disk-->>Store: "立即返回 (<10ms)"
    Store-->>View: "首屏瞬间渲染 (无代理/离线也立即可用)"
    Store->>SB: "2. 探测 GET /rest/v1/radar_meta?select=trade_date,generated_at_iso"
    alt 网络超时或未开启代理
        SB-->>Store: "返回网络错误"
        Store-->>View: "保留本地缓存并展示「离线缓存」轻量提示"
    else 版本一致且已有缓存
        SB-->>Store: "trade_date 与 generated_at_iso 未变"
        Store-->>View: "跳过全量拉取，仅更新同步时间戳"
    else 发现新数据
        Store->>SB: "3. POST /rest/v1/rpc/get_radar_snapshot (约 30KB)"
        SB-->>Store: "返回全量快照 JSON"
        Store->>Disk: "原子写入覆盖本地磁盘缓存"
        Store-->>View: "numericText 平滑刷新界面与异动滑卡"
    end
```

---

## 7. WidgetKit 零 App Group 架构（免费个人 Apple ID + Supabase 专版）

1. **为什么无 App Group 反而更简单稳定**：
   - 免费个人 Apple ID（Personal Team）禁止开通 `com.apple.security.application-groups`，强行勾选会导致真机签名失败。
   - 本项目共包含 **1 个主 App Target + 1 个 Widget Extension Target**，占用 **2 个 App ID**（符合个人免费账号每周 10 App ID / 同设备 3 自签 App 上限）。
2. **小组件直接消费轻量 RPC**：
   - 小组件通过共享编译的 `SupabaseClient` 直接请求 `get_widget_signals()`（约 12 KB），并独立持久化到小组件自身沙盒 `cachesDirectory` 中；
   - 即使在未开系统代理的短暂时段，系统定时唤醒刷新失败时会自动回退读取小组件沙盒缓存，桌面绝不出现“空白报错卡”。
3. **长按自定义盯盘目标（`AppIntent`）**：
   - 长按桌面小组件点击「编辑小组件」，可在 `全市场异动榜`、`指定行业`、`指定 ETF` 之间自由切换，候选项直接由 `EntityQuery` 从小组件本地缓存 + 内置 52 只种子列表提供。
4. **Deep Link 与刷新节奏**：
   - 点击 Small / Medium 小组件行通过 `meowtick://etf/<code>`（或 `meowtick://industry/<name>`、`meowtick://radar`）直达主 App 对应页面；
   - `TimelineProvider` 配合北京时间盘后更新时间窗口（`09:35`、`10:20`、`11:00`、`11:45`、`21:00`）动态调度，兼顾时效性与省电。

---

## 8. 开发里程碑与最终开工确认

| 阶段 | 核心交付物 | 验收标准 |
| :--- | :--- | :--- |
| **M1：Supabase 数据库与采集流水线** | `supabase/migrations/001_init_schema.sql`（建表、RLS、2 个 RPC 与走势视图）；重构 `collector/`（完整保留原口径 + 异动计算 + Supabase 批量 `UPSERT`）；`.github/workflows/collect.yml`；pytest 单测 | 本地执行建表 SQL 与跑通单测；Actions / 本地实测成功将数据写入你的 Supabase 实例并可通过 `anon key` 只读查回 |
| **M2：iOS 工程骨架与数据层** | `ios/project.yml`（XcodeGen）；`Shared/` 模型、`SupabaseClient`（纯 `URLSession`）、`DiskCacheStore`；`SwiftData` 本地自选模型；内置静态 Preview 种子数据 | 目录结构完整，零第三方依赖，Strict Concurrency 编译零警告 |
| **M3：方案三（晨雾鼠尾草 + 柔暗森系）四页实现** | 完整实现「雷达首页（Hero + 横向异动滑卡 + 布局 A）」、「行业/ETF 详情 + 走势 Tab」、「本地自选 Tab」、「设置与采集心跳 Tab」，全面落地 Emil Kowalski 动效规范与双色主题 | 4 个 Tab 与全部详情交互流畅，离线缓存与代理切换提示健壮 |
| **M4：WidgetKit 全家福与真机联调** | 实现 Small / Medium / Lock Screen 3 款小组件与 `AppIntent` 配置；安装 Xcode 后 `xcodegen generate` 在 **iOS 27.2.1** 真机部署联调 | 免费个人 Apple ID 一次签名通过，小组件长按配置与 Deep Link 跳转均正常 |

> [!IMPORTANT]
> **最终确认即可开工**：
> * 请确认上述 **Supabase Postgres/RPC 架构** 与 **方案三（晨雾鼠尾草 × 柔暗森系）5 组 UI 效果图** 是否已完全符合你的预期？
> * 确认后，我会保持 `/Users/chenzhenkai/dev/codex/MeowTick/etf-radar` 仅作只读参考，并在工作区根目录按 **M1 → M4** 正式开始编写代码（M1 阶段结束时会为你提供一键执行的 Supabase SQL 初始化脚本与 GitHub Secrets 配置指引）。
