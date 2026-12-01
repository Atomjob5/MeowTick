-- =============================================================================
-- MeowTick (喵票) Collector Runs -> Task Queue Migration (Idempotent)
-- 将 collector_runs 改造为支持入队、领取、心跳、重试与类型拆分的任务表
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Extend public.collector_runs schema & constraints
-- -----------------------------------------------------------------------------

ALTER TABLE public.collector_runs
    DROP CONSTRAINT IF EXISTS collector_runs_status_check;

ALTER TABLE public.collector_runs
    ADD CONSTRAINT collector_runs_status_check
    CHECK (status IN ('pending', 'running', 'ok', 'warning', 'error', 'cancelled'));

ALTER TABLE public.collector_runs
    ALTER COLUMN run_at_cn SET DEFAULT TO_CHAR(NOW() AT TIME ZONE 'Asia/Shanghai', 'YYYY-MM-DD HH24:MI:SS');

ALTER TABLE public.collector_runs
    ADD COLUMN IF NOT EXISTS task_type TEXT NOT NULL DEFAULT 'daily_sync',
    ADD COLUMN IF NOT EXISTS payload_json JSONB NOT NULL DEFAULT '{}'::JSONB,
    ADD COLUMN IF NOT EXISTS trigger_source TEXT NOT NULL DEFAULT 'schedule',
    ADD COLUMN IF NOT EXISTS priority SMALLINT NOT NULL DEFAULT 50,
    ADD COLUMN IF NOT EXISTS dedupe_key TEXT,
    ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ADD COLUMN IF NOT EXISTS scheduled_for TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ADD COLUMN IF NOT EXISTS started_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS finished_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS heartbeat_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS worker_id TEXT,
    ADD COLUMN IF NOT EXISTS attempt_count INTEGER NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS max_attempts INTEGER NOT NULL DEFAULT 3;

-- Backfill legacy rows before adding CHECK constraint on task_type
UPDATE public.collector_runs
SET task_type = CASE mode
    WHEN 'daily' THEN 'daily_sync'
    WHEN 'daily_sync' THEN 'daily_sync'
    WHEN 'backfill_codes' THEN 'etf_sync'
    WHEN 'etf_sync' THEN 'etf_sync'
    WHEN 'holder_sync' THEN 'holder_sync'
    WHEN 'watch_pool_sync' THEN 'watch_pool_sync'
    WHEN 'init' THEN 'full_init'
    WHEN 'full_init' THEN 'full_init'
    WHEN 'deep' THEN 'deep_history_sync'
    WHEN 'deep_history_sync' THEN 'deep_history_sync'
    ELSE 'daily_sync'
END
WHERE task_type IS DISTINCT FROM (
    CASE mode
        WHEN 'daily' THEN 'daily_sync'
        WHEN 'daily_sync' THEN 'daily_sync'
        WHEN 'backfill_codes' THEN 'etf_sync'
        WHEN 'etf_sync' THEN 'etf_sync'
        WHEN 'holder_sync' THEN 'holder_sync'
        WHEN 'watch_pool_sync' THEN 'watch_pool_sync'
        WHEN 'init' THEN 'full_init'
        WHEN 'full_init' THEN 'full_init'
        WHEN 'deep' THEN 'deep_history_sync'
        WHEN 'deep_history_sync' THEN 'deep_history_sync'
        ELSE 'daily_sync'
    END
)
  AND started_at IS NULL
  AND status IN ('ok', 'warning', 'error', 'cancelled');

UPDATE public.collector_runs
SET
    created_at = COALESCE(run_at, created_at),
    scheduled_for = COALESCE(run_at, scheduled_for),
    started_at = run_at,
    finished_at = run_at,
    attempt_count = CASE WHEN attempt_count = 0 THEN 1 ELSE attempt_count END
WHERE started_at IS NULL
  AND status IN ('ok', 'warning', 'error', 'cancelled');

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'collector_runs_task_type_check'
          AND conrelid = 'public.collector_runs'::regclass
    ) THEN
        ALTER TABLE public.collector_runs
            ADD CONSTRAINT collector_runs_task_type_check
            CHECK (task_type IN (
                'daily_sync',
                'holder_sync',
                'etf_sync',
                'watch_pool_sync',
                'full_init',
                'deep_history_sync'
            ));
    END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 2. Partial & Queue Indexes
-- -----------------------------------------------------------------------------

CREATE INDEX IF NOT EXISTS idx_collector_runs_pending_queue
    ON public.collector_runs (priority ASC, scheduled_for ASC, id ASC)
    WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_collector_runs_running_heartbeat
    ON public.collector_runs (heartbeat_at ASC, started_at ASC)
    WHERE status = 'running';

CREATE UNIQUE INDEX IF NOT EXISTS ux_collector_runs_active_dedupe_key
    ON public.collector_runs (dedupe_key)
    WHERE status IN ('pending', 'running') AND dedupe_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_collector_runs_task_type_created
    ON public.collector_runs (task_type, created_at DESC);

-- -----------------------------------------------------------------------------
-- 3. Task Queue RPCs (Strictly restricted to service_role)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.enqueue_collector_task(
    p_task_type TEXT,
    p_payload JSONB DEFAULT '{}'::JSONB,
    p_trigger_source TEXT DEFAULT 'schedule',
    p_priority SMALLINT DEFAULT 50,
    p_dedupe_key TEXT DEFAULT NULL,
    p_max_attempts INTEGER DEFAULT 3,
    p_scheduled_for TIMESTAMPTZ DEFAULT NOW()
)
RETURNS public.collector_runs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_row public.collector_runs;
    v_now TIMESTAMPTZ := NOW();
    v_now_cn TEXT := TO_CHAR(v_now AT TIME ZONE 'Asia/Shanghai', 'YYYY-MM-DD HH24:MI:SS');
    v_is_manual BOOLEAN := (p_trigger_source IN ('edge_function', 'workflow_dispatch', 'manual'));
    v_eff_scheduled TIMESTAMPTZ := COALESCE(p_scheduled_for, v_now);
BEGIN
    IF p_dedupe_key IS NOT NULL THEN
        SELECT * INTO v_row
        FROM public.collector_runs
        WHERE dedupe_key = p_dedupe_key
          AND status IN ('pending', 'running')
        ORDER BY id ASC
        LIMIT 1;

        IF FOUND THEN
            IF v_is_manual AND v_row.status = 'pending' AND v_row.scheduled_for > v_now THEN
                UPDATE public.collector_runs
                SET scheduled_for = LEAST(scheduled_for, v_now),
                    priority = LEAST(priority, COALESCE(p_priority, priority))
                WHERE id = v_row.id
                RETURNING * INTO v_row;
            END IF;
            RETURN v_row;
        END IF;
    END IF;

    BEGIN
        INSERT INTO public.collector_runs (
            run_at,
            run_at_cn,
            mode,
            task_type,
            status,
            payload_json,
            trigger_source,
            priority,
            dedupe_key,
            created_at,
            scheduled_for,
            attempt_count,
            max_attempts
        )
        VALUES (
            v_now,
            v_now_cn,
            p_task_type,
            p_task_type,
            'pending',
            COALESCE(p_payload, '{}'::JSONB),
            COALESCE(NULLIF(p_trigger_source, ''), 'schedule'),
            COALESCE(p_priority, 50),
            p_dedupe_key,
            v_now,
            v_eff_scheduled,
            0,
            GREATEST(1, COALESCE(p_max_attempts, 3))
        )
        RETURNING * INTO v_row;
        RETURN v_row;
    EXCEPTION WHEN unique_violation THEN
        IF p_dedupe_key IS NOT NULL THEN
            SELECT * INTO v_row
            FROM public.collector_runs
            WHERE dedupe_key = p_dedupe_key
              AND status IN ('pending', 'running')
            ORDER BY id ASC
            LIMIT 1;

            IF FOUND THEN
                IF v_is_manual AND v_row.status = 'pending' AND v_row.scheduled_for > v_now THEN
                    UPDATE public.collector_runs
                    SET scheduled_for = LEAST(scheduled_for, v_now),
                        priority = LEAST(priority, COALESCE(p_priority, priority))
                    WHERE id = v_row.id
                    RETURNING * INTO v_row;
                END IF;
                RETURN v_row;
            END IF;
        END IF;
        RAISE;
    END;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_next_collector_task(
    p_worker_id TEXT,
    p_task_types TEXT[] DEFAULT NULL,
    p_stale_minutes INTEGER DEFAULT 35
)
RETURNS SETOF public.collector_runs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_now_cn TEXT := TO_CHAR(v_now AT TIME ZONE 'Asia/Shanghai', 'YYYY-MM-DD HH24:MI:SS');
    v_cutoff TIMESTAMPTZ := v_now - make_interval(mins => GREATEST(1, COALESCE(p_stale_minutes, 35)));
BEGIN
    -- Recover stale running tasks whose worker died without completing
    UPDATE public.collector_runs AS stale
    SET
        status = CASE WHEN stale.attempt_count < stale.max_attempts THEN 'pending' ELSE 'error' END,
        scheduled_for = CASE WHEN stale.attempt_count < stale.max_attempts THEN v_now ELSE stale.scheduled_for END,
        worker_id = NULL,
        heartbeat_at = NULL,
        finished_at = CASE WHEN stale.attempt_count < stale.max_attempts THEN NULL ELSE v_now END,
        warnings_json = CASE
            WHEN stale.attempt_count < stale.max_attempts
                THEN COALESCE(stale.warnings_json, '[]'::JSONB) || jsonb_build_array('任务执行超时未心跳，已自动重新入队')
            ELSE stale.warnings_json
        END,
        errors_json = CASE
            WHEN stale.attempt_count >= stale.max_attempts
                THEN COALESCE(stale.errors_json, '[]'::JSONB) || jsonb_build_array('任务执行超时且达到最大重试次数')
            ELSE stale.errors_json
        END
    WHERE stale.status = 'running'
      AND COALESCE(stale.heartbeat_at, stale.started_at, stale.run_at) < v_cutoff;

    RETURN QUERY
    WITH picked AS (
        SELECT id
        FROM public.collector_runs
        WHERE status = 'pending'
          AND scheduled_for <= v_now
          AND (p_task_types IS NULL OR task_type = ANY(p_task_types))
        ORDER BY priority ASC, scheduled_for ASC, id ASC
        LIMIT 1
        FOR UPDATE SKIP LOCKED
    )
    UPDATE public.collector_runs AS c
    SET
        status = 'running',
        worker_id = p_worker_id,
        started_at = v_now,
        heartbeat_at = v_now,
        run_at = v_now,
        run_at_cn = v_now_cn,
        attempt_count = c.attempt_count + 1
    FROM picked
    WHERE c.id = picked.id
    RETURNING c.*;
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_collector_task(
    p_task_id BIGINT,
    p_status TEXT,
    p_trade_date DATE DEFAULT NULL,
    p_is_new_trading_day BOOLEAN DEFAULT FALSE,
    p_num_nt_etfs INTEGER DEFAULT NULL,
    p_num_industries INTEGER DEFAULT NULL,
    p_report_rescan BOOLEAN DEFAULT FALSE,
    p_duration_sec DOUBLE PRECISION DEFAULT NULL,
    p_warnings JSONB DEFAULT '[]'::JSONB,
    p_errors JSONB DEFAULT '[]'::JSONB,
    p_stats JSONB DEFAULT '{}'::JSONB,
    p_retry_delay_sec INTEGER DEFAULT NULL
)
RETURNS SETOF public.collector_runs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_now_cn TEXT := TO_CHAR(v_now AT TIME ZONE 'Asia/Shanghai', 'YYYY-MM-DD HH24:MI:SS');
    v_is_retry BOOLEAN := (p_status = 'pending');
BEGIN
    IF p_status NOT IN ('pending', 'ok', 'warning', 'error', 'cancelled') THEN
        RAISE EXCEPTION 'Invalid completion status: %', p_status;
    END IF;

    RETURN QUERY
    UPDATE public.collector_runs AS c
    SET
        status = p_status,
        trade_date = COALESCE(p_trade_date, c.trade_date),
        is_new_trading_day = COALESCE(p_is_new_trading_day, FALSE),
        num_nt_etfs = COALESCE(p_num_nt_etfs, c.num_nt_etfs),
        num_industries = COALESCE(p_num_industries, c.num_industries),
        report_rescan = COALESCE(p_report_rescan, FALSE),
        duration_sec = p_duration_sec,
        warnings_json = COALESCE(p_warnings, '[]'::JSONB),
        errors_json = COALESCE(p_errors, '[]'::JSONB),
        stats_json = COALESCE(p_stats, '{}'::JSONB),
        run_at = v_now,
        run_at_cn = v_now_cn,
        heartbeat_at = CASE WHEN v_is_retry THEN NULL ELSE v_now END,
        scheduled_for = CASE
            WHEN v_is_retry THEN v_now + make_interval(secs => GREATEST(0, COALESCE(p_retry_delay_sec, 600)))
            ELSE c.scheduled_for
        END,
        finished_at = CASE WHEN v_is_retry THEN NULL ELSE v_now END
    WHERE c.id = p_task_id
    RETURNING c.*;
END;
$$;

CREATE OR REPLACE FUNCTION public.heartbeat_collector_task(
    p_task_id BIGINT,
    p_worker_id TEXT DEFAULT NULL,
    p_stats JSONB DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    UPDATE public.collector_runs
    SET
        heartbeat_at = NOW(),
        stats_json = COALESCE(p_stats, stats_json)
    WHERE id = p_task_id
      AND status = 'running'
      AND (p_worker_id IS NULL OR worker_id = p_worker_id);
END;
$$;

REVOKE ALL ON FUNCTION public.enqueue_collector_task(TEXT, JSONB, TEXT, SMALLINT, TEXT, INTEGER, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.enqueue_collector_task(TEXT, JSONB, TEXT, SMALLINT, TEXT, INTEGER, TIMESTAMPTZ) TO service_role;

REVOKE ALL ON FUNCTION public.claim_next_collector_task(TEXT, TEXT[], INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_next_collector_task(TEXT, TEXT[], INTEGER) TO service_role;

REVOKE ALL ON FUNCTION public.complete_collector_task(BIGINT, TEXT, DATE, BOOLEAN, INTEGER, INTEGER, BOOLEAN, DOUBLE PRECISION, JSONB, JSONB, JSONB, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_collector_task(BIGINT, TEXT, DATE, BOOLEAN, INTEGER, INTEGER, BOOLEAN, DOUBLE PRECISION, JSONB, JSONB, JSONB, INTEGER) TO service_role;

REVOKE ALL ON FUNCTION public.heartbeat_collector_task(BIGINT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.heartbeat_collector_task(BIGINT, TEXT, JSONB) TO service_role;

-- -----------------------------------------------------------------------------
-- 4. Update public.get_radar_snapshot() to include task metadata fields
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_radar_snapshot()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
SELECT jsonb_build_object(
    'meta', (
        SELECT to_jsonb(m)
        FROM public.radar_meta AS m
        WHERE m.id = 1
        LIMIT 1
    ),
    'industries', COALESCE((
        SELECT jsonb_agg(to_jsonb(i) ORDER BY i.nt_value DESC, i.nt_amount DESC)
        FROM public.industries AS i
    ), '[]'::JSONB),
    'etf_briefs', COALESCE((
        SELECT jsonb_agg(
            (to_jsonb(e) - 'all_holders_json')
            ORDER BY e.nt_value DESC NULLS LAST, e.nt_amount DESC
        )
        FROM public.etfs AS e
    ), '[]'::JSONB),
    'recent_runs_16', COALESCE((
        SELECT jsonb_agg(
            to_jsonb(r)
            ORDER BY COALESCE(r.started_at, r.created_at, r.run_at) DESC, r.id DESC
        )
        FROM (
            SELECT
                id,
                run_at,
                run_at_cn,
                mode,
                task_type,
                trigger_source,
                payload_json,
                attempt_count,
                max_attempts,
                created_at,
                started_at,
                finished_at,
                status,
                trade_date,
                is_new_trading_day,
                num_nt_etfs,
                num_industries,
                report_rescan,
                duration_sec,
                warnings_json,
                errors_json,
                stats_json
            FROM public.collector_runs
            ORDER BY COALESCE(started_at, created_at, run_at) DESC, id DESC
            LIMIT 16
        ) AS r
    ), '[]'::JSONB)
);
$$;
