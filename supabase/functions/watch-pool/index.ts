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

function inferExchange(code: string): "sh" | "sz" {
  return code.startsWith("15") || code.startsWith("16") ? "sz" : "sh";
}

function validateCode(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const code = raw.trim();
  return /^\d{6}$/.test(code) ? code : null;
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

async function triggerGitHubBackfill(code: string): Promise<boolean> {
  const pat = (Deno.env.get("GITHUB_PAT") ?? "").trim();
  const repo = (Deno.env.get("GITHUB_REPO") ?? "").trim();
  if (!pat || !repo) return false;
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
          inputs: {
            mode: "backfill_codes",
            codes: code,
          },
        }),
      },
    );
    return resp.status === 204 || resp.ok;
  } catch {
    return false;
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
        });
      }

      case "upsert_etf": {
        const code = validateCode(payload.code);
        const industry = String(payload.industry ?? "").trim();
        let name = typeof payload.name === "string" ? payload.name.trim() : "";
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

        await db.request(
          "POST",
          "/watch_etfs?on_conflict=code",
          [{
            code,
            name,
            exchange,
            industry,
            close,
            sync_status: hasSeries ? "synced" : "pending_backfill",
            sync_error: null,
          }],
          "resolution=merge-duplicates,return=minimal",
        );

        const stats = await db.recompute();
        let backfillTriggered = false;
        if (!hasSeries) {
          backfillTriggered = await triggerGitHubBackfill(code);
        }

        return jsonResponse({
          ok: true,
          code,
          name,
          industry,
          sync_status: hasSeries ? "synced" : "pending_backfill",
          backfill_triggered: backfillTriggered,
          stats,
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
