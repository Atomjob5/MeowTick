import Foundation

public enum SeedDataLoader {
    public static func loadSnapshot() -> RadarSnapshot? {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif

        guard let url = bundle.url(forResource: "SeedSnapshot", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(RadarSnapshot.self, from: data)
    }

    public static func loadWidgetSignals() -> WidgetSignals? {
        guard let snap = loadSnapshot() else { return nil }
        let anomalies = snap.etfBriefs
            .filter(\.isAnomaly)
            .sorted {
                let lhsFlow = abs($0.estNetFlow1d ?? 0)
                let rhsFlow = abs($1.estNetFlow1d ?? 0)
                if lhsFlow != rhsFlow { return lhsFlow > rhsFlow }
                return abs($0.deltaShare1dPct ?? 0) > abs($1.deltaShare1dPct ?? 0)
            }
            .prefix(5)
            .map { e in
                WidgetETFSignal(
                    code: e.code,
                    name: e.name,
                    industry: e.industry,
                    close: e.close,
                    totalShare: e.totalShare,
                    ntRatio: e.ntRatio,
                    ntValue: e.ntValue,
                    deltaShare1d: e.deltaShare1d,
                    deltaShare1dPct: e.deltaShare1dPct,
                    estNetFlow1d: e.estNetFlow1d,
                    isAnomaly: e.isAnomaly,
                    anomalyTags: e.anomalyTags
                )
            }

        let indBriefs = snap.industries.map { ind in
            WidgetIndustryBrief(
                id: ind.id,
                industry: ind.industry,
                numEtfs: ind.numEtfs,
                ntValue: ind.ntValue,
                ntRatio: ind.ntRatio,
                deltaShare1d: ind.deltaShare1d,
                deltaShare1dPct: ind.deltaShare1dPct,
                estNetFlow1d: ind.estNetFlow1d,
                isAnomaly: ind.isAnomaly,
                anomalyReason: ind.anomalyReason
            )
        }

        let etfSignals = snap.etfBriefs.map { e in
            WidgetETFSignal(
                code: e.code,
                name: e.name,
                industry: e.industry,
                close: e.close,
                totalShare: e.totalShare,
                ntRatio: e.ntRatio,
                ntValue: e.ntValue,
                deltaShare1d: e.deltaShare1d,
                deltaShare1dPct: e.deltaShare1dPct,
                estNetFlow1d: e.estNetFlow1d,
                isAnomaly: e.isAnomaly,
                anomalyTags: e.anomalyTags
            )
        }

        return WidgetSignals(
            tradeDate: snap.meta?.tradeDate,
            generatedAtIso: snap.meta?.generatedAtIso,
            totalNtValue: snap.meta?.totalNtValue ?? 0,
            netFlow1dYuan: snap.meta?.netFlow1dYuan ?? 0,
            topAnomalies: Array(anomalies),
            industryBriefs: indBriefs,
            etfSignals: etfSignals
        )
    }
}
