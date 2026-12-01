import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "Content-Type, Authorization, apikey, X-Admin-Token",
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...CORS_HEADERS,
    },
  });
}

function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

class PostgrestError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

class AdminRestClient {
  private baseUrl: string;
  private serviceKey: string;

  constructor(baseUrl: string, serviceKey: string) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
    this.serviceKey = serviceKey;
  }

  private headers(prefer?: string): Record<string, string> {
    const h: Record<string, string> = {
      apikey: this.serviceKey,
      Authorization: `Bearer ${this.serviceKey}`,
      "Content-Type": "application/json",
    };
    if (prefer) h["Prefer"] = prefer;
    return h;
  }

  async request<T>(
    method: string,
    path: string,
    body?: unknown,
    prefer?: string,
  ): Promise<T> {
    const resp = await fetch(`${this.baseUrl}/rest/v1${path}`, {
      method,
      headers: this.headers(prefer),
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const text = await resp.text();
    if (!resp.ok) {
      throw new PostgrestError(resp.status, text.slice(0, 400));
    }
    if (!text.trim()) return undefined as unknown as T;
    return JSON.parse(text) as T;
  }

  async recompute(): Promise<Record<string, unknown>> {
    return await this.request<Record<string, unknown>>(
      "POST",
      "/rpc/recompute_watch_aggregates",
      {},
    );
  }
}

const MIN_HISTORY_START_DATE = "2016-01-01";

function inferExchange(code: string): "sh" | "sz" {
  return code.startsWith("15") || code.startsWith("16") ? "sz" : "sh";
}

function validateCode(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const code = raw.trim();
  return /^\d{6}$/.test(code) ? code : null;
}

function normalizeStartDate(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const s = raw.trim().slice(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s)) return null;
  return s < MIN_HISTORY_START_DATE ? MIN_HISTORY_START_DATE : s;
}

const INDUSTRY_RULES: Array<[string, string[]]> = [
  ["证券保险", ["券商", "证券", "保险", "非银", "金融科技", "证保"]],
  ["银行", ["银行"]],
  ["大金融", ["金融地产", "大金融", "金融"]],
  ["房地产", ["地产", "房地产", "REIT", "reit"]],
  ["债券货币", ["转债", "可转债", "国债", "政金债", "信用债", "公司债", "城投债", "短融", "国开债", "政策性金融债", "货币", "现金", "债ETF", "综合债", "地方债", "30年", "10年", "5年", "活跃债"]],
  ["医药生物", ["医药", "生物", "医疗", "创新药", "疫苗", "中药", "器械", "CXO", "基因", "细胞", "养老产业", "大健康", "健康"]],
  ["食品饮料", ["白酒", "食品", "饮料", "酒ETF", "乳业", "调味"]],
  ["消费", ["消费", "家电", "免税", "旅游", "零售", "美容", "商贸", "纺织", "服装", "宠物"]],
  ["农业", ["农业", "养殖", "畜牧", "种业", "种子", "生猪", "农牧", "乡村振兴"]],
  ["半导体电子", ["半导体", "半导", "芯片", "集成电路", "电子", "面板", "存储", "消费电子", "光电"]],
  ["计算机软件", ["计算机", "软件", "信创", "云计算", "大数据", "网络安全", "数字经济", "数据", "操作系统"]],
  ["人工智能", ["人工智能", "AI", "算力", "智能", "机器人", "智慧"]],
  ["通信", ["通信", "5G", "6G", "物联网"]],
  ["传媒", ["传媒", "游戏", "影视", "文化", "动漫", "元宇宙", "教育", "出版"]],
  ["新能源电力", ["新能源", "光伏", "电池", "锂电", "储能", "风电", "绿电", "碳中和", "氢能", "电力", "核电", "新能车", "电力设备"]],
  ["汽车", ["汽车", "智能车", "车ETF", "整车", "汽零"]],
  ["军工国防", ["军工", "国防", "航空", "航天", "兵器", "船舶"]],
  ["有色金属", ["有色", "黄金", "稀土", "稀有", "金属", "铜", "锂矿", "金矿"]],
  ["材料化工", ["化工", "化学", "新材料", "材料", "农化", "化纤"]],
  ["钢铁", ["钢铁", "钢ETF"]],
  ["煤炭", ["煤炭", "煤ETF"]],
  ["石油石化", ["石油", "油气", "能源化工", "石化"]],
  ["机械制造", ["机械", "高端装备", "工程机械", "智能制造", "工业母机", "专精特新", "先进制造", "装备"]],
  ["建筑建材", ["建筑", "建材", "水泥", "基建", "工程"]],
  ["电力设备", ["输配电", "特高压", "电网"]],
  ["交通运输", ["交运", "运输", "物流", "航运", "港口", "铁路", "交通"]],
  ["公用环保", ["环保", "水务", "公用", "燃气", "水利"]],
  ["红利策略", ["红利", "股息", "低波", "价值", "质量", "现金流"]],
  ["央国企", ["央企", "国企", "国资", "国新"]],
  ["区域主题", ["长三角", "粤港澳", "大湾区", "一带一路", "雄安", "自贸"]],
];

const BROAD_KEYWORDS = [
  "沪深300", "上证50", "上证180", "上证380", "上证综指", "上证指数",
  "中证500", "中证800", "中证100", "中证1000", "中证2000", "中证A500",
  "中证A50", "中证A100", "中证全指", "中证综指", "科创50", "科创100",
  "科创200", "科创综指", "创业板", "深证100", "深证成指", "深证综指",
  "MSCI", "国证2000", "国证1000", "双创", "380", "180", "100ETF",
  "50ETF", "300ETF", "500ETF", "1000ETF", "A50", "A500", "A100",
  "巨潮", "综指", "全指", "超大盘", "大盘", "中盘", "小盘", "价值",
  "科创", "科创板", "300", "500", "800", "1000", "2000", "50AH",
];

const OVERSEAS_KEYWORDS = [
  "恒生", "港股", "H股", "纳斯达克", "纳指", "标普", "日经", "德国",
  "法国", "美国", "中概", "亚太", "东南亚", "越南", "印度", "海外",
  "沙特", "日本", "英国", "全球",
];

const COMMODITY_KEYWORDS = ["原油", "豆粕", "白银", "商品", "能源化工品"];

function classifyETFIndustry(name: string, indexName = ""): string {
  const text = `${name} ${indexName}`;
  for (const [industry, kws] of INDUSTRY_RULES) {
    for (const kw of kws) {
      if (text.includes(kw)) return industry;
    }
  }
  for (const kw of COMMODITY_KEYWORDS) {
    if (text.includes(kw)) return "商品";
  }
  for (const kw of OVERSEAS_KEYWORDS) {
    if (text.includes(kw)) return "海外QDII";
  }
  for (const kw of BROAD_KEYWORDS) {
    if (text.includes(kw)) return "宽基";
  }
  return "其他主题";
}

async function fetchExternalETFQuote(
  code: string,
): Promise<{ name: string; close: number | null; exchange: "sh" | "sz" } | null> {
  const ex = inferExchange(code);
  // 1. Sina HQ fast quote (returns GBK text: var hq_str_sh510300="华泰柏瑞...,open,prevClose,price,...")
  try {
    const resp = await fetch(`https://hq.sinajs.cn/list=${ex}${code}`, {
      headers: {
        Referer: "https://finance.sina.com.cn/",
        "User-Agent":
          "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
      },
    });
    if (resp.ok) {
      const buf = new Uint8Array(await resp.arrayBuffer());
      const text = new TextDecoder("gb18030", { fatal: false }).decode(buf);
      const m = text.match(/"([^"]+)"/);
      if (m && m[1]) {
        const parts = m[1].split(",");
        const name = (parts[0] || "").trim();
        const priceNum = Number.parseFloat(parts[3] || "");
        const prevNum = Number.parseFloat(parts[2] || "");
        const close = Number.isFinite(priceNum) && priceNum > 0
          ? priceNum
          : (Number.isFinite(prevNum) && prevNum > 0 ? prevNum : null);
        if (name) {
          return { name, close, exchange: ex };
        }
      }
    }
  } catch {
    // fallback to EastMoney below
  }

  // 2. EastMoney secid fallback (1.51xxxx / 0.15xxxx)
  try {
    const market = ex === "sh" ? "1" : "0";
    const resp = await fetch(
      `https://push2.eastmoney.com/api/qt/stock/get?secid=${market}.${code}&fields=f58,f43,f60`,
      {
        headers: {
          Referer: "https://quote.eastmoney.com/",
          "User-Agent":
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36",
        },
      },
    );
    if (resp.ok) {
      const json = await resp.json() as {
        data?: { f58?: string; f43?: number; f60?: number };
      };
      const d = json?.data;
      if (d?.f58) {
        const rawPx = typeof d.f43 === "number" && d.f43 > 0 ? d.f43 : d.f60;
        const close = typeof rawPx === "number" && rawPx > 0 ? rawPx / 1000.0 : null;
        return { name: d.f58.trim(), close, exchange: ex };
      }
    }
  } catch {
    // ignore
  }

  return null;
}

type CollectorTaskType =
  | "daily_sync"
  | "holder_sync"
  | "etf_sync"
  | "watch_pool_sync"
  | "full_init"
  | "deep_history_sync";

const TASK_PRIORITIES: Record<CollectorTaskType, number> = {
  etf_sync: 10,
  daily_sync: 50,
  watch_pool_sync: 60,
  holder_sync: 70,
  full_init: 80,
  deep_history_sync: 90,
};

function normalizeTaskType(raw: unknown): CollectorTaskType {
  const s = String(raw ?? "").trim();
  switch (s) {
    case "daily":
    case "daily_sync":
    case "":
      return "daily_sync";
    case "backfill_codes":
    case "etf_sync":
      return "etf_sync";
    case "holder_sync":
    case "holders":
      return "holder_sync";
    case "watch_pool_sync":
    case "watch":
      return "watch_pool_sync";
    case "init":
    case "full_init":
      return "full_init";
    case "deep":
    case "deep_history_sync":
      return "deep_history_sync";
    default:
      return "daily_sync";
  }
}

function cnTodayString(): string {
  const cnMs = Date.now() + 8 * 3600 * 1000;
  return new Date(cnMs).toISOString().slice(0, 10);
}

interface EnqueuedTask {
  id: number;
  task_type: string;
  status: string;
}

async function enqueueCollectorTask(
  db: AdminRestClient,
  params: {
    taskType: CollectorTaskType;
    payload?: Record<string, unknown>;
    triggerSource?: string;
    priority?: number;
    dedupeKey?: string | null;
  },
): Promise<EnqueuedTask> {
  return await db.request<EnqueuedTask>(
    "POST",
    "/rpc/enqueue_collector_task",
    {
      p_task_type: params.taskType,
      p_payload: params.payload ?? {},
      p_trigger_source: params.triggerSource ?? "edge_function",
      p_priority: params.priority ?? TASK_PRIORITIES[params.taskType] ?? 50,
      p_dedupe_key: params.dedupeKey ?? null,
      p_max_attempts: 3,
    },
  );
}

async function triggerGitHubWorkflow(params: {
  mode: CollectorTaskType | "run_pending" | "daily" | "backfill_codes";
  codes?: string;
  start?: string | null;
}): Promise<{ ok: boolean; status?: number; error?: string }> {
  const pat = (Deno.env.get("GITHUB_PAT") ?? "").trim();
  const repo = (Deno.env.get("GITHUB_REPO") ?? "").trim();
  if (!pat || !repo) {
    return {
      ok: false,
      error: "服务端未配置 GITHUB_PAT 或 GITHUB_REPO Secret",
    };
  }
  const inputs: Record<string, string> = { mode: params.mode };
  if (params.codes) {
    inputs.codes = params.codes;
  }
  if (params.start) {
    inputs.start = params.start;
  }
  try {
    const resp = await fetch(
      `https://api.github.com/repos/${repo}/actions/workflows/collect.yml/dispatches`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${pat}`,
          Accept: "application/vnd.github+json",
          "Content-Type": "application/json",
          "User-Agent": "MeowTick-WatchPool-Edge",
        },
        body: JSON.stringify({
          ref: "main",
          inputs,
        }),
      },
    );
    if (resp.status === 204 || resp.ok) {
      return { ok: true, status: resp.status };
    }
    const bodyText = (await resp.text()).slice(0, 240);
    console.error("GitHub workflow dispatch failed:", resp.status, bodyText);
    return {
      ok: false,
      status: resp.status,
      error: `GitHub Actions 返回 HTTP ${resp.status}: ${bodyText || "触发失败"}`,
    };
  } catch (err) {
    const msg = err instanceof Error ? err.message : "网络请求失败";
    console.error("GitHub workflow dispatch error:", msg);
    return { ok: false, error: msg };
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "仅支持 POST 请求" }, 405);
  }

  const expectedToken = (Deno.env.get("MEOWTICK_ADMIN_TOKEN") ?? "").trim();
  if (!expectedToken) {
    return jsonResponse(
      { error: "服务端尚未配置 MEOWTICK_ADMIN_TOKEN Secret" },
      503,
    );
  }
  const providedToken = (req.headers.get("X-Admin-Token") ?? "").trim();
  if (!providedToken || !constantTimeEqual(providedToken, expectedToken)) {
    return jsonResponse({ error: "维护口令无效或已失效" }, 401);
  }

  const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").trim();
  const serviceKey = (Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "").trim();
  if (!supabaseUrl || !serviceKey) {
    return jsonResponse({ error: "缺少 Supabase 服务凭据" }, 500);
  }

  const db = new AdminRestClient(supabaseUrl, serviceKey);

  let payload: Record<string, unknown>;
  try {
    payload = await req.json() as Record<string, unknown>;
  } catch {
    return jsonResponse({ error: "请求体需为有效 JSON" }, 400);
  }

  const action = String(payload.action ?? "").trim();

  try {
    switch (action) {
      case "verify_token": {
        return jsonResponse({ ok: true });
      }

      case "upsert_industry": {
        const industry = String(payload.industry ?? "").trim();
        const oldIndustry = typeof payload.old_industry === "string"
          ? payload.old_industry.trim()
          : "";
        if (!industry) {
          return jsonResponse({ error: "行业名称不能为空" }, 400);
        }

        if (oldIndustry && oldIndustry !== industry) {
          const patchBody: Record<string, unknown> = { industry };
          if (typeof payload.display_order === "number") {
            patchBody.display_order = payload.display_order;
          }
          if (typeof payload.icon_symbol === "string") {
            patchBody.icon_symbol = payload.icon_symbol;
          }
          if (typeof payload.tint_hex === "string") {
            patchBody.tint_hex = payload.tint_hex;
          }
          await db.request(
            "PATCH",
            `/watch_industries?industry=eq.${encodeURIComponent(oldIndustry)}`,
            patchBody,
          );
        } else {
          let displayOrder = typeof payload.display_order === "number"
            ? payload.display_order
            : undefined;
          if (displayOrder === undefined) {
            const existing = await db.request<Array<{ display_order: number }>>(
              "GET",
              `/watch_industries?select=display_order&order=display_order.desc&limit=1`,
            );
            const maxOrder = existing?.[0]?.display_order ?? -1;
            displayOrder = maxOrder >= 999 ? 0 : maxOrder + 1;
          }
          await db.request(
            "POST",
            "/watch_industries?on_conflict=industry",
            [{
              industry,
              display_order: displayOrder,
              icon_symbol: typeof payload.icon_symbol === "string" ? payload.icon_symbol : null,
              tint_hex: typeof payload.tint_hex === "string" ? payload.tint_hex : null,
            }],
            "resolution=merge-duplicates,return=minimal",
          );
        }

        const stats = await db.recompute();
        return jsonResponse({ ok: true, industry, stats });
      }

      case "delete_industry": {
        const industry = String(payload.industry ?? "").trim();
        const migrateTo = typeof payload.migrate_to === "string"
          ? payload.migrate_to.trim()
          : "";
        if (!industry) {
          return jsonResponse({ error: "缺少待删除行业名称" }, 400);
        }

        const children = await db.request<Array<{ code: string }>>(
          "GET",
          `/watch_etfs?select=code&industry=eq.${encodeURIComponent(industry)}`,
        );
        if ((children?.length ?? 0) > 0) {
          if (!migrateTo || migrateTo === industry) {
            return jsonResponse(
              {
                error: "该行业下仍有关注 ETF，请先选择迁移目标行业",
                etf_count: children.length,
              },
              409,
            );
          }
          await db.request(
            "PATCH",
            `/watch_etfs?industry=eq.${encodeURIComponent(industry)}`,
            { industry: migrateTo },
          );
        }

        await db.request(
          "DELETE",
          `/watch_industries?industry=eq.${encodeURIComponent(industry)}`,
        );
        const stats = await db.recompute();
        return jsonResponse({ ok: true, stats });
      }

      case "reorder_industries": {
        const ordered = Array.isArray(payload.ordered_industries)
          ? payload.ordered_industries.map((x) => String(x).trim()).filter(Boolean)
          : [];
        for (let idx = 0; idx < ordered.length; idx++) {
          await db.request(
            "PATCH",
            `/watch_industries?industry=eq.${encodeURIComponent(ordered[idx])}`,
            { display_order: idx },
          );
        }
        return jsonResponse({ ok: true, count: ordered.length });
      }

      case "import_nt_industries": {
        const selected = Array.isArray(payload.industries)
          ? Array.from(new Set(payload.industries.map((x) => String(x).trim()).filter(Boolean)))
          : [];
        const includeEtfs = Boolean(payload.include_etfs);
        if (selected.length === 0) {
          return jsonResponse({ error: "请选择至少 1 个国家队行业" }, 400);
        }

        const existingWatch = await db.request<Array<{ industry: string; display_order: number }>>(
          "GET",
          "/watch_industries?select=industry,display_order",
        );
        const existingSet = new Set((existingWatch ?? []).map((r) => r.industry));
        let nextOrder = (existingWatch ?? []).reduce(
          (acc, r) => (r.display_order < 999 ? Math.max(acc, r.display_order + 1) : acc),
          0,
        );

        const inList = selected
          .map((s) => `"${encodeURIComponent(s.replace(/"/g, '\\"'))}"`)
          .join(",");
        const ntInds = await db.request<Array<{ industry: string; display_order: number }>>(
          "GET",
          `/industries?select=industry,display_order&industry=in.(${inList})&order=display_order.asc`,
        );

        const indRowsToInsert = (ntInds ?? [])
          .filter((r) => !existingSet.has(r.industry))
          .map((r) => ({
            industry: r.industry,
            display_order: nextOrder++,
          }));

        if (indRowsToInsert.length > 0) {
          await db.request(
            "POST",
            "/watch_industries?on_conflict=industry",
            indRowsToInsert,
            "resolution=ignore-duplicates,return=minimal",
          );
        }

        let importedEtfs = 0;
        if (includeEtfs) {
          const ntEtfs = await db.request<Array<{
            code: string;
            name: string;
            exchange: string;
            industry: string;
            index_name?: string;
            close?: number | null;
            total_share?: number;
          }>>(
            "GET",
            `/etfs?select=code,name,exchange,industry,index_name,close,total_share&industry=in.(${inList})`,
          );

          const etfRows = (ntEtfs ?? []).map((e) => ({
            code: e.code,
            name: e.name,
            exchange: e.exchange === "sz" ? "sz" : "sh",
            industry: e.industry,
            index_name: e.index_name ?? "",
            close: e.close ?? null,
            total_share: e.total_share ?? 0,
            market_value: e.close && e.total_share ? e.close * e.total_share : 0,
            sync_status: "synced",
          }));

          if (etfRows.length > 0) {
            await db.request(
              "POST",
              "/watch_etfs?on_conflict=code",
              etfRows,
              "resolution=merge-duplicates,return=minimal",
            );
            importedEtfs = etfRows.length;
          }
        }

        const stats = await db.recompute();
        return jsonResponse({
          ok: true,
          imported_industries: indRowsToInsert.length,
          imported_etfs: importedEtfs,
          stats,
        });
      }

      case "lookup_etf": {
        const code = validateCode(payload.code);
        if (!code) {
          return jsonResponse({ error: "请输入 6 位有效数字 ETF 代码" }, 400);
        }

        const [ntRows, watchRows, seriesRows] = await Promise.all([
          db.request<Array<{ code: string; name: string; exchange: string; close: number | null; industry: string }>>(
            "GET",
            `/etfs?select=code,name,exchange,close,industry&code=eq.${code}&limit=1`,
          ),
          db.request<Array<{ code: string; name: string; industry: string }>>(
            "GET",
            `/watch_etfs?select=code,name,industry&code=eq.${code}&limit=1`,
          ),
          db.request<Array<{ close_price: number | null; trade_date: string }>>(
            "GET",
            `/etf_daily_series?select=close_price,trade_date&code=eq.${code}&order=trade_date.desc&limit=5`,
          ),
        ]);

        const nt = ntRows?.[0];
        const watch = watchRows?.[0];
        const historyReady = (seriesRows?.length ?? 0) > 0;
        const latestSeriesClose = seriesRows?.find((r) => r.close_price != null)?.close_price ?? null;

        if (nt) {
          return jsonResponse({
            code,
            name: nt.name,
            exchange: nt.exchange === "sz" ? "sz" : "sh",
            close: nt.close ?? latestSeriesClose,
            history_ready: true,
            in_watch_pool: Boolean(watch),
            existing_industry: watch?.industry ?? null,
            suggested_industry: nt.industry || classifyETFIndustry(nt.name),
          });
        }

        const live = await fetchExternalETFQuote(code);
        if (!live) {
          return jsonResponse(
            { error: `未查到代码 ${code} 对应的沪/深 ETF 行情` },
            404,
          );
        }

        return jsonResponse({
          code,
          name: live.name,
          exchange: live.exchange,
          close: live.close ?? latestSeriesClose,
          history_ready: historyReady,
          in_watch_pool: Boolean(watch),
          existing_industry: watch?.industry ?? null,
          suggested_industry: classifyETFIndustry(live.name),
        });
      }

      case "upsert_etf": {
        const code = validateCode(payload.code);
        const industry = String(payload.industry ?? "").trim();
        let name = typeof payload.name === "string" ? payload.name.trim() : "";
        const historyStartDate = normalizeStartDate(payload.history_start_date);
        const autoBackfill = payload.auto_backfill === true;
        if (!code || !industry) {
          return jsonResponse({ error: "ETF 代码和所属行业均不能为空" }, 400);
        }

        let exchange = inferExchange(code);
        let close: number | null = typeof payload.close === "number" ? payload.close : null;

        if (!name) {
          const ntRows = await db.request<Array<{ name: string; exchange: string; close: number | null }>>(
            "GET",
            `/etfs?select=name,exchange,close&code=eq.${code}&limit=1`,
          );
          if (ntRows?.[0]) {
            name = ntRows[0].name;
            exchange = ntRows[0].exchange === "sz" ? "sz" : "sh";
            close = close ?? ntRows[0].close;
          } else {
            const live = await fetchExternalETFQuote(code);
            if (!live) {
              return jsonResponse({ error: `未识别的 ETF 代码 ${code}` }, 404);
            }
            name = live.name;
            exchange = live.exchange;
            close = close ?? live.close;
          }
        }

        const seriesCheck = await db.request<Array<{ trade_date: string }>>(
          "GET",
          `/etf_daily_series?select=trade_date&code=eq.${code}&total_share=not.is.null&limit=1`,
        );
        const hasSeries = (seriesCheck?.length ?? 0) > 0;

        const upsertRow: Record<string, unknown> = {
          code,
          name,
          exchange,
          industry,
          close,
          sync_status: hasSeries ? "synced" : "pending_backfill",
          sync_error: null,
        };
        if (historyStartDate) {
          upsertRow.backfill_start_date = historyStartDate;
        }

        await db.request(
          "POST",
          "/watch_etfs?on_conflict=code",
          [upsertRow],
          "resolution=merge-duplicates,return=minimal",
        );

        const stats = await db.recompute();
        let backfillTriggered = false;
        let taskId: number | null = null;
        if (!hasSeries) {
          try {
            const task = await enqueueCollectorTask(db, {
              taskType: "etf_sync",
              payload: {
                codes: [code],
                ...(historyStartDate ? { start_date: historyStartDate } : {}),
              },
              triggerSource: "edge_function",
              priority: TASK_PRIORITIES.etf_sync,
              dedupeKey: `etf_sync:${code}`,
            });
            taskId = task?.id ?? null;
          } catch (err) {
            console.error("enqueue etf_sync failed:", err);
          }
          if (autoBackfill) {
            const dispatch = await triggerGitHubWorkflow({
              mode: "run_pending",
            });
            backfillTriggered = dispatch.ok;
          }
        }

        return jsonResponse({
          ok: true,
          code,
          name,
          industry,
          sync_status: hasSeries ? "synced" : "pending_backfill",
          backfill_triggered: backfillTriggered,
          backfill_start_date: historyStartDate,
          task_id: taskId,
          task_type: !hasSeries ? "etf_sync" : null,
          stats,
        });
      }

      case "trigger_sync": {
        const taskType = normalizeTaskType(payload.mode);
        const start = normalizeStartDate(payload.start);
        const force = payload.force === true;
        const rawCodes = Array.isArray(payload.codes)
          ? payload.codes
          : (typeof payload.codes === "string" ? payload.codes.split(",") : []);
        const validCodes = Array.from(
          new Set(rawCodes.map((c) => validateCode(c)).filter((c): c is string => Boolean(c))),
        );
        if (taskType === "etf_sync" && validCodes.length === 0) {
          return jsonResponse({ error: "缺少有效的 ETF 代码" }, 400);
        }

        const taskPayload: Record<string, unknown> = {};
        if (validCodes.length > 0) taskPayload.codes = validCodes;
        if (start) taskPayload.start_date = start;
        if (force) taskPayload.force = true;

        const dedupeKey = taskType === "etf_sync"
          ? `etf_sync:${validCodes.join(",")}`
          : ((taskType === "daily_sync" || taskType === "holder_sync" || taskType === "watch_pool_sync") && !force
            ? `${taskType}:${cnTodayString()}`
            : null);

        const task = await enqueueCollectorTask(db, {
          taskType,
          payload: taskPayload,
          triggerSource: "edge_function",
          priority: TASK_PRIORITIES[taskType] ?? 50,
          dedupeKey,
        });

        const dispatch = await triggerGitHubWorkflow({
          mode: "run_pending",
        });
        if (!dispatch.ok) {
          return jsonResponse(
            {
              error: dispatch.error ?? "任务已写入队列，但触发 GitHub Actions 失败",
              task_id: task?.id ?? null,
              task_type: taskType,
              task_status: task?.status ?? "pending",
            },
            502,
          );
        }
        return jsonResponse({
          ok: true,
          backfill_triggered: true,
          mode: taskType,
          task_id: task?.id ?? null,
          task_type: taskType,
          task_status: task?.status ?? "pending",
          codes: validCodes.join(",") || null,
          start,
        });
      }

      case "delete_etf": {
        const code = validateCode(payload.code);
        if (!code) {
          return jsonResponse({ error: "无效的 ETF 代码" }, 400);
        }
        await db.request("DELETE", `/watch_etfs?code=eq.${code}`);
        const stats = await db.recompute();
        return jsonResponse({ ok: true, code, stats });
      }

      default:
        return jsonResponse({ error: `未知操作: ${action}` }, 400);
    }
  } catch (err) {
    if (err instanceof PostgrestError) {
      return jsonResponse({ error: err.message }, err.status);
    }
    return jsonResponse(
      { error: err instanceof Error ? err.message : "服务内部错误" },
      500,
    );
  }
});
