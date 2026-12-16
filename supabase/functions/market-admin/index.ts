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
      "/rpc/recompute_market_aggregates",
      {},
    );
  }
}

const MIN_HISTORY_START_DATE = "2010-01-01";
const MARKET_BACKFILL_BATCH_SIZE = Math.max(
  1,
  Number.parseInt((Deno.env.get("MARKET_BACKFILL_BATCH_SIZE") ?? "80").trim(), 10) || 80,
);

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

type CollectorTaskType =
  | "daily_sync"
  | "holder_sync"
  | "etf_sync"
  | "market_daily_sync"
  | "market_backfill_sync"
  | "full_init"
  | "deep_history_sync";

const TASK_PRIORITIES: Record<CollectorTaskType, number> = {
  etf_sync: 10,
  market_backfill_sync: 20,
  daily_sync: 50,
  market_daily_sync: 55,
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
    case "market_daily_sync":
    case "market":
    case "watch_pool_sync":
      return "market_daily_sync";
    case "market_backfill_sync":
    case "market_backfill":
      return "market_backfill_sync";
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
  chainDepth?: number;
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
  if (typeof params.chainDepth === "number" && params.chainDepth >= 0) {
    inputs.chain_depth = String(params.chainDepth);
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
          "User-Agent": "MeowTick-MarketAdmin-Edge",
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
            `/market_industries?industry=eq.${encodeURIComponent(oldIndustry)}`,
            patchBody,
          );
        } else {
          let displayOrder = typeof payload.display_order === "number"
            ? payload.display_order
            : undefined;
          if (displayOrder === undefined) {
            const existing = await db.request<Array<{ display_order: number }>>(
              "GET",
              `/market_industries?select=display_order&order=display_order.desc&limit=1`,
            );
            const maxOrder = existing?.[0]?.display_order ?? -1;
            displayOrder = maxOrder >= 999 ? 0 : maxOrder + 1;
          }
          await db.request(
            "POST",
            "/market_industries?on_conflict=industry",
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
          `/market_etfs?select=code&industry=eq.${encodeURIComponent(industry)}`,
        );
        if ((children?.length ?? 0) > 0) {
          if (!migrateTo || migrateTo === industry) {
            return jsonResponse(
              {
                error: "该行业下仍有 ETF，请先选择迁移目标行业",
                etf_count: children.length,
              },
              409,
            );
          }
          await db.request(
            "PATCH",
            `/market_etfs?industry=eq.${encodeURIComponent(industry)}`,
            {
              industry: migrateTo,
              industry_override: migrateTo,
            },
          );
        }

        await db.request(
          "DELETE",
          `/market_industries?industry=eq.${encodeURIComponent(industry)}`,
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
            `/market_industries?industry=eq.${encodeURIComponent(ordered[idx])}`,
            { display_order: idx },
          );
        }
        return jsonResponse({ ok: true, count: ordered.length });
      }

      case "override_etf_industry": {
        const code = validateCode(payload.code);
        const resetToAuto = payload.reset_to_auto === true;
        const targetIndustry = typeof payload.industry === "string"
          ? payload.industry.trim()
          : "";
        if (!code) {
          return jsonResponse({ error: "无效的 ETF 代码" }, 400);
        }

        const rows = await db.request<Array<{ code: string; auto_industry: string }>>(
          "GET",
          `/market_etfs?select=code,auto_industry&code=eq.${code}&limit=1`,
        );
        const existing = rows?.[0];
        if (!existing) {
          return jsonResponse({ error: `市场中未找到 ETF ${code}` }, 404);
        }

        let effectiveIndustry: string;
        let overrideValue: string | null;
        if (resetToAuto) {
          effectiveIndustry = existing.auto_industry || "其他主题";
          overrideValue = null;
        } else {
          if (!targetIndustry) {
            return jsonResponse({ error: "目标行业不能为空" }, 400);
          }
          effectiveIndustry = targetIndustry;
          overrideValue = targetIndustry;
        }

        // Ensure industry exists in market_industries before updating FK
        await db.request(
          "POST",
          "/market_industries?on_conflict=industry",
          [{ industry: effectiveIndustry }],
          "resolution=ignore-duplicates,return=minimal",
        );

        await db.request(
          "PATCH",
          `/market_etfs?code=eq.${code}`,
          {
            industry: effectiveIndustry,
            industry_override: overrideValue,
            updated_at: new Date().toISOString(),
          },
        );

        const stats = await db.recompute();
        return jsonResponse({
          ok: true,
          code,
          industry: effectiveIndustry,
          industry_override: overrideValue,
          stats,
        });
      }

      case "set_etf_excluded": {
        const code = validateCode(payload.code);
        const excluded = payload.excluded !== false;
        if (!code) {
          return jsonResponse({ error: "无效的 ETF 代码" }, 400);
        }

        await db.request(
          "PATCH",
          `/market_etfs?code=eq.${code}`,
          {
            is_excluded: excluded,
            updated_at: new Date().toISOString(),
          },
        );

        const stats = await db.recompute();
        return jsonResponse({
          ok: true,
          code,
          is_excluded: excluded,
          stats,
        });
      }

      case "enqueue_backfill": {
        const scope = String(payload.scope ?? "").trim();
        const startDate = normalizeStartDate(payload.start_date);
        if (!startDate) {
          return jsonResponse({ error: "请提供有效的起始日期 (YYYY-MM-DD)" }, 400);
        }

        if (scope === "all") {
          const allActive: Array<{
            code: string;
            earliest_trade_date: string | null;
            backfill_start_date: string | null;
          }> = [];
          const pageSize = 1000;
          for (let offset = 0; offset < 10000; offset += pageSize) {
            const page = await db.request<Array<{
              code: string;
              earliest_trade_date: string | null;
              backfill_start_date: string | null;
            }>>(
              "GET",
              `/market_etfs?select=code,earliest_trade_date,backfill_start_date&is_active=eq.true&is_excluded=eq.false&order=market_value.desc,code.asc&limit=${pageSize}&offset=${offset}`,
            );
            if (!page || page.length === 0) break;
            allActive.push(...page);
            if (page.length < pageSize) break;
          }

          if (allActive.length === 0) {
            return jsonResponse({ error: "当前暂无活跃 ETF 可供回补" }, 404);
          }

          const needBackfill = allActive.filter((row) => {
            const earliest = row.earliest_trade_date ? String(row.earliest_trade_date).slice(0, 10) : null;
            return !earliest || earliest > startDate;
          });
          const skippedCount = allActive.length - needBackfill.length;
          const targetCodes = needBackfill.map((row) => row.code);

          if (targetCodes.length === 0) {
            return jsonResponse({
              ok: true,
              backfill_triggered: false,
              task_id: null,
              task_type: "market_backfill_sync",
              task_status: null,
              target_count: 0,
              skipped_count: skippedCount,
              batch_count: 0,
              start_date: startDate,
            });
          }

          const batchSize = MARKET_BACKFILL_BATCH_SIZE;
          const totalBatches = Math.ceil(targetCodes.length / batchSize);
          const taskIds: number[] = [];
          let firstTask: EnqueuedTask | null = null;
          const nowIso = new Date().toISOString();

          for (let i = 0; i < totalBatches; i++) {
            const chunk = targetCodes.slice(i * batchSize, (i + 1) * batchSize);
            const inList = chunk.join(",");
            await db.request(
              "PATCH",
              `/market_etfs?code=in.(${inList})`,
              {
                backfill_start_date: startDate,
                updated_at: nowIso,
              },
            );
            const task = await enqueueCollectorTask(db, {
              taskType: "market_backfill_sync",
              payload: {
                scope: "all",
                codes: chunk,
                start_date: startDate,
                batch_index: i + 1,
                total_batches: totalBatches,
              },
              triggerSource: "edge_function",
              priority: TASK_PRIORITIES.market_backfill_sync,
              dedupeKey: `market_backfill:all:${startDate}:b${i + 1}`,
            });
            if (!firstTask) firstTask = task;
            if (typeof task?.id === "number") {
              taskIds.push(task.id);
            }
          }

          const dispatch = await triggerGitHubWorkflow({
            mode: "run_pending",
            chainDepth: 0,
          });

          if (!dispatch.ok) {
            return jsonResponse(
              {
                error: dispatch.error ?? "任务已写入队列，但触发 GitHub Actions 失败",
                task_id: firstTask?.id ?? null,
                task_type: "market_backfill_sync",
                task_status: firstTask?.status ?? "pending",
                target_count: targetCodes.length,
                skipped_count: skippedCount,
                batch_count: totalBatches,
                start_date: startDate,
              },
              502,
            );
          }

          return jsonResponse({
            ok: true,
            backfill_triggered: true,
            task_id: firstTask?.id ?? null,
            task_type: "market_backfill_sync",
            task_status: firstTask?.status ?? "pending",
            target_count: targetCodes.length,
            skipped_count: skippedCount,
            batch_count: totalBatches,
            start_date: startDate,
          });
        }

        let taskPayload: Record<string, unknown>;
        let dedupeKey: string;
        let targetCodes: string[] = [];

        if (scope === "etf") {
          const code = validateCode(payload.code);
          if (!code) {
            return jsonResponse({ error: "缺少有效的 ETF 代码" }, 400);
          }
          targetCodes = [code];
          taskPayload = {
            scope: "etf",
            codes: [code],
            start_date: startDate,
          };
          dedupeKey = `market_backfill:etf:${code}:${startDate}`;
          await db.request(
            "PATCH",
            `/market_etfs?code=eq.${code}`,
            {
              backfill_start_date: startDate,
              sync_status: "pending_backfill",
              updated_at: new Date().toISOString(),
            },
          );
        } else if (scope === "industry") {
          const industry = String(payload.industry ?? "").trim();
          if (!industry) {
            return jsonResponse({ error: "缺少有效的行业名称" }, 400);
          }
          const etfs = await db.request<Array<{ code: string }>>(
            "GET",
            `/market_etfs?select=code&industry=eq.${encodeURIComponent(industry)}&is_active=eq.true&is_excluded=eq.false&order=market_value.desc`,
          );
          targetCodes = (etfs ?? []).map((e) => e.code);
          if (targetCodes.length === 0) {
            return jsonResponse({ error: `行业「${industry}」下暂无活跃 ETF` }, 404);
          }
          taskPayload = {
            scope: "industry",
            industry,
            codes: targetCodes,
            start_date: startDate,
          };
          dedupeKey = `market_backfill:industry:${industry}:${startDate}`;
          await db.request(
            "PATCH",
            `/market_etfs?industry=eq.${encodeURIComponent(industry)}&is_active=eq.true&is_excluded=eq.false`,
            {
              backfill_start_date: startDate,
              updated_at: new Date().toISOString(),
            },
          );
        } else {
          return jsonResponse({ error: "scope 仅支持 etf、industry 或 all" }, 400);
        }

        const task = await enqueueCollectorTask(db, {
          taskType: "market_backfill_sync",
          payload: taskPayload,
          triggerSource: "edge_function",
          priority: TASK_PRIORITIES.market_backfill_sync,
          dedupeKey,
        });

        const dispatch = await triggerGitHubWorkflow({
          mode: "run_pending",
          chainDepth: 0,
        });

        if (!dispatch.ok) {
          return jsonResponse(
            {
              error: dispatch.error ?? "任务已写入队列，但触发 GitHub Actions 失败",
              task_id: task?.id ?? null,
              task_type: "market_backfill_sync",
              task_status: task?.status ?? "pending",
              target_count: targetCodes.length,
              start_date: startDate,
            },
            502,
          );
        }

        return jsonResponse({
          ok: true,
          backfill_triggered: true,
          task_id: task?.id ?? null,
          task_type: "market_backfill_sync",
          task_status: task?.status ?? "pending",
          target_count: targetCodes.length,
          start_date: startDate,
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
          : ((taskType === "daily_sync" || taskType === "holder_sync" || taskType === "market_daily_sync") && !force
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
