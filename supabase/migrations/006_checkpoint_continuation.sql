-- =============================================================================
-- MeowTick — Support checkpoint continuation in complete_collector_task
-- Allows multi-batch long tasks (e.g. full-market historical backfill) to hand
-- off to the next runner round without consuming error retry attempts.
-- =============================================================================

DROP FUNCTION IF EXISTS public.complete_collector_task(
    BIGINT,
    TEXT,
    DATE,
    BOOLEAN,
    INTEGER,
    INTEGER,
    BOOLEAN,
    DOUBLE PRECISION,
    JSONB,
    JSONB,
    JSONB,
    INTEGER
);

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
    p_retry_delay_sec INTEGER DEFAULT NULL,
    p_is_checkpoint BOOLEAN DEFAULT FALSE
)
RETURNS SETOF public.collector_runs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_now TIMESTAMPTZ := NOW();
    v_now_cn TEXT := TO_CHAR(v_now AT TIME ZONE 'Asia/Shanghai', 'YYYY-MM-DD HH24:MI:SS');
    v_is_requeue BOOLEAN := (p_status = 'pending');
    v_is_checkpoint BOOLEAN := (p_status = 'pending' AND COALESCE(p_is_checkpoint, FALSE));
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
        attempt_count = CASE
            WHEN v_is_checkpoint THEN 0
            ELSE c.attempt_count
        END,
        heartbeat_at = CASE WHEN v_is_requeue THEN NULL ELSE v_now END,
        scheduled_for = CASE
            WHEN v_is_checkpoint THEN v_now
            WHEN v_is_requeue THEN v_now + make_interval(secs => GREATEST(0, COALESCE(p_retry_delay_sec, 600)))
            ELSE c.scheduled_for
        END,
        finished_at = CASE WHEN v_is_requeue THEN NULL ELSE v_now END
    WHERE c.id = p_task_id
    RETURNING c.*;
END;
$$;

REVOKE ALL ON FUNCTION public.complete_collector_task(
    BIGINT, TEXT, DATE, BOOLEAN, INTEGER, INTEGER, BOOLEAN, DOUBLE PRECISION, JSONB, JSONB, JSONB, INTEGER, BOOLEAN
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.complete_collector_task(
    BIGINT, TEXT, DATE, BOOLEAN, INTEGER, INTEGER, BOOLEAN, DOUBLE PRECISION, JSONB, JSONB, JSONB, INTEGER, BOOLEAN
) TO service_role;
