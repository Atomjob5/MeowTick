# 喵票（MeowTick）详细设计报告（v4 · 双模式雷达版）

> **项目定位**：面向 iOS 的“国家队”与自建关注池双模式 ETF 资金动向雷达应用
> **参考基准**：[etf-radar](file:///Users/chenzhenkai/dev/codex/MeowTick/etf-radar)（H-Jett 开源版本）
> **Slogan**：*“瞄一眼大资金的票”*
> **版本演进说明**：**v3（M1–M4，国家队雷达基础版）**已全部落地并上线；**v4（M5–M8）**在完全保留原有国家队统计逻辑不变的前提下，新增独立的 **「ETF 关注」** 入口（蓝系小清新配色 + 液态玻璃模式切换 + 云端行业/ETF 自主维护）。

---

## 1. 项目总览与核心拍板结论

经过多轮架构与视觉推演，**喵票（MeowTick）** 的所有技术选型、数据口径与视觉风格已全部锁定：

| 决策维度 | 最终锁定方案 | 核心价值与考量 |
| :--- | :--- | :--- |
| **后端与托管架构** | **GitHub Actions + Supabase（Postgres 关系表 + 轻量化视图/RPC + Edge Function）** | 每个交易日 Actions 自动采集并 `UPSERT` 写入 Postgres，**免费版天然保活不休眠**；iOS 零第三方 SDK，通过系统代理直连 Supabase PostgREST/RPC + 本地磁盘缓存离线兜底 |
| **账号与本地数据** | **免登录，本地单标的自选（`SwiftData`）+ 云端「ETF 关注」管理口令（`Keychain`）** | 打开即用，无注册门槛；个人本地盯盘自选存本机，「ETF 关注」行业与标的池通过管理员口令经 Edge Function 安全写入云端 |
| **目标系统与签名** | **iOS 26.0+**（真机实测 **iOS 27.2.1**）+ **免费个人 Apple ID** | 原生 Liquid Glass 与 Swift 6；7 天周期覆盖续签（保留本地自选与小组件配置） |
| **桌面与锁屏小组件** | **W1 零 App Group 架构**（Small 2×2 + Medium 4×2 + 锁屏矩形） | 严格规避免费账号不支持 `App Groups` 的限制；小组件独立直连 `get_widget_signals()` RPC（约 12 KB）并支持 `AppIntent` 长按配置 |
| **上游口径一致性** | **100% 沿用 `H-Jett/etf-radar` 原始口径** | 保留原有 34 类行业分类、5 大机构分组及 `"证金"` 关键词规则**不做修改**，确保与原项目数字完全对齐 |
| **UI / UX 设计方案** | **双模式主题：晨雾鼠尾草（ETF 国家队）× 晴空小清新蓝（ETF 关注）**（均配柔暗夜间模式） | 由工作区 4 个专业设计 Skill 联合重塑；右上角升级为原生 Liquid Glass 切换按钮，一键在「ETF 国家队」与「ETF 关注」间切换，不污染原有统计逻辑 |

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

---

## 9. v4 架构演进详设：双模式雷达（「ETF 国家队」×「ETF 关注」）与自主维护

> **设计背景**：由于国家队持仓统计依赖半年报/年报十大人动态识别与严格的基准口径，直接在原库上人工增删行业或 ETF 会导致持仓合计、国家队占比与历史报告期点位严重混乱。因此 **v4 采用「平行隔离架构」**——完全保留原有国家队数据与采集口径不动，新增一套不含国家队统计口径的 **「ETF 关注」** 独立工作区。

### 9.1 核心设计原则与拍板结论

| 演进维度 | 最终锁定方案 | 说明 |
| :--- | :--- | :--- |
| **口径隔离原则** | **国家队表与关注池表完全物理隔离** | 原 `industries`、`etfs`、`etf_holder_periods`、`industry_daily_trends` 与 `get_radar_snapshot()` **保持 100% 只读不变**；关注池独立使用 `watch_industries`、`watch_etfs`、`watch_industry_daily_trends`，仅复用共享行情客观事实表 `etf_daily_series` |
| **首页右上角切换入口** | **移除 `MM-DD 盘后更新` 提示胶囊，改为 iOS 26 原生液态玻璃切换按钮** | 点击弹出双选项菜单：**「ETF 国家队」** 与 **「ETF 关注」**；最近行情日与同步状态保留在「设置 → 采集与同步」查看 |
| **视觉主题联动** | **「ETF 国家队」保持晨雾鼠尾草绿；切入「ETF 关注」整套切换为「晴空小清新蓝」** | 覆盖顶部雷达徽标、Hero 卡片渐变、胶囊控件、图表主色、进度条与底部 Liquid Glass Tab Bar `.tint(...)` |
| **底部导航栏组织** | **保留 4 Tab：`雷达` / `走势` / `自选` / `设置`** | 顶部叫 **「ETF 关注」**，底部本地标的核心盯盘 Tab 保留叫 **「自选」**，二者命名清晰不冲突，两个模式下均可正常浏览 |
| **维护入口位置** | **始终在「设置」页展示「ETF 关注维护」分组** | 不受当前首页所处模式限制，包含：**行业维护**（支持单笔增删改排序 + 从国家队行业批量多选导入）、**ETF 维护**（支持单笔录入 6 位 ETF 代码自动识别与添加） |
| **云端存储与安全** | **路线 A：Supabase 独立表 + Edge Function + 管理员口令（Keychain）** | 复用 GitHub Actions 每日全市场份额抓取免费续更自定义 ETF；新增库外 ETF 自动触发 Actions 单标的快速回填（约 15–30 秒） |

---

### 9.2 双模式指标口径对照表

切入 **「ETF 关注」** 后，界面框架、排序（按规模 / 按增量）、`¥ / %` 切换、全部行业页及热力图均可无缝复用，仅将依赖“国家队持仓报告期”的字段自然映射为**全市场真实基金规模口径**：

| 页面 / 模块 | 「ETF 国家队」模式 | 「ETF 关注」模式 |
| :--- | :--- | :--- |
| **Top Bar 右侧按钮** | 液态玻璃图标菜单（当前：翠绿徽章 / 盾牌） | 液态玻璃图标菜单（当前：晴空蓝星标/望远镜） |
| **Hero 卡片标题与大字** | `国家队 ETF 持仓总市值`（`∑ nt_amount × close`） | `关注 ETF 基金总规模`（`∑ total_share × close`） |
| **Hero 副指标行** | `N 只标的 | M 个行业 | YYYY-MM-DD 报` | `N 只标的 | M 个行业 | MM-DD 盘后口径` |
| **Hero 机构筛选条** | 展示 `全部 / 中央汇金 / 汇金资管 / 社保基金 / 证金公司 / 养老基金` | **隐藏机构筛选条**（卡片更紧凑通透） |
| **今日资金异动** | 命中 4 条异动规则（含 `报告期新进`）的国家队行业 | 命中**前 3 条客观份额/资金异动规则**的自建行业（单日份额 $\ge 3\%$ 且前日 $\ge 1$ 亿份 / 单日净流 $\ge 1$ 亿 / 5 日 $\ge 8\%$） |
| **行业列表 / 热力图** | 主金额=`nt_value`；副进度条=`国家队占比`；右下方支持 `¥` 日净流 / `%` 较上日变动切换；支持 `市值/增量` 排序 | 主金额=`market_value`（行业总规模）；副进度条=`占关注总规模比例`；同样支持 `¥ / %` 切换与 `规模/增量` 排序 |
| **走势 Tab** | 顶部显示分段切换：`行业总份额` \| `报告期持仓` | **隐藏 `报告期持仓`**，直接展示关注池「行业总份额」（保留 `日/周/月` + 7 周期滑动条 + 十字准星） |
| **行业详情 / ETF 详情** | 展示国家队持仓份额、报告期占比、十大持有人（高亮国家队席位） | 展示基金总规模、日净流、10日/近7年日频份额走势与收盘价；底部「十大持有人」卡片可选保留公开披露信息或展示份额/规模结构 |

---

### 9.3 「ETF 关注」蓝系小清新 Design Token 表（晴空薄荷蓝 Light / 柔暗深海蓝 Dark）

保持与方案三同源的“轻盈手账”低饱和通透感与 WCAG AA 对比度（正文 $\ge 5.2:1$），仅将主品牌色系由鼠尾草绿平稳替换为晴空小清新蓝：

| Token 角色 | 晴空小清新蓝（Light · 关注模式） | 柔暗深海蓝（Dark · 关注模式） | 说明与视觉对比 |
| :--- | :--- | :--- | :--- |
| **主画布** `bg.canvas` | `#F2F7FC` | `#0D141C` | 极浅晴空雾蓝纸面 / 深海夜空暗底，无刺眼冷白或纯黑 |
| **悬浮卡面** `bg.surface` | `#FFFFFF`（阴影 `rgba(22,42,66,0.06)`） | `#141F2B`（高光描边 `rgba(236,243,250,0.08)`） | 沿用 `AiryCardModifier`，柔和蓝色系扩散影 |
| **次级表面** `bg.surfaceSoft` | `#E7F0FA` | `#1B2A3A` | 胶囊控件底色、空态占位、进度条轨道 |
| **Hero 氛围底** `bg.hero` | `#DFEEFC → #F0F6FC` | `#16283B → #101B27` | 晴空冰川蓝渐层，右上角嵌 9% 透明猫耳雷达水印 |
| **Hero 描边** `heroBorder` | `rgba(43,116,212,0.18)` | `rgba(88,166,255,0.22)` | 极细同色系柔光描边 |
| **主 / 次 / 弱文字** `ink.1 / 2 / 3` | `#162638` / `#546B82` / `#8297AD` | `#ECF3FA` / `#8DA4BC` / `#5B728A` | 带海盐蓝灰基调的墨色文本，保证长时间阅读不疲劳 |
| **品牌主色** `brand.accent` | `#2B74D4`（底 `#E6F1FC`） | `#58A6FF`（底 `rgba(88,166,255,0.16)`） | 用于图标、选中胶囊、`¥/%` 切换、TabBar 高亮及折线图主色 |
| **A 股涨跌 / 语义色** | 保持珊瑚红 `#DF4F52` 与青松绿 `#229970` 不变 | 保持 `#F26468` 与 `#35C996` 不变 | 金融语义色必须稳定，不随蓝绿主题漂移导致看盘误判 |

> **工程重构方式**：在 [MeowTheme.swift](file:///Users/chenzhenkai/dev/codex/MeowTick/ios/MeowTick/DesignSystem/MeowTheme.swift) 中引入 `enum RadarThemeStyle { case sageGreen, skyBlue }`，由当前激活的工作区模式（`ETF 国家队` → `.sageGreen`，`ETF 关注` → `.skyBlue`）统一注入；保留现有 `MeowTheme.sage(...)` 默认签名或提供带 `style:` 重载，确保增量改造零破坏。

---

### 9.4 系统架构与数据流图（路线 A）

```mermaid
flowchart TD
    subgraph Client["iOS 26/27 客户端"]
        SW["右上角 Liquid Glass 模式切换 (ETF 国家队 / ETF 关注)"]
        VIEW["雷达 / 走势 / 详情 (按模式自动切鼠尾草绿或晴空蓝)"]
        MAINT["设置 -> ETF 关注维护 (行业维护 / ETF 维护 + 口令 Keychain)"]
    end

    subgraph Supabase["Supabase 后端"]
        EF["Edge Function: watch-pool (校验 X-Admin-Token)"]
        CFG["隔离配置与汇总表: watch_industries / watch_etfs / watch_industry_daily_trends"]
        SERIES["共享行情事实表: etf_daily_series (全市场收盘价与总份额)"]
        NT["原有国家队只读表: industries / etfs / etf_holder_periods (严格不变)"]
        RPC["SQL RPC: recompute_watch_aggregates() / get_watch_snapshot()"]
    end

    subgraph CI["GitHub Actions 采集器"]
        DAILY["每日定时 daily.py (顺手更新 watch_etfs)"]
        BACKFILL["按需触发 backfill_codes (新录入库外 ETF 15-30s 回填)"]
    end

    SW --> VIEW
    VIEW -->|"只读 RPC: get_watch_snapshot()"| RPC
    MAINT -->|"HTTPS + X-Admin-Token"| EF
    EF -->|"写入/导入行业与 ETF"| CFG
    EF -->|"即时触发重算"| RPC
    EF -.->|"仅库外新 ETF 触发 workflow_dispatch"| BACKFILL
    SERIES --> RPC
    RPC --> CFG
    NT -->|"批量导入国家队行业时只读引用"| EF
    DAILY --> SERIES
    DAILY --> CFG
    BACKFILL --> SERIES
    BACKFILL --> CFG
```

#### 单笔录入 ETF 时序图

```mermaid
sequenceDiagram
    participant U as "用户 (设置 -> ETF 维护)"
    participant App as "MeowTick iOS App"
    participant EF as "Edge Function (watch-pool)"
    participant DB as "Supabase Postgres"
    participant GHA as "GitHub Actions (backfill_codes)"

    U->>App: "输入 6 位代码 (如 588000)"
    App->>EF: "POST { action: 'lookup_etf', code: '588000' }"
    EF->>DB: "先查 etfs / etf_daily_series"
    alt 库内已有数据
        EF-->>App: "秒回名称、交易所与最新价 (historyReady: true)"
    else 库外新标的
        EF->>EF: "实时请求新浪/东财行情接口解析名称与最新价"
        EF-->>App: "返回名称与最新价 (historyReady: false)"
    end
    U->>App: "选择归属行业并点击添加"
    App->>EF: "POST { action: 'upsert_etf', code, name, industry }"
    alt 库内已有 etf_daily_series
        EF->>DB: "写入 watch_etfs (sync_status='synced') + recompute_watch_aggregates()"
        EF-->>App: "立即返回成功，App 刷新即可看全部历史走势"
    else 库外新标的
        EF->>DB: "写入 watch_etfs (sync_status='pending_backfill')"
        EF-->>GHA: "异步调用 GitHub workflow_dispatch (mode=backfill_codes)"
        EF-->>App: "返回已加入并标记同步中"
        GHA->>DB: "15-30秒内拉取 K 线/份额写入 etf_daily_series 并重算 watch_etfs -> synced"
    end
```

---

### 9.5 Supabase 增量表结构与 RPC 设计（`supabase/migrations/002_watch_pool_schema.sql`）

以下对象均独立于 v3 的国家队表，不修改原有表结构、视图或 `get_radar_snapshot()` / `get_widget_signals()`：

#### 1. 新增表结构（3 张表）

| 表名 | 主键 / 约束 | 核心字段 | 用途与说明 |
| :--- | :--- | :--- | :--- |
| `public.watch_industries` | `industry TEXT PRIMARY KEY` | `id SERIAL UNIQUE`, `display_order INT DEFAULT 999`, `icon_symbol TEXT`, `tint_hex TEXT`, `num_etfs INT`, `daily_members INT`, `market_value DOUBLE PRECISION`, `nt_ratio_share DOUBLE PRECISION`（占关注总规模比例）, `total_share DOUBLE PRECISION`, `delta_share_1d`, `delta_share_1d_pct`, `est_net_flow_1d`, `delta_share_5d_pct`, `sparkline_10d DOUBLE PRECISION[]`, `is_anomaly BOOLEAN`, `anomaly_reason TEXT`, `updated_at TIMESTAMPTZ` | 存储关注池自定义行业配置与最新聚合指标（支持热力图、排序、`¥/%` 切换与异动条） |
| `public.watch_etfs` | `code TEXT PRIMARY KEY` | `name TEXT NOT NULL`, `exchange TEXT CHECK (exchange IN ('sh','sz'))`, `industry TEXT NOT NULL REFERENCES public.watch_industries(industry) ON UPDATE CASCADE ON DELETE RESTRICT`, `index_name TEXT DEFAULT ''`, `close`, `total_share`, `market_value`, `delta_share_1d`, `delta_share_1d_pct`, `est_net_flow_1d`, `delta_share_5d_pct`, `delta_share_20d_pct`, `sparkline_10d DOUBLE PRECISION[]`, `is_anomaly BOOLEAN`, `anomaly_tags TEXT[]`, `sync_status TEXT CHECK (sync_status IN ('synced','pending_backfill','error'))`, `sync_error TEXT`, `created_at TIMESTAMPTZ`, `updated_at TIMESTAMPTZ` | 存储关注池 ETF 清单与最新衍生信号；支持改名自动级联、删除行业防误删校验 |
| `public.watch_industry_daily_trends` | `PRIMARY KEY (industry, trade_date)` | `total_share DOUBLE PRECISION`, `num_etfs INT`, `daily_members INT` | 支撑关注模式「走势」Tab 行业日/周/月曲线与重算联动 |

> **共享表复用**：单只 ETF 的多年历史价格与日总份额继续复用 `public.etf_daily_series (code, trade_date)`，App 进入任意 ETF 详情页（无论国家队还是关注池）查询路径完全一致，零数据冗余。

#### 2. 安全策略（RLS）与 SQL RPC

- **RLS 策略**：3 张新表全部启用 `ROW LEVEL SECURITY`，仅向 `anon`、`authenticated` 开放 `SELECT`，**禁止客户端直接 `INSERT / UPDATE / DELETE`**；写入与重算仅允许持有 `service_role` 的 Edge Function 与 GitHub Actions 执行。
- **`get_watch_snapshot()`（只读 JSONB RPC，约 10–25 KB）**：
  - 返回 `{ meta: { trade_date, prev_trade_date, num_etfs, num_industries, total_market_value, net_flow_1d_yuan, anomaly_industry_count, generated_at_iso }, industries, etfs }`；
  - 供 iOS 客户端启动和切换模式时单请求加载并本地磁盘缓存（`watch_snapshot_v1`）。
- **`recompute_watch_aggregates()`（`SECURITY DEFINER` SQL RPC，仅 `service_role` 可调）**：
  - 当用户在 App 内新增/移动/删除行业或对库内已有 ETF 进行增删改时，直接基于 `watch_etfs` 与 `etf_daily_series` 在数据库内完成毫秒级重算：
    1. 更新每只 `watch_etfs` 的 `close`、`total_share`、`market_value`、`delta_share_1d`、`delta_share_1d_pct`、`est_net_flow_1d`、`delta_share_5d_pct`、`delta_share_20d_pct`、`sparkline_10d` 与前 3 条异动判定；
    2. 聚合更新 `watch_industries` 的 `num_etfs`、`market_value`、`total_share`、`delta_share_1d`、`delta_share_1d_pct`、`est_net_flow_1d`、`sparkline_10d` 与 `is_anomaly`；
    3. 重建受影响行业的 `watch_industry_daily_trends`（遵循 `MIN_DAILY_POINTS = 5` 口径，确保改完行业后「走势」Tab 立即准确）。

---

### 9.6 Edge Function 鉴权与 API 契约（`supabase/functions/watch-pool/index.ts`）

#### 1. 鉴权设计
- 在 Supabase Project Secrets 配置：
  - `MEOWTICK_ADMIN_TOKEN`：用户自定义的维护管理口令；
  - `GITHUB_PAT` / `GITHUB_REPO`（如 `Atomjob5/MeowTick`）：可选，仅在录入“国家队库外全新 ETF”时用于触发单标的快速回填 Workflow。
- iOS 客户端将用户输入的口令存入 **iOS Keychain**（`AdminTokenStore`），请求头携带 `X-Admin-Token`，Edge Function 使用常量时间比对验证通过后再以 `service_role` 客户端执行操作。

#### 2. Action 接口清单

| `action` | 请求参数 | 核心行为与返回值 |
| :--- | :--- | :--- |
| `verify_token` | 无（仅校验 Header） | 验证口令是否有效，返回 `{ ok: true }` 或 `401` |
| `upsert_industry` | `{ old_industry?, industry, display_order?, icon_symbol?, tint_hex? }` | 新建或重命名行业（重命名时外键 `ON UPDATE CASCADE` 自动更新关联 ETF 归属）并调用 `recompute_watch_aggregates()` |
| `delete_industry` | `{ industry, migrate_to? }` | 若行业下仍有 ETF 且未传 `migrate_to`，返回提示需要迁移目标；传入 `migrate_to` 时先把关联 ETF 迁移至目标行业再删除并重算 |
| `reorder_industries` | `{ ordered_industries: [String] }` | 批量更新 `display_order`，即时生效 |
| `import_nt_industries` | `{ industries: [String], include_etfs: Bool }` | 从 `public.industries` 批量导入所选行业（跳过已存在项）；若 `include_etfs = true`，同步把所选行业下的 `public.etfs` 写入 `watch_etfs` 并立即重算（全量历史秒级就绪） |
| `lookup_etf` | `{ code }` | 校验 6 位代码格式并识别 `sh/sz`；优先查 `public.etfs` / `etf_daily_series`，未命中时实时请求公开行情接口（新浪/东财）返回 `{ code, name, exchange, close, history_ready, in_watch_pool }` 供界面录入前预览确认 |
| `upsert_etf` | `{ code, industry, name? }` | 写入 `watch_etfs`。若 `etf_daily_series` 已有该标的历史数据，直接设为 `synced` 并调用 `recompute_watch_aggregates()`；否则设为 `pending_backfill` 并异步触发 GitHub Actions `backfill_codes` |
| `delete_etf` | `{ code }` | 从 `watch_etfs` 移除指定标的，并调用 `recompute_watch_aggregates()` |

---

### 9.7 采集器与 GitHub Actions 增量改造

1. **`collector/collect.py` 每日增量同步（`sync_watch_pool()`）**：
   - 保持 `run_daily()` 与国家队全流程逻辑 **0 改动**，仅在每日流程末尾追加 `sync_watch_pool()`；
   - **几乎零额外网络请求**：复用当次 `run_daily()` 已经抓下来的**全市场上交所（SSE）与深交所（SZSE）ETF 份额字典**，按 `watch_etfs` 代码列表更新当日份额、补齐当日收盘价、写入 `etf_daily_series`，并更新 `watch_etfs` / `watch_industries` / `watch_industry_daily_trends`（计算规则复用 [signals.py](file:///Users/chenzhenkai/dev/codex/MeowTick/collector/signals.py)，仅不执行国家队第 4 条规则）。
2. **`collector/collect.py` 单标的快速回填（`run_backfill_codes(codes)`）**：
   - 专为通过 App 新增的库外 ETF 设计：仅针对传入的 1~数只 `code`，抓取其近 5~10 年日 K（东财/新浪）、上交所近期份额或深交所 `fund_jjgm` 历史份额，以及最近一期公开基本份额/持有人；
   - 写入 `etf_daily_series` 后调用 `recompute_watch_aggregates()` 并将 `watch_etfs.sync_status` 更新为 `synced`（全流程约 **15–30 秒**）。
3. **`.github/workflows/collect.yml`**：
   - `workflow_dispatch.inputs.mode` 新增 `backfill_codes` 选项，并增加 `codes` 输入参数（逗号分隔 6 位代码），定时任务保持不变。

---

### 9.8 iOS 交互与设置页维护流程

1. **顶部模式切换与视觉联动**：
   - 在 [RadarHomeView.swift](file:///Users/chenzhenkai/dev/codex/MeowTick/ios/MeowTick/Features/Radar/RadarHomeView.swift) 删除右上角 `11-27 盘后更新` 状态条，替换为原生 Liquid Glass 菜单按钮（`Menu` + `.glassEffect(.regular.interactive(), in: .capsule)` 或圆形按钮），点击切换 `ETF 国家队` / `ETF 关注`（持久保存至 `@AppStorage`）；
   - 新增 `@Observable` 状态容器 `WatchPoolStore`（与现有 `RadarStore` 平行，独立维护 `watch_snapshot_v1` 磁盘缓存与刷新状态）；
   - [TrendsView.swift](file:///Users/chenzhenkai/dev/codex/MeowTick/ios/MeowTick/Features/Trends/TrendsView.swift) 与 [RootTabView.swift](file:///Users/chenzhenkai/dev/codex/MeowTick/ios/MeowTick/App/RootTabView.swift) 根据当前模式自动绑定数据源与 `MeowTheme` 色板（鼠尾草绿 vs 晴空小清新蓝）。
2. **设置页新增「ETF 关注维护」分组**（始终展示，位置紧邻「数据服务」下方）：
   - **维护口令状态行**：未解锁时点击弹窗输入口令并通过 `verify_token` 校验后写入 Keychain；已解锁显示「已解锁 · 点击退出」；
   - **「行业维护」二级页面（`WatchIndustryManageView`）**：
     - 顶部提供两个主操作：**`+ 新建行业`**（单笔录入名称并选图标）与 **`从国家队批量导入`**（弹出多选 Sheet，勾选多个国家队行业，底部带开关 `同时导入所属国家队 ETF` 并在导入后即时展示结果）；
     - 列表支持 **长按拖拽排序（`EditMode`）**、**点击重命名**、**左滑删除**（若该行业下有 ETF，自动弹出 Sheet 让用户选择迁移到哪个目标行业后再删除）。
   - **「ETF 维护」二级页面（`WatchETFManageView`）**：
     - 顶部搜索框 + 右上角 **`+ 添加 ETF`** Sheet：输入 6 位代码自动防抖调 `lookup_etf` 实时回显 ETF 名称、交易所标志（`SH`/`SZ`）、最新价及是否已具备完整历史；选择目标自定义行业后一键保存；
     - 若新加标的触发了 `pending_backfill`，列表行展示小标签 `历史同步中…` 并支持下拉刷新自动更新为 `已同步`；
     - 列表按自定义行业分组展示，支持点击快速切换所属行业与左滑删除。

---

### 9.9 v4 高保真界面效果图展示

> [!TIP]
> 以下 4 组 v4 高保真效果图均按上述「晴空小清新蓝 / 柔暗深海蓝」Token 与液态玻璃交互规范在 Retina（2×）无头浏览器中渲染而成。你可以直接打开可交互原型 [meowtick_ui_v4_watch_pool.html](./ui/meowtick_ui_v4_watch_pool.html) 查看全量页面细节。

#### ① 双模式雷达首页对比（ETF 国家队 鼠尾草绿 × ETF 关注 晴空小清新蓝）

![v4 双模式雷达首页对比](./ui/ui_v4_dual_mode_radar.png)

* **右上角液态玻璃模式切换**：移除原有的 `11-27 盘后更新` 提示胶囊，改为 iOS 26 原生液态玻璃胶囊菜单，支持在 **「ETF 国家队」** 与 **「ETF 关注」** 之间一键切换。
* **口径与配色随动**：切入「ETF 关注」后，全界面无缝切换至晴空小清新蓝（`#F2F7FC` 画布 + `#2B74D4` 品牌主色），Hero 卡展示「关注 ETF 基金总规模」与日净流并隐藏国家队机构筛选条；全部行业头部保留排序切换与 `¥ / %` 指标切换。

---

#### ② ETF 关注 · 晴空蓝热力图 & 行业总份额走势

![v4 ETF 关注热力图与走势页](./ui/ui_v4_watch_trends_and_heatmap.png)

* **全部行业热力图（左）**：点击雷达页 `全部行业 (6) >` 进入全量列表/热力图视图，色块随 `¥ / %` 切换与 A 股红涨绿跌实时映射；底部居中保留 `净流出 [色阶] 净流入` 图例。
* **走势页（右）**：切到「ETF 关注」后自动隐藏依赖年报的「报告期持仓」分段，保留横向行业多选胶囊 + 弹窗、日/周/月粒度、7 周期滑动条及蓝色十字准星坐标。

---

#### ③ 设置页「ETF 关注维护」& 行业维护（含国家队批量多选导入）

![v4 设置与行业批量导入界面](./ui/ui_v4_settings_and_maintenance.png)

* **设置页维护分区（左）**：在「设置」页始终展示「ETF 关注维护」分组，包含 Keychain 维护口令状态、`行业维护` 与 `ETF 维护` 入口。
* **行业维护与批量导入（右）**：支持单笔新建、点击改名、拖拽排序与迁移删除，并可一键弹出 **「从国家队行业批量导入」** 多选面板（已存在项自动跳过，可勾选是否同时导入所属国家队 ETF）。

---

#### ④ ETF 维护单笔录入代码 & 柔暗深海蓝夜间模式

![v4 ETF 单笔录入与柔暗深海蓝夜间模式](./ui/ui_v4_etf_manage_and_dark_blue.png)

* **单笔录入 ETF 代码（左）**：输入 6 位代码（如 `588000`）自动防抖校验沪/深交易所并实时回显标的简称与最新价；库内已有标的秒级生效，库外新标的保存后自动触发 GitHub Actions 约 20 秒历史数据回填并显示 `历史同步中…` 状态标签。
* **柔暗深海蓝夜间模式（右）**：深海夜空暗底（`#0D141C`）+ 冰川蓝高亮（`#58A6FF`），与浅色版同源过渡，兼顾夜间复盘低眩光阅读体验。

---

### 9.10 v4 开发里程碑与验收标准（M5 – M8）

| 阶段 | 核心交付物 | 验收标准 |
| :--- | :--- | :--- |
| **M5：Supabase 关注池表与重算 RPC** | `supabase/migrations/002_watch_pool_schema.sql`（3 张隔离表、RLS 只读策略、`recompute_watch_aggregates()`、`get_watch_snapshot()`） | 在 Supabase 执行迁移脚本；现有国家队表与 `get_radar_snapshot()` 零改动；手工测试 RPC 返回结构正确 |
| **M6：Edge Function 与采集器快速回填** | `supabase/functions/watch-pool/index.ts`（口令鉴权 + 行业/ETF CRUD + 国家队批量导入 + 实时代码查询）；`collector/` 增量同步 `sync_watch_pool()` 与 `run_backfill_codes`；`.github/workflows/collect.yml` | 口令校验通过/拦截正常；批量导入秒级重算；录入库外新 ETF 能自动触发 Actions 并在 30 秒内完成 `etf_daily_series` 回填 |
| **M7：iOS 双模式切换与晴空蓝主题** | `MeowTheme` 双色系改造（鼠尾草绿 + 晴空蓝浅/暗双版）；`WatchPoolStore` + 本地缓存；雷达首页右上角原生液态玻璃切换按钮；走势/详情页双模式适配 | 切换至「ETF 关注」整套 UI 平滑变为晴空小清新蓝，Hero 隐藏机构条、走势隐藏报告期持仓、原有「国家队」数据 100% 不受影响 |
| **M8：设置页行业/ETF 维护界面与联调** | `AdminTokenStore`（Keychain）；`WatchIndustryManageView`（单笔 + 国家队批量导入 + 拖拽排序 + 迁移删除）；`WatchETFManageView`（6 位代码实时校验录入 + 行业调整 + 同步状态指示）；真机与模拟器全链路验证 | Xcode 26.3 编译零警告/零错误；在模拟器完成「解锁口令 → 批量导入行业 → 单笔新增 ETF → 切回蓝系雷达/热力图/走势查看」全流程验收 |
