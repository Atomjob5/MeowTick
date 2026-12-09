# -*- coding: utf-8 -*-
"""
MeowTick 采集配置（100% 沿用 H-Jett/etf-radar 国家队识别与行业口径，写入 Supabase Postgres）。
"""
import os

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOG_DIR = os.path.join(BASE_DIR, "logs")

# ------------------------------------------------------------------
# “国家队”识别关键词（100% 保留上游口径，包含 "证金"）
# ------------------------------------------------------------------
NT_KEYWORDS = [
    "中央汇金", "汇金资管", "汇金资产管理", "汇金投资",
    "社保基金", "全国社保", "社会保障基金", "基本养老", "养老保险基金",
    "证金", "中国证券金融",
]

NT_GROUPS = [
    ("中央汇金", ["中央汇金投资", "汇金投资"]),
    ("汇金资管", ["汇金资产管理", "汇金资管"]),
    ("证金公司", ["证金", "中国证券金融"]),
    ("社保基金", ["社保基金", "全国社保", "社会保障基金"]),
    ("养老基金", ["基本养老", "养老保险基金"]),
]


def normalize_nt_group(name: str) -> str:
    """把持有人名称归一化到国家队大类；非国家队返回空串。"""
    for group, kws in NT_GROUPS:
        if any(kw in name for kw in kws):
            return group
    return ""


def is_nt_holder(name: str) -> bool:
    return any(kw in name for kw in NT_KEYWORDS)


# ------------------------------------------------------------------
# 采集参数
# ------------------------------------------------------------------
CONNECT_TIMEOUT = 8
READ_TIMEOUT = 15
REQUEST_TIMEOUT = 20
SCAN_WORKERS = 12
SCAN_DELAY = 0.15
PRICE_WORKERS = 6
SHARE_BACKFILL_WORKERS = 4
HOLDER_HISTORY_MAX_PERIODS = 0
MAX_RETRIES = 3
PRICE_FALLBACK_SINA = True
PRICE_SOURCE_ORDER = tuple(
    s.strip().lower()
    for s in os.environ.get("PRICE_SOURCE_ORDER", "tencent,em,sina").split(",")
    if s.strip()
) or ("tencent", "em", "sina")
TENCENT_HOST_COOLDOWN_SEC = float(os.environ.get("TENCENT_HOST_COOLDOWN_SEC", "120"))
TDX_DAILY_PACKAGE_ENABLED = os.environ.get("TDX_DAILY_PACKAGE_ENABLED", "true").strip().lower() in (
    "1", "true", "yes", "on",
)
EM_MIN_INTERVAL = float(os.environ.get("EM_MIN_INTERVAL", "1.0"))
RUN_BUDGET_SEC = int(os.environ.get("RUN_BUDGET_SEC", 18 * 60))
DEFAULT_START_DATE = "2016-01-01"
MARKET_DEFAULT_LOOKBACK_DAYS = int(os.environ.get("MARKET_DEFAULT_LOOKBACK_DAYS", "365"))
MARKET_BACKFILL_BATCH_SIZE = int(os.environ.get("MARKET_BACKFILL_BATCH_SIZE", "80"))
MIN_DAILY_POINTS = 5

# ------------------------------------------------------------------
# 任务队列配置
# ------------------------------------------------------------------
TASK_TYPES = (
    "daily_sync",
    "holder_sync",
    "etf_sync",
    "market_daily_sync",
    "market_backfill_sync",
    "full_init",
    "deep_history_sync",
)

TASK_TYPE_ALIASES = {
    "daily": "daily_sync",
    "backfill_codes": "etf_sync",
    "init": "full_init",
    "deep": "deep_history_sync",
    "holders": "holder_sync",
    "market": "market_daily_sync",
    "market_backfill": "market_backfill_sync",
    "watch": "market_daily_sync",
    "watch_pool_sync": "market_daily_sync",
}

TASK_PRIORITIES = {
    "etf_sync": 10,
    "market_backfill_sync": 20,
    "daily_sync": 50,
    "market_daily_sync": 55,
    "holder_sync": 70,
    "full_init": 80,
    "deep_history_sync": 90,
}

DEFAULT_MAX_ATTEMPTS = 3
RETRY_DELAY_SEC = 600
STALE_TASK_MINUTES = 35
MANUAL_TRIGGER_SOURCES = frozenset({"workflow_dispatch", "edge_function", "manual", "cli"})

UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
)

# ------------------------------------------------------------------
# 异动信号判定阈值
# ------------------------------------------------------------------
ANOMALY_SHARE_1D_PCT = 3.0       # |delta_share_1d_pct| >= 3.0%
ANOMALY_MIN_PREV_SHARE = 1e8     # 前一日总份额 >= 1 亿份
ANOMALY_FLOW_1D_YUAN = 1e8       # |est_net_flow_1d| >= 1.0 亿元
ANOMALY_SHARE_5D_PCT = 8.0       # |delta_share_5d_pct| >= 8.0%

# ------------------------------------------------------------------
# Supabase PostgREST 配置（仅 Actions / 本地管理员通过环境变量注入）
# ------------------------------------------------------------------
SUPABASE_URL = os.environ.get("SUPABASE_URL", "").strip().rstrip("/")
SUPABASE_SERVICE_ROLE_KEY = os.environ.get("SUPABASE_SERVICE_ROLE_KEY", "").strip()
SUPABASE_BATCH_SIZE = 500
SUPABASE_TIMEOUT = 30

# ------------------------------------------------------------------
# 数据源 URL
# ------------------------------------------------------------------
SSE_SHARE_URL = (
    "https://query.sse.com.cn/commonQuery.do?isPagination=true"
    "&pageHelp.pageSize=10000&pageHelp.pageNo=1&pageHelp.beginPage=1"
    "&pageHelp.cacheSize=1&pageHelp.endPage=1"
    "&sqlId=COMMON_SSE_ZQPZ_ETFZL_XXPL_ETFGM_SEARCH_L&STAT_DATE={date}"
)
SZSE_LIST_URL = "https://www.szse.cn/api/report/ShowReport/data"
SZSE_FUND_URL = "https://fund.szse.cn/api/report/ShowReport/data"
SZSE_CALENDAR_URL = "https://www.szse.cn/api/report/exchange/onepersistenthour/monthList"
SINA_HOLDER_PAGE = "https://stock.finance.sina.com.cn/fundInfo/view/FundInfo_JJCYR.php?symbol={code}"
SINA_HOLDER_API = "https://stock.finance.sina.com.cn/fundInfo/api/openapi.php/CaihuiFundInfoService.getFundHolder"
SINA_KLINE_URL = (
    "https://quotes.sina.cn/cn/api/jsonp_v2.php/var%20_data=/CN_MarketDataService.getKLineData"
    "?symbol={prefix}{code}&scale=240&ma=no&datalen={datalen}"
)
TENCENT_KLINE_HOSTS = (
    "https://web.ifzq.gtimg.cn",
    "https://proxy.finance.qq.com/ifzqgtimg",
    "https://ifzq.gtimg.cn",
)
TDX_PACKAGE_URL = "https://www.tdx.com.cn/products/data/data/g4day/{ymd}.zip"
EM_CLIST_HOSTS = (
    "https://push2.eastmoney.com",
    "https://push2delay.eastmoney.com",
)
