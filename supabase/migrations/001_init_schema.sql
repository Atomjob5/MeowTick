-- =============================================================================
-- MeowTick (喵票) Supabase Postgres Schema, RLS & Lightweight RPCs
-- Idempotent one-click initialization script for Supabase SQL Editor.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Tables (public schema)
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.radar_meta (
    id SMALLINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    trade_date DATE NOT NULL,
    prev_trade_date DATE,
    report_date DATE,
    prev_report_date DATE,
    num_nt_etfs INTEGER NOT NULL DEFAULT 0,
    num_industries INTEGER NOT NULL DEFAULT 0,
    total_nt_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
    total_nt_value DOUBLE PRECISION NOT NULL DEFAULT 0,
    anomaly_industry_count INTEGER NOT NULL DEFAULT 0,
    anomaly_etf_count INTEGER NOT NULL DEFAULT 0,
    net_flow_1d_yuan DOUBLE PRECISION NOT NULL DEFAULT 0,
    industry_order TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    nt_groups TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    series_years TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    holder_periods TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    generated_at TEXT NOT NULL,
    generated_at_iso TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.industries (
    industry TEXT PRIMARY KEY,
    id INTEGER NOT NULL UNIQUE,
    display_order INTEGER NOT NULL DEFAULT 999,
    num_etfs INTEGER NOT NULL DEFAULT 0,
    daily_members INTEGER NOT NULL DEFAULT 0,
    nt_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_amount_prev DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_value DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_ratio DOUBLE PRECISION NOT NULL DEFAULT 0,
    total_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    report_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    amount_change DOUBLE PRECISION NOT NULL DEFAULT 0,
    amount_change_pct DOUBLE PRECISION,
    new_entries INTEGER NOT NULL DEFAULT 0,
    groups_json JSONB NOT NULL DEFAULT '{}'::JSONB,
    delta_share_1d DOUBLE PRECISION,
    delta_share_1d_pct DOUBLE PRECISION,
    est_net_flow_1d DOUBLE PRECISION,
    delta_share_5d_pct DOUBLE PRECISION,
    sparkline_10d DOUBLE PRECISION[] NOT NULL DEFAULT '{}'::DOUBLE PRECISION[],
    is_anomaly BOOLEAN NOT NULL DEFAULT FALSE,
    anomaly_reason TEXT,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.etfs (
    code TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    exchange TEXT NOT NULL CHECK (exchange IN ('sh', 'sz')),
    industry TEXT NOT NULL,
    index_name TEXT NOT NULL DEFAULT '',
    close DOUBLE PRECISION,
    total_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    report_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_amount_prev DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_ratio DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_ratio_prev DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_value DOUBLE PRECISION,
    is_new BOOLEAN NOT NULL DEFAULT FALSE,
    report_date DATE,
    prev_report_date DATE,
    nt_holders_json JSONB NOT NULL DEFAULT '[]'::JSONB,
    all_holders_json JSONB NOT NULL DEFAULT '[]'::JSONB,
    delta_share_1d DOUBLE PRECISION,
    delta_share_1d_pct DOUBLE PRECISION,
    est_net_flow_1d DOUBLE PRECISION,
    delta_share_5d_pct DOUBLE PRECISION,
    delta_share_20d_pct DOUBLE PRECISION,
    sparkline_10d DOUBLE PRECISION[] NOT NULL DEFAULT '{}'::DOUBLE PRECISION[],
    is_anomaly BOOLEAN NOT NULL DEFAULT FALSE,
    anomaly_tags TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    years TEXT[] NOT NULL DEFAULT '{}'::TEXT[],
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.etf_daily_series (
    code TEXT NOT NULL,
    trade_date DATE NOT NULL,
    close_price DOUBLE PRECISION,
    total_share DOUBLE PRECISION,
    PRIMARY KEY (code, trade_date)
);

CREATE INDEX IF NOT EXISTS idx_etf_daily_series_trade_date
    ON public.etf_daily_series (trade_date DESC);

CREATE TABLE IF NOT EXISTS public.industry_daily_trends (
    industry TEXT NOT NULL,
    trade_date DATE NOT NULL,
    total_share DOUBLE PRECISION,
    num_etfs INTEGER NOT NULL DEFAULT 0,
    daily_members INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (industry, trade_date)
);

CREATE INDEX IF NOT EXISTS idx_industry_daily_trends_trade_date
    ON public.industry_daily_trends (trade_date DESC);

CREATE TABLE IF NOT EXISTS public.etf_holder_periods (
    code TEXT NOT NULL,
    report_date DATE NOT NULL,
    name TEXT NOT NULL DEFAULT '',
    industry TEXT NOT NULL,
    nt_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
    nt_ratio DOUBLE PRECISION NOT NULL DEFAULT 0,
    report_share DOUBLE PRECISION NOT NULL DEFAULT 0,
    PRIMARY KEY (code, report_date)
);

CREATE INDEX IF NOT EXISTS idx_etf_holder_periods_industry_date
    ON public.etf_holder_periods (industry, report_date);

CREATE TABLE IF NOT EXISTS public.collector_runs (
    id BIGSERIAL PRIMARY KEY,
    run_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    run_at_cn TEXT NOT NULL,
    mode TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('ok', 'warning', 'error')),
    trade_date DATE,
    is_new_trading_day BOOLEAN NOT NULL DEFAULT FALSE,
    num_nt_etfs INTEGER,
    num_industries INTEGER,
    report_rescan BOOLEAN NOT NULL DEFAULT FALSE,
    duration_sec DOUBLE PRECISION,
    warnings_json JSONB NOT NULL DEFAULT '[]'::JSONB,
    errors_json JSONB NOT NULL DEFAULT '[]'::JSONB,
    stats_json JSONB NOT NULL DEFAULT '{}'::JSONB
);

CREATE INDEX IF NOT EXISTS idx_collector_runs_run_at
    ON public.collector_runs (run_at DESC);

-- -----------------------------------------------------------------------------
-- 2. Point-in-Time Industry Holder Periods View
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW public.v_industry_holder_periods
WITH (security_invoker = true) AS
SELECT
    industry,
    report_date,
    ROUND(SUM(nt_amount))::DOUBLE PRECISION AS nt_amount,
    ROUND(SUM(report_share))::DOUBLE PRECISION AS report_share,
    CASE
        WHEN SUM(report_share) > 0
            THEN ROUND((SUM(nt_amount) / SUM(report_share) * 100.0)::NUMERIC, 2)::DOUBLE PRECISION
        ELSE NULL
    END AS nt_ratio,
    COUNT(*)::INTEGER AS num_etfs
FROM public.etf_holder_periods
GROUP BY industry, report_date
ORDER BY report_date ASC, industry ASC;

-- -----------------------------------------------------------------------------
-- 3. Row Level Security (Read-only for anon & authenticated; service_role bypasses)
-- -----------------------------------------------------------------------------

ALTER TABLE public.radar_meta ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.industries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.etfs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.etf_daily_series ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.industry_daily_trends ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.etf_holder_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collector_runs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS radar_meta_public_read ON public.radar_meta;
CREATE POLICY radar_meta_public_read
    ON public.radar_meta FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS industries_public_read ON public.industries;
CREATE POLICY industries_public_read
    ON public.industries FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS etfs_public_read ON public.etfs;
CREATE POLICY etfs_public_read
    ON public.etfs FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS etf_daily_series_public_read ON public.etf_daily_series;
CREATE POLICY etf_daily_series_public_read
    ON public.etf_daily_series FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS industry_daily_trends_public_read ON public.industry_daily_trends;
CREATE POLICY industry_daily_trends_public_read
    ON public.industry_daily_trends FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS etf_holder_periods_public_read ON public.etf_holder_periods;
CREATE POLICY etf_holder_periods_public_read
    ON public.etf_holder_periods FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS collector_runs_public_read ON public.collector_runs;
CREATE POLICY collector_runs_public_read
    ON public.collector_runs FOR SELECT TO anon, authenticated USING (true);

-- -----------------------------------------------------------------------------
-- 4. Lightweight Aggregated RPCs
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
        SELECT jsonb_agg(to_jsonb(r) ORDER BY r.run_at DESC, r.id DESC)
        FROM (
            SELECT
                id,
                run_at,
                run_at_cn,
                mode,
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
            ORDER BY run_at DESC, id DESC
            LIMIT 16
        ) AS r
    ), '[]'::JSONB)
);
$$;

CREATE OR REPLACE FUNCTION public.get_widget_signals()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
SELECT jsonb_build_object(
    'trade_date', (SELECT trade_date FROM public.radar_meta WHERE id = 1 LIMIT 1),
    'generated_at_iso', (SELECT generated_at_iso FROM public.radar_meta WHERE id = 1 LIMIT 1),
    'total_nt_value', COALESCE((SELECT total_nt_value FROM public.radar_meta WHERE id = 1 LIMIT 1), 0),
    'net_flow_1d_yuan', COALESCE((SELECT net_flow_1d_yuan FROM public.radar_meta WHERE id = 1 LIMIT 1), 0),
    'top_anomalies', COALESCE((
        SELECT jsonb_agg(to_jsonb(t))
        FROM (
            SELECT
                code,
                name,
                industry,
                close,
                total_share,
                nt_ratio,
                nt_value,
                delta_share_1d,
                delta_share_1d_pct,
                est_net_flow_1d,
                is_anomaly,
                anomaly_tags
            FROM public.etfs
            WHERE is_anomaly = TRUE
            ORDER BY
                ABS(COALESCE(est_net_flow_1d, 0)) DESC,
                ABS(COALESCE(delta_share_1d_pct, 0)) DESC NULLS LAST,
                COALESCE(nt_value, 0) DESC
            LIMIT 5
        ) AS t
    ), '[]'::JSONB),
    'industry_briefs', COALESCE((
        SELECT jsonb_agg(to_jsonb(ib))
        FROM (
            SELECT
                id,
                industry,
                num_etfs,
                nt_value,
                nt_ratio,
                delta_share_1d,
                delta_share_1d_pct,
                est_net_flow_1d,
                is_anomaly,
                anomaly_reason
            FROM public.industries
            ORDER BY nt_value DESC, nt_amount DESC
        ) AS ib
    ), '[]'::JSONB),
    'etf_signals', COALESCE((
        SELECT jsonb_agg(to_jsonb(es))
        FROM (
            SELECT
                code,
                name,
                industry,
                close,
                total_share,
                nt_ratio,
                nt_value,
                delta_share_1d,
                delta_share_1d_pct,
                est_net_flow_1d,
                is_anomaly,
                anomaly_tags
            FROM public.etfs
            ORDER BY nt_value DESC NULLS LAST, nt_amount DESC
        ) AS es
    ), '[]'::JSONB)
);
$$;

-- -----------------------------------------------------------------------------
-- 5. Explicit Grants for Supabase PostgREST
-- -----------------------------------------------------------------------------

GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_radar_snapshot() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_widget_signals() TO anon, authenticated;
