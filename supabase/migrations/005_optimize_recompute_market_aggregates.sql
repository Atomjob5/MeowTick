-- =============================================================================
-- MeowTick (喵票) v5 Performance Fix: Optimize recompute_market_aggregates()
-- 1. Replace O(N*M) correlated subqueries for sparkline_10d with single-pass
--    ARRAY_AGG(...) FILTER (WHERE rn <= 10).
-- 2. Combine multiple scans of public.etf_daily_series into a single pass.
-- 3. Set function-level statement_timeout = '60s' for full-market scale.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.recompute_market_aggregates()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
SET statement_timeout = '60s'
AS $$
DECLARE
    v_total_mv DOUBLE PRECISION := 0;
    v_etf_count INTEGER := 0;
    v_ind_count INTEGER := 0;
BEGIN
    -- 1. Single-pass per-ETF stats from shared public.etf_daily_series
    WITH base AS (
        SELECT
            s.code,
            s.trade_date,
            s.total_share,
            s.close_price,
            CASE WHEN s.total_share IS NOT NULL
                THEN ROW_NUMBER() OVER (
                    PARTITION BY s.code, (s.total_share IS NOT NULL)
                    ORDER BY s.trade_date DESC
                )
            END AS share_rn,
            CASE WHEN s.close_price IS NOT NULL
                THEN ROW_NUMBER() OVER (
                    PARTITION BY s.code, (s.close_price IS NOT NULL)
                    ORDER BY s.trade_date DESC
                )
            END AS close_rn,
            MIN(s.trade_date) OVER (PARTITION BY s.code) AS earliest_td
        FROM public.etf_daily_series AS s
        INNER JOIN public.market_etfs AS m ON m.code = s.code
        WHERE s.total_share IS NOT NULL OR s.close_price IS NOT NULL
    ),
    filtered AS (
        SELECT *
        FROM base
        WHERE share_rn <= 21 OR close_rn = 1
    ),
    etf_stats AS (
        SELECT
            m.code,
            COALESCE(
                MAX(CASE WHEN f.share_rn = 1 THEN f.close_price END),
                MAX(CASE WHEN f.close_rn = 1 THEN f.close_price END)
            ) AS eff_close,
            MAX(CASE WHEN f.share_rn = 1 THEN f.total_share END) AS sh_curr,
            MAX(CASE WHEN f.share_rn = 2 THEN f.total_share END) AS sh_prev,
            MAX(CASE WHEN f.share_rn = 6 THEN f.total_share END) AS sh_5d,
            MAX(CASE WHEN f.share_rn = 21 THEN f.total_share END) AS sh_20d,
            MAX(f.earliest_td) AS earliest_td,
            COALESCE(
                ARRAY_AGG(f.total_share ORDER BY f.trade_date ASC)
                    FILTER (WHERE f.share_rn IS NOT NULL AND f.share_rn <= 10),
                '{}'::DOUBLE PRECISION[]
            ) AS spark10,
            (MAX(f.earliest_td) IS NOT NULL) AS has_any_series
        FROM public.market_etfs AS m
        LEFT JOIN filtered AS f ON f.code = m.code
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

    -- 2. Rebuild market_industry_daily_trends (active & non-excluded, MIN_DAILY_POINTS >= 5)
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

    -- 3. Recompute market_industries aggregates (single-pass spark10)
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
            ROW_NUMBER() OVER (PARTITION BY t.industry ORDER BY t.trade_date DESC) AS rn,
            MIN(t.trade_date) OVER (PARTITION BY t.industry) AS earliest_td
        FROM public.market_industry_daily_trends AS t
        WHERE t.total_share IS NOT NULL
    ),
    ind_ts_agg AS (
        SELECT
            tr.industry,
            MAX(tr.daily_members)::INTEGER AS daily_members,
            MAX(tr.earliest_td) AS earliest_td,
            MAX(CASE WHEN tr.rn = 1 THEN tr.total_share END) AS ts_1,
            MAX(CASE WHEN tr.rn = 2 THEN tr.total_share END) AS ts_2,
            MAX(CASE WHEN tr.rn = 6 THEN tr.total_share END) AS ts_6,
            COALESCE(
                ARRAY_AGG(tr.total_share ORDER BY tr.trade_date ASC) FILTER (WHERE tr.rn <= 10),
                '{}'::DOUBLE PRECISION[]
            ) AS spark10
        FROM trend_ranked AS tr
        WHERE tr.rn <= 10
        GROUP BY tr.industry
    ),
    top_anom AS (
        SELECT DISTINCT ON (me.industry)
            me.industry,
            me.name AS top_anom_name,
            me.est_net_flow_1d AS top_anom_flow
        FROM public.market_etfs AS me
        WHERE me.is_active = TRUE
          AND me.is_excluded = FALSE
          AND me.is_anomaly = TRUE
        ORDER BY
            me.industry,
            ABS(COALESCE(me.est_net_flow_1d, 0)) DESC,
            ABS(COALESCE(me.delta_share_1d_pct, 0)) DESC NULLS LAST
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
            BOOL_OR(me.is_anomaly) AS has_anom_etf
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
            ta.earliest_td,
            ea.has_anom_etf,
            anom.top_anom_name,
            anom.top_anom_flow
        FROM ind_etf_agg AS ea
        LEFT JOIN ind_ts_agg AS ta ON ta.industry = ea.industry
        LEFT JOIN top_anom AS anom ON anom.industry = ea.industry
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

REVOKE ALL ON FUNCTION public.recompute_market_aggregates() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.recompute_market_aggregates() TO service_role;
