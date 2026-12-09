-- =============================================================================
-- MeowTick (喵票) v5 ETF Market (ETF 市场) Schema, RLS & Aggregate RPCs
-- Replaces legacy Watch Pool (watch_*) with automated full-market ETF tracking
-- (excluding money-market & bond ETFs), with manual industry override, exclusion,
-- and on-demand history backfill support.
-- Shares only objective market facts in public.etf_daily_series.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Drop legacy Watch Pool RPCs and Tables
-- -----------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.get_watch_snapshot();
DROP FUNCTION IF EXISTS public.recompute_watch_aggregates();
DROP TABLE IF EXISTS public.watch_industry_daily_trends CASCADE;
DROP TABLE IF EXISTS public.watch_etfs CASCADE;
DROP TABLE IF EXISTS public.watch_industries CASCADE;

-- -----------------------------------------------------------------------------
-- 2. Tables (public schema)
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.market_industries (
    industry TEXT PRIMARY KEY,
    id SERIAL UNIQUE,
    display_order INTEGER NOT NULL DEFAULT 999,
    icon_symbol TEXT,
    tint_hex TEXT,
    num_etfs INTEGER NOT NULL DEFAULT 0,
    daily_members INTEGER NOT NULL DEFAULT 0,
    market_value DOUBLE PRECISION NOT NULL DEFAULT 0,
    share_ratio DOUBLE PRECISION NOT NULL DEFAULT 0,
    total_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    delta_share_1d DOUBLE PRECISION,
    delta_share_1d_pct DOUBLE PRECISION,
    est_net_flow_1d DOUBLE PRECISION,
    delta_share_5d_pct DOUBLE PRECISION,
    sparkline_10d DOUBLE PRECISION[] NOT NULL DEFAULT '{}'::DOUBLE PRECISION[],
    earliest_trade_date DATE,
    is_anomaly BOOLEAN NOT NULL DEFAULT FALSE,
    anomaly_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.market_etfs (
    code TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    exchange TEXT NOT NULL CHECK (exchange IN ('sh', 'sz')),
    auto_industry TEXT NOT NULL DEFAULT '其他主题',
    industry_override TEXT REFERENCES public.market_industries(industry)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    industry TEXT NOT NULL REFERENCES public.market_industries(industry)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    index_name TEXT NOT NULL DEFAULT '',
    close DOUBLE PRECISION,
    total_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    market_value DOUBLE PRECISION NOT NULL DEFAULT 0,
    delta_share_1d DOUBLE PRECISION,
    delta_share_1d_pct DOUBLE PRECISION,
    est_net_flow_1d DOUBLE PRECISION,
    delta_share_5d_pct DOUBLE PRECISION,
    delta_share_20d_pct DOUBLE PRECISION,
    sparkline_10d DOUBLE PRECISION[] NOT NULL DEFAULT '{}'::DOUBLE PRECISION[],
    is_anomaly BOOLEAN NOT NULL DEFAULT FALSE,
    anomaly_tags TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    is_excluded BOOLEAN NOT NULL DEFAULT FALSE,
    last_seen_date DATE,
    earliest_trade_date DATE,
    backfill_start_date DATE,
    sync_status TEXT NOT NULL DEFAULT 'synced'
        CHECK (sync_status IN ('synced', 'pending_backfill', 'error')),
    sync_error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_market_etfs_industry
    ON public.market_etfs (industry);

CREATE INDEX IF NOT EXISTS idx_market_etfs_active_mv
    ON public.market_etfs (market_value DESC)
    WHERE is_active = TRUE AND is_excluded = FALSE;

CREATE INDEX IF NOT EXISTS idx_market_etfs_excluded
    ON public.market_etfs (updated_at DESC)
    WHERE is_excluded = TRUE;

CREATE TABLE IF NOT EXISTS public.market_industry_daily_trends (
    industry TEXT NOT NULL REFERENCES public.market_industries(industry)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    trade_date DATE NOT NULL,
    total_share DOUBLE PRECISION,
    num_etfs INTEGER NOT NULL DEFAULT 0,
    daily_members INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (industry, trade_date)
);

CREATE INDEX IF NOT EXISTS idx_market_industry_daily_trends_date
    ON public.market_industry_daily_trends (trade_date DESC);

-- -----------------------------------------------------------------------------
-- 3. Migrate collector_runs task_type constraint for ETF Market tasks
-- -----------------------------------------------------------------------------

ALTER TABLE public.collector_runs
    DROP CONSTRAINT IF EXISTS collector_runs_task_type_check;

UPDATE public.collector_runs
SET task_type = 'market_daily_sync'
WHERE task_type = 'watch_pool_sync';

ALTER TABLE public.collector_runs
    ADD CONSTRAINT collector_runs_task_type_check
    CHECK (task_type IN (
        'daily_sync',
        'holder_sync',
        'etf_sync',
        'market_daily_sync',
        'market_backfill_sync',
        'full_init',
        'deep_history_sync'
    ));

-- -----------------------------------------------------------------------------
-- 4. Row Level Security (Read-only for anon & authenticated; service_role writes)
-- -----------------------------------------------------------------------------

ALTER TABLE public.market_industries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.market_etfs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.market_industry_daily_trends ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS market_industries_public_read ON public.market_industries;
CREATE POLICY market_industries_public_read
    ON public.market_industries FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS market_etfs_public_read ON public.market_etfs;
CREATE POLICY market_etfs_public_read
    ON public.market_etfs FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS market_industry_daily_trends_public_read ON public.market_industry_daily_trends;
CREATE POLICY market_industry_daily_trends_public_read
    ON public.market_industry_daily_trends FOR SELECT TO anon, authenticated USING (true);

-- -----------------------------------------------------------------------------
-- 5. Read-only Snapshot RPC for iOS ETF Market Mode
--    Returns compact ETF rows (omitting per-ETF sparkline_10d to keep payload
--    lightweight for ~950 active ETFs) and full industry summaries.
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_market_snapshot()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
WITH active_etfs AS (
    SELECT *
    FROM public.market_etfs
    WHERE is_active = TRUE AND is_excluded = FALSE
),
market_dates AS (
    SELECT DISTINCT s.trade_date
    FROM public.etf_daily_series AS s
    INNER JOIN active_etfs AS m ON m.code = s.code
    WHERE s.total_share IS NOT NULL
    ORDER BY s.trade_date DESC
    LIMIT 2
),
fallback_date AS (
    SELECT trade_date, prev_trade_date
    FROM public.radar_meta
    WHERE id = 1
    LIMIT 1
)
SELECT jsonb_build_object(
    'meta', jsonb_build_object(
        'trade_date', COALESCE(
            (SELECT MAX(trade_date)::TEXT FROM market_dates),
            (SELECT trade_date::TEXT FROM fallback_date),
            ''
        ),
        'prev_trade_date', COALESCE(
            (SELECT MIN(trade_date)::TEXT FROM market_dates HAVING COUNT(*) >= 2),
            (SELECT prev_trade_date::TEXT FROM fallback_date)
        ),
        'num_etfs', (SELECT COUNT(*)::INTEGER FROM active_etfs),
        'num_industries', (SELECT COUNT(*)::INTEGER FROM public.market_industries WHERE num_etfs > 0),
        'excluded_count', (SELECT COUNT(*)::INTEGER FROM public.market_etfs WHERE is_excluded = TRUE),
        'total_market_value', COALESCE((SELECT SUM(market_value) FROM active_etfs), 0)::DOUBLE PRECISION,
        'net_flow_1d_yuan', COALESCE((SELECT SUM(COALESCE(est_net_flow_1d, 0)) FROM active_etfs), 0)::DOUBLE PRECISION,
        'anomaly_industry_count', (SELECT COUNT(*)::INTEGER FROM public.market_industries WHERE is_anomaly = TRUE AND num_etfs > 0),
        'generated_at_iso', NOW()::TEXT
    ),
    'industries', COALESCE((
        SELECT jsonb_agg(
            to_jsonb(i)
            ORDER BY i.display_order ASC, i.market_value DESC, i.id ASC
        )
        FROM public.market_industries AS i
    ), '[]'::JSONB),
    'etfs', COALESCE((
        SELECT jsonb_agg(
            jsonb_build_object(
                'code', e.code,
                'name', e.name,
                'exchange', e.exchange,
                'industry', e.industry,
                'auto_industry', e.auto_industry,
                'industry_override', e.industry_override,
                'index_name', e.index_name,
                'close', e.close,
                'total_share', e.total_share,
                'market_value', e.market_value,
                'delta_share_1d', e.delta_share_1d,
                'delta_share_1d_pct', e.delta_share_1d_pct,
                'est_net_flow_1d', e.est_net_flow_1d,
                'delta_share_5d_pct', e.delta_share_5d_pct,
                'delta_share_20d_pct', e.delta_share_20d_pct,
                'is_anomaly', e.is_anomaly,
                'anomaly_tags', e.anomaly_tags,
                'is_active', e.is_active,
                'is_excluded', e.is_excluded,
                'earliest_trade_date', e.earliest_trade_date,
                'backfill_start_date', e.backfill_start_date,
                'sync_status', e.sync_status,
                'sync_error', e.sync_error
            )
            ORDER BY e.market_value DESC, e.code ASC
        )
        FROM active_etfs AS e
    ), '[]'::JSONB)
);
$$;

-- -----------------------------------------------------------------------------
-- 6. Server-side Aggregate Recompute RPC (service_role ONLY)
--    Only active, non-excluded ETFs contribute to industry totals & trends.
--    Per-ETF delta_share_1d requires both T and T-1 share points (naturally
--    preventing newly listed ETFs from distorting industry 1-day flow).
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.recompute_market_aggregates()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_total_mv DOUBLE PRECISION := 0;
    v_etf_count INTEGER := 0;
    v_ind_count INTEGER := 0;
BEGIN
    -- 6.1 Recompute per-ETF metrics from shared public.etf_daily_series
    WITH share_ranked AS (
        SELECT
            s.code,
            s.trade_date,
            s.total_share,
            s.close_price,
            ROW_NUMBER() OVER (PARTITION BY s.code ORDER BY s.trade_date DESC) AS rn
        FROM public.etf_daily_series AS s
        INNER JOIN public.market_etfs AS m ON m.code = s.code
        WHERE s.total_share IS NOT NULL
    ),
    earliest_dates AS (
        SELECT
            s.code,
            MIN(s.trade_date) AS earliest_trade_date
        FROM public.etf_daily_series AS s
        INNER JOIN public.market_etfs AS m ON m.code = s.code
        WHERE s.total_share IS NOT NULL OR s.close_price IS NOT NULL
        GROUP BY s.code
    ),
    latest_close_ranked AS (
        SELECT
            s.code,
            s.close_price,
            ROW_NUMBER() OVER (PARTITION BY s.code ORDER BY s.trade_date DESC) AS rn
        FROM public.etf_daily_series AS s
        INNER JOIN public.market_etfs AS m ON m.code = s.code
        WHERE s.close_price IS NOT NULL
    ),
    etf_stats AS (
        SELECT
            m.code,
            COALESCE(MAX(CASE WHEN sr.rn = 1 THEN sr.close_price END), MAX(lc.close_price)) AS eff_close,
            MAX(CASE WHEN sr.rn = 1 THEN sr.total_share END) AS sh_curr,
            MAX(CASE WHEN sr.rn = 2 THEN sr.total_share END) AS sh_prev,
            MAX(CASE WHEN sr.rn = 6 THEN sr.total_share END) AS sh_5d,
            MAX(CASE WHEN sr.rn = 21 THEN sr.total_share END) AS sh_20d,
            MAX(ed.earliest_trade_date) AS earliest_td,
            COALESCE((
                SELECT ARRAY_AGG(sub.total_share ORDER BY sub.trade_date ASC)
                FROM (
                    SELECT sr2.trade_date, sr2.total_share
                    FROM share_ranked AS sr2
                    WHERE sr2.code = m.code AND sr2.rn <= 10
                ) AS sub
            ), '{}'::DOUBLE PRECISION[]) AS spark10,
            (MAX(ed.earliest_trade_date) IS NOT NULL) AS has_any_series
        FROM public.market_etfs AS m
        LEFT JOIN share_ranked AS sr ON sr.code = m.code AND sr.rn <= 21
        LEFT JOIN latest_close_ranked AS lc ON lc.code = m.code AND lc.rn = 1
        LEFT JOIN earliest_dates AS ed ON ed.code = m.code
        GROUP BY m.code
    ),
    etf_calc AS (
        SELECT
            es.code,
            es.eff_close,
            COALESCE(es.sh_curr, 0)::DOUBLE PRECISION AS total_share,
            COALESCE(es.sh_curr * es.eff_close, 0)::DOUBLE PRECISION AS market_value,
            CASE
                WHEN es.sh_curr IS NOT NULL AND es.sh_prev IS NOT NULL
                    THEN ROUND((es.sh_curr - es.sh_prev)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d1,
            CASE
                WHEN es.sh_curr IS NOT NULL AND es.sh_prev IS NOT NULL AND es.sh_prev > 0
                    THEN ROUND(((es.sh_curr - es.sh_prev) / es.sh_prev * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d1_pct,
            CASE
                WHEN es.sh_curr IS NOT NULL AND es.sh_prev IS NOT NULL AND es.eff_close IS NOT NULL
                    THEN ROUND(((es.sh_curr - es.sh_prev) * es.eff_close)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS flow1d,
            CASE
                WHEN es.sh_curr IS NOT NULL AND es.sh_5d IS NOT NULL AND es.sh_5d > 0
                    THEN ROUND(((es.sh_curr - es.sh_5d) / es.sh_5d * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d5_pct,
            CASE
                WHEN es.sh_curr IS NOT NULL AND es.sh_20d IS NOT NULL AND es.sh_20d > 0
                    THEN ROUND(((es.sh_curr - es.sh_20d) / es.sh_20d * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d20_pct,
            es.sh_prev,
            es.earliest_td,
            es.spark10,
            es.has_any_series
        FROM etf_stats AS es
    ),
    etf_flagged AS (
        SELECT
            ec.*,
            ARRAY_REMOVE(ARRAY[
                CASE WHEN ec.d1_pct IS NOT NULL AND ABS(ec.d1_pct) >= 3.0 AND COALESCE(ec.sh_prev, 0) >= 1e8 THEN 'share_spike_1d' END,
                CASE WHEN ec.flow1d IS NOT NULL AND ABS(ec.flow1d) >= 1e8 THEN 'flow_1d_high' END,
                CASE WHEN ec.d5_pct IS NOT NULL AND ABS(ec.d5_pct) >= 8.0 THEN 'trend_5d_surge' END
            ], NULL) AS tags
        FROM etf_calc AS ec
    )
    UPDATE public.market_etfs AS m
    SET
        close = COALESCE(ef.eff_close, m.close),
        total_share = CASE WHEN ef.has_any_series THEN ef.total_share ELSE m.total_share END,
        market_value = CASE WHEN ef.has_any_series THEN ef.market_value ELSE m.market_value END,
        delta_share_1d = ef.d1,
        delta_share_1d_pct = ef.d1_pct,
        est_net_flow_1d = ef.flow1d,
        delta_share_5d_pct = ef.d5_pct,
        delta_share_20d_pct = ef.d20_pct,
        earliest_trade_date = COALESCE(ef.earliest_td, m.earliest_trade_date),
        sparkline_10d = ef.spark10,
        anomaly_tags = ef.tags,
        is_anomaly = (COALESCE(array_length(ef.tags, 1), 0) > 0),
        sync_status = CASE WHEN ef.has_any_series THEN 'synced' ELSE m.sync_status END,
        sync_error = CASE WHEN ef.has_any_series THEN NULL ELSE m.sync_error END,
        updated_at = NOW()
    FROM etf_flagged AS ef
    WHERE m.code = ef.code;

    -- 6.2 Rebuild market_industry_daily_trends (active & non-excluded, MIN_DAILY_POINTS >= 5)
    DELETE FROM public.market_industry_daily_trends WHERE TRUE;

    WITH active_etfs AS (
        SELECT code, industry
        FROM public.market_etfs
        WHERE is_active = TRUE AND is_excluded = FALSE
    ),
    code_counts AS (
        SELECT
            a.code,
            a.industry,
            COUNT(*) AS pt_cnt
        FROM active_etfs AS a
        INNER JOIN public.etf_daily_series AS s ON s.code = a.code
        WHERE s.total_share IS NOT NULL
        GROUP BY a.code, a.industry
    ),
    ind_member_counts AS (
        SELECT
            a.industry,
            COUNT(DISTINCT a.code)::INTEGER AS num_etfs,
            COUNT(DISTINCT CASE WHEN COALESCE(cc.pt_cnt, 0) >= 5 THEN a.code END)::INTEGER AS daily_members
        FROM active_etfs AS a
        LEFT JOIN code_counts AS cc ON cc.code = a.code
        GROUP BY a.industry
    )
    INSERT INTO public.market_industry_daily_trends (industry, trade_date, total_share, num_etfs, daily_members)
    SELECT
        cc.industry,
        s.trade_date,
        ROUND(SUM(s.total_share))::DOUBLE PRECISION AS total_share,
        imc.num_etfs,
        imc.daily_members
    FROM code_counts AS cc
    INNER JOIN ind_member_counts AS imc ON imc.industry = cc.industry
    INNER JOIN public.etf_daily_series AS s ON s.code = cc.code
    WHERE cc.pt_cnt >= 5 AND s.total_share IS NOT NULL
    GROUP BY cc.industry, s.trade_date, imc.num_etfs, imc.daily_members;

    -- 6.3 Recompute market_industries aggregates (active & non-excluded only)
    SELECT COALESCE(SUM(market_value), 0)
    INTO v_total_mv
    FROM public.market_etfs
    WHERE is_active = TRUE AND is_excluded = FALSE;

    WITH trend_ranked AS (
        SELECT
            t.industry,
            t.trade_date,
            t.total_share,
            t.daily_members,
            ROW_NUMBER() OVER (PARTITION BY t.industry ORDER BY t.trade_date DESC) AS rn
        FROM public.market_industry_daily_trends AS t
        WHERE t.total_share IS NOT NULL
    ),
    ind_earliest AS (
        SELECT
            t.industry,
            MIN(t.trade_date) AS earliest_td
        FROM public.market_industry_daily_trends AS t
        GROUP BY t.industry
    ),
    ind_ts_agg AS (
        SELECT
            tr.industry,
            MAX(tr.daily_members)::INTEGER AS daily_members,
            MAX(CASE WHEN tr.rn = 1 THEN tr.total_share END) AS ts_1,
            MAX(CASE WHEN tr.rn = 2 THEN tr.total_share END) AS ts_2,
            MAX(CASE WHEN tr.rn = 6 THEN tr.total_share END) AS ts_6,
            COALESCE((
                SELECT ARRAY_AGG(sub.total_share ORDER BY sub.trade_date ASC)
                FROM (
                    SELECT tr2.trade_date, tr2.total_share
                    FROM trend_ranked AS tr2
                    WHERE tr2.industry = tr.industry AND tr2.rn <= 10
                ) AS sub
            ), '{}'::DOUBLE PRECISION[]) AS spark10
        FROM trend_ranked AS tr
        WHERE tr.rn <= 10
        GROUP BY tr.industry
    ),
    ind_etf_agg AS (
        SELECT
            mi.industry,
            COUNT(me.code)::INTEGER AS num_etfs,
            COALESCE(SUM(me.market_value), 0)::DOUBLE PRECISION AS market_value,
            COALESCE(SUM(me.total_share), 0)::DOUBLE PRECISION AS total_share,
            CASE
                WHEN COUNT(me.delta_share_1d) > 0
                    THEN ROUND(SUM(COALESCE(me.delta_share_1d, 0))::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d1,
            CASE
                WHEN COUNT(me.delta_share_1d) > 0
                    THEN SUM(CASE WHEN me.delta_share_1d IS NOT NULL THEN me.total_share - me.delta_share_1d ELSE 0 END)::DOUBLE PRECISION
                ELSE NULL
            END AS prev_share_same_cohort,
            CASE
                WHEN COUNT(me.est_net_flow_1d) > 0
                    THEN ROUND(SUM(COALESCE(me.est_net_flow_1d, 0))::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS flow1d,
            BOOL_OR(me.is_anomaly) AS has_anom_etf,
            (
                SELECT me2.name
                FROM public.market_etfs AS me2
                WHERE me2.industry = mi.industry
                  AND me2.is_active = TRUE
                  AND me2.is_excluded = FALSE
                  AND me2.is_anomaly = TRUE
                ORDER BY ABS(COALESCE(me2.est_net_flow_1d, 0)) DESC, ABS(COALESCE(me2.delta_share_1d_pct, 0)) DESC NULLS LAST
                LIMIT 1
            ) AS top_anom_name,
            (
                SELECT me2.est_net_flow_1d
                FROM public.market_etfs AS me2
                WHERE me2.industry = mi.industry
                  AND me2.is_active = TRUE
                  AND me2.is_excluded = FALSE
                  AND me2.is_anomaly = TRUE
                ORDER BY ABS(COALESCE(me2.est_net_flow_1d, 0)) DESC, ABS(COALESCE(me2.delta_share_1d_pct, 0)) DESC NULLS LAST
                LIMIT 1
            ) AS top_anom_flow
        FROM public.market_industries AS mi
        LEFT JOIN public.market_etfs AS me
            ON me.industry = mi.industry
           AND me.is_active = TRUE
           AND me.is_excluded = FALSE
        GROUP BY mi.industry
    ),
    ind_final AS (
        SELECT
            ea.industry,
            ea.num_etfs,
            COALESCE(ta.daily_members, 0) AS daily_members,
            ea.market_value,
            CASE
                WHEN v_total_mv > 0
                    THEN ROUND((ea.market_value / v_total_mv * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE 0
            END AS share_ratio,
            ea.total_share,
            ea.d1,
            CASE
                WHEN ea.d1 IS NOT NULL AND ea.prev_share_same_cohort IS NOT NULL AND ea.prev_share_same_cohort > 0
                    THEN ROUND((ea.d1 / ea.prev_share_same_cohort * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                WHEN ea.d1 IS NOT NULL AND ta.ts_1 IS NOT NULL AND ta.ts_2 IS NOT NULL AND ta.ts_2 > 0
                    THEN ROUND(((ta.ts_1 - ta.ts_2) / ta.ts_2 * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d1_pct,
            ea.flow1d,
            CASE
                WHEN ta.ts_1 IS NOT NULL AND ta.ts_6 IS NOT NULL AND ta.ts_6 > 0
                    THEN ROUND(((ta.ts_1 - ta.ts_6) / ta.ts_6 * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
                ELSE NULL
            END AS d5_pct,
            CASE
                WHEN COALESCE(array_length(ta.spark10, 1), 0) > 0 THEN ta.spark10
                WHEN ea.total_share > 0 THEN ARRAY[ROUND(ea.total_share)::DOUBLE PRECISION]
                ELSE '{}'::DOUBLE PRECISION[]
            END AS spark10,
            ie.earliest_td,
            ea.has_anom_etf,
            ea.top_anom_name,
            ea.top_anom_flow
        FROM ind_etf_agg AS ea
        LEFT JOIN ind_ts_agg AS ta ON ta.industry = ea.industry
        LEFT JOIN ind_earliest AS ie ON ie.industry = ea.industry
    )
    UPDATE public.market_industries AS mi
    SET
        num_etfs = f.num_etfs,
        daily_members = f.daily_members,
        market_value = f.market_value,
        share_ratio = f.share_ratio,
        total_share = f.total_share,
        delta_share_1d = f.d1,
        delta_share_1d_pct = f.d1_pct,
        est_net_flow_1d = f.flow1d,
        delta_share_5d_pct = f.d5_pct,
        sparkline_10d = f.spark10,
        earliest_trade_date = f.earliest_td,
        is_anomaly = (
            COALESCE(f.has_anom_etf, FALSE)
            OR (f.flow1d IS NOT NULL AND ABS(f.flow1d) >= 1e8)
            OR (f.d1_pct IS NOT NULL AND ABS(f.d1_pct) >= 3.0 AND f.d1 IS NOT NULL)
            OR (f.d5_pct IS NOT NULL AND ABS(f.d5_pct) >= 8.0)
        ),
        anomaly_reason = NULLIF(CONCAT_WS(' · ',
            CASE
                WHEN f.flow1d IS NOT NULL AND ABS(f.flow1d) >= 1e8
                    THEN '单日净流' || (CASE WHEN f.flow1d >= 0 THEN '+' ELSE '-' END) || TO_CHAR(ABS(f.flow1d) / 1e8, 'FM999990.00') || '亿元'
            END,
            CASE
                WHEN f.d5_pct IS NOT NULL AND ABS(f.d5_pct) >= 8.0
                    THEN '5日累计' || (CASE WHEN f.d5_pct >= 0 THEN '+' ELSE '-' END) || TO_CHAR(ABS(f.d5_pct), 'FM99990.0') || '%'
            END,
            CASE
                WHEN (f.flow1d IS NULL OR ABS(f.flow1d) < 1e8)
                     AND (f.d5_pct IS NULL OR ABS(f.d5_pct) < 8.0)
                     AND f.top_anom_name IS NOT NULL
                    THEN f.top_anom_name || COALESCE(
                        ' 净流' || (CASE WHEN f.top_anom_flow >= 0 THEN '+' ELSE '-' END) || TO_CHAR(ABS(f.top_anom_flow) / 1e8, 'FM999990.00') || '亿元',
                        ' 份额异动'
                    )
            END
        ), ''),
        updated_at = NOW()
    FROM ind_final AS f
    WHERE mi.industry = f.industry;

    SELECT COUNT(*)::INTEGER INTO v_etf_count
    FROM public.market_etfs
    WHERE is_active = TRUE AND is_excluded = FALSE;

    SELECT COUNT(*)::INTEGER INTO v_ind_count
    FROM public.market_industries
    WHERE num_etfs > 0;

    RETURN jsonb_build_object(
        'num_etfs', v_etf_count,
        'num_industries', v_ind_count,
        'total_market_value', v_total_mv
    );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Explicit Grants (Strictly lock down mutating RPC to service_role)
-- -----------------------------------------------------------------------------

GRANT SELECT ON public.market_industries, public.market_etfs, public.market_industry_daily_trends TO anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.market_industries_id_seq TO service_role;
GRANT EXECUTE ON FUNCTION public.get_market_snapshot() TO anon, authenticated;
REVOKE ALL ON FUNCTION public.recompute_market_aggregates() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.recompute_market_aggregates() TO service_role;
