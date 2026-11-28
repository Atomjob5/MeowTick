import Foundation

// MARK: - Institution Filter

public enum InstitutionFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case huijin = "中央汇金"
    case huijinAM = "汇金资管"
    case ssf = "社保基金"
    case csf = "证金公司"
    case pension = "养老基金"

    public var id: String { rawValue }
    public var displayName: String { rawValue }
}

// MARK: - Chart Range

public enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case oneMonth = "1M"
    case threeMonths = "3M"
    case sixMonths = "6M"
    case oneYear = "1Y"
    case threeYears = "3Y"
    case fiveYears = "5Y"
    case all = "ALL"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .oneMonth: return "近1月"
        case .threeMonths: return "近3月"
        case .sixMonths: return "近6月"
        case .oneYear: return "近1年"
        case .threeYears: return "近3年"
        case .fiveYears: return "近5年"
        case .all: return "全部"
        }
    }

    public var approximateDaysBack: Int? {
        switch self {
        case .oneMonth: return 31
        case .threeMonths: return 92
        case .sixMonths: return 184
        case .oneYear: return 366
        case .threeYears: return 1096
        case .fiveYears: return 1827
        case .all: return nil
        }
    }
}

// MARK: - Snapshot & Meta

public struct RadarSnapshot: Codable, Sendable, Equatable {
    public let meta: RadarMeta?
    public let industries: [IndustryItem]
    public let etfBriefs: [ETFBrief]
    public let recentRuns16: [CollectorRun]

    enum CodingKeys: String, CodingKey {
        case meta
        case industries
        case etfBriefs = "etf_briefs"
        case recentRuns16 = "recent_runs_16"
    }

    public init(
        meta: RadarMeta?,
        industries: [IndustryItem],
        etfBriefs: [ETFBrief],
        recentRuns16: [CollectorRun]
    ) {
        self.meta = meta
        self.industries = industries
        self.etfBriefs = etfBriefs
        self.recentRuns16 = recentRuns16
    }
}

public struct RadarMeta: Codable, Sendable, Equatable {
    public let id: Int
    public let tradeDate: String
    public let prevTradeDate: String?
    public let reportDate: String?
    public let prevReportDate: String?
    public let numNtEtfs: Int
    public let numIndustries: Int
    public let totalNtAmount: Double
    public let totalNtValue: Double
    public let anomalyIndustryCount: Int
    public let anomalyEtfCount: Int
    public let netFlow1dYuan: Double
    public let industryOrder: [String]
    public let ntGroups: [String]
    public let seriesYears: [String]
    public let holderPeriods: [String]
    public let generatedAt: String
    public let generatedAtIso: String

    enum CodingKeys: String, CodingKey {
        case id
        case tradeDate = "trade_date"
        case prevTradeDate = "prev_trade_date"
        case reportDate = "report_date"
        case prevReportDate = "prev_report_date"
        case numNtEtfs = "num_nt_etfs"
        case numIndustries = "num_industries"
        case totalNtAmount = "total_nt_amount"
        case totalNtValue = "total_nt_value"
        case anomalyIndustryCount = "anomaly_industry_count"
        case anomalyEtfCount = "anomaly_etf_count"
        case netFlow1dYuan = "net_flow_1d_yuan"
        case industryOrder = "industry_order"
        case ntGroups = "nt_groups"
        case seriesYears = "series_years"
        case holderPeriods = "holder_periods"
        case generatedAt = "generated_at"
        case generatedAtIso = "generated_at_iso"
    }
}

public struct RadarMetaProbe: Codable, Sendable, Equatable {
    public let tradeDate: String
    public let generatedAtIso: String

    enum CodingKeys: String, CodingKey {
        case tradeDate = "trade_date"
        case generatedAtIso = "generated_at_iso"
    }
}

// MARK: - Industries

public struct IndustryItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let industry: String
    public let id: Int
    public let displayOrder: Int
    public let numEtfs: Int
    public let dailyMembers: Int
    public let ntAmount: Double
    public let ntAmountPrev: Double
    public let ntValue: Double
    public let ntRatio: Double
    public let totalShare: Double
    public let reportShare: Double
    public let amountChange: Double
    public let amountChangePct: Double?
    public let newEntries: Int
    public let groupsJson: [String: Double]
    public let deltaShare1d: Double?
    public let deltaShare1dPct: Double?
    public let estNetFlow1d: Double?
    public let deltaShare5dPct: Double?
    public let sparkline10d: [Double]
    public let isAnomaly: Bool
    public let anomalyReason: String?

    enum CodingKeys: String, CodingKey {
        case industry
        case id
        case displayOrder = "display_order"
        case numEtfs = "num_etfs"
        case dailyMembers = "daily_members"
        case ntAmount = "nt_amount"
        case ntAmountPrev = "nt_amount_prev"
        case ntValue = "nt_value"
        case ntRatio = "nt_ratio"
        case totalShare = "total_share"
        case reportShare = "report_share"
        case amountChange = "amount_change"
        case amountChangePct = "amount_change_pct"
        case newEntries = "new_entries"
        case groupsJson = "groups_json"
        case deltaShare1d = "delta_share_1d"
        case deltaShare1dPct = "delta_share_1d_pct"
        case estNetFlow1d = "est_net_flow_1d"
        case deltaShare5dPct = "delta_share_5d_pct"
        case sparkline10d = "sparkline_10d"
        case isAnomaly = "is_anomaly"
        case anomalyReason = "anomaly_reason"
    }
}

// MARK: - ETFs & Holders

public struct NTHolder: Codable, Sendable, Equatable, Hashable {
    public let name: String
    public let group: String
    public let amount: Double
    public let ratio: Double
    public let prevRatio: Double?
    public let isNew: Bool
    public let deltaRatio: Double?

    enum CodingKeys: String, CodingKey {
        case name, group, amount, ratio
        case prevRatio = "prev_ratio"
        case isNew = "is_new"
        case deltaRatio = "delta_ratio"
    }
}

public struct AllHolder: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let rank: Int
    public let name: String
    public let amount: Double
    public let ratio: Double
    public let isNt: Bool

    public var id: String { "\(rank)-\(name)" }

    enum CodingKeys: String, CodingKey {
        case rank, name, amount, ratio
        case isNt = "is_nt"
    }
}

public struct ETFBrief: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let code: String
    public let name: String
    public let exchange: String
    public let industry: String
    public let indexName: String
    public let close: Double?
    public let totalShare: Double
    public let reportShare: Double
    public let ntAmount: Double
    public let ntAmountPrev: Double
    public let ntRatio: Double
    public let ntRatioPrev: Double
    public let ntValue: Double?
    public let isNew: Bool
    public let reportDate: String?
    public let prevReportDate: String?
    public let ntHoldersJson: [NTHolder]
    public let deltaShare1d: Double?
    public let deltaShare1dPct: Double?
    public let estNetFlow1d: Double?
    public let deltaShare5dPct: Double?
    public let deltaShare20dPct: Double?
    public let sparkline10d: [Double]
    public let isAnomaly: Bool
    public let anomalyTags: [String]
    public let years: [String]

    public var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code, name, exchange, industry, close, years
        case indexName = "index_name"
        case totalShare = "total_share"
        case reportShare = "report_share"
        case ntAmount = "nt_amount"
        case ntAmountPrev = "nt_amount_prev"
        case ntRatio = "nt_ratio"
        case ntRatioPrev = "nt_ratio_prev"
        case ntValue = "nt_value"
        case isNew = "is_new"
        case reportDate = "report_date"
        case prevReportDate = "prev_report_date"
        case ntHoldersJson = "nt_holders_json"
        case deltaShare1d = "delta_share_1d"
        case deltaShare1dPct = "delta_share_1d_pct"
        case estNetFlow1d = "est_net_flow_1d"
        case deltaShare5dPct = "delta_share_5d_pct"
        case deltaShare20dPct = "delta_share_20d_pct"
        case sparkline10d = "sparkline_10d"
        case isAnomaly = "is_anomaly"
        case anomalyTags = "anomaly_tags"
    }

    public func ntAmount(for filter: InstitutionFilter) -> Double {
        if filter == .all { return ntAmount }
        return ntHoldersJson
            .filter { $0.group == filter.rawValue }
            .reduce(0.0) { $0 + $1.amount }
    }

    public func ntValue(for filter: InstitutionFilter) -> Double {
        if filter == .all {
            return ntValue ?? ((close ?? 0) * ntAmount)
        }
        let amt = ntAmount(for: filter)
        if let c = close {
            return amt * c
        }
        guard ntAmount > 0, let totalV = ntValue else { return 0 }
        return totalV * (amt / ntAmount)
    }
}

public struct ETFHoldersDetail: Codable, Sendable, Equatable {
    public let code: String
    public let ntHoldersJson: [NTHolder]
    public let allHoldersJson: [AllHolder]

    enum CodingKeys: String, CodingKey {
        case code
        case ntHoldersJson = "nt_holders_json"
        case allHoldersJson = "all_holders_json"
    }
}

// MARK: - Series & Trends

public struct ETFDailyPoint: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let code: String
    public let tradeDate: String
    public let closePrice: Double?
    public let totalShare: Double?

    public var id: String { "\(code)-\(tradeDate)" }

    enum CodingKeys: String, CodingKey {
        case code
        case tradeDate = "trade_date"
        case closePrice = "close_price"
        case totalShare = "total_share"
    }
}

public struct IndustryDailyPoint: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let industry: String
    public let tradeDate: String
    public let totalShare: Double?
    public let numEtfs: Int
    public let dailyMembers: Int

    public var id: String { "\(industry)-\(tradeDate)" }

    enum CodingKeys: String, CodingKey {
        case industry
        case tradeDate = "trade_date"
        case totalShare = "total_share"
        case numEtfs = "num_etfs"
        case dailyMembers = "daily_members"
    }
}

public struct IndustryHolderPeriod: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let industry: String
    public let reportDate: String
    public let ntAmount: Double?
    public let reportShare: Double?
    public let ntRatio: Double?
    public let numEtfs: Int

    public var id: String { "\(industry)-\(reportDate)" }

    enum CodingKeys: String, CodingKey {
        case industry
        case reportDate = "report_date"
        case ntAmount = "nt_amount"
        case reportShare = "report_share"
        case ntRatio = "nt_ratio"
        case numEtfs = "num_etfs"
    }
}

// MARK: - Collector Runs

public struct CollectorRun: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let runAt: String
    public let runAtCn: String
    public let mode: String
    public let status: String
    public let tradeDate: String?
    public let isNewTradingDay: Bool
    public let numNtEtfs: Int?
    public let numIndustries: Int?
    public let reportRescan: Bool
    public let durationSec: Double?
    public let warningsJson: [String]
    public let errorsJson: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case runAt = "run_at"
        case runAtCn = "run_at_cn"
        case mode
        case status
        case tradeDate = "trade_date"
        case isNewTradingDay = "is_new_trading_day"
        case numNtEtfs = "num_nt_etfs"
        case numIndustries = "num_industries"
        case reportRescan = "report_rescan"
        case durationSec = "duration_sec"
        case warningsJson = "warnings_json"
        case errorsJson = "errors_json"
    }
}

// MARK: - Widget RPC Payload

public struct WidgetSignals: Codable, Sendable, Equatable {
    public let tradeDate: String?
    public let generatedAtIso: String?
    public let totalNtValue: Double
    public let netFlow1dYuan: Double
    public let topAnomalies: [WidgetETFSignal]
    public let industryBriefs: [WidgetIndustryBrief]
    public let etfSignals: [WidgetETFSignal]

    enum CodingKeys: String, CodingKey {
        case tradeDate = "trade_date"
        case generatedAtIso = "generated_at_iso"
        case totalNtValue = "total_nt_value"
        case netFlow1dYuan = "net_flow_1d_yuan"
        case topAnomalies = "top_anomalies"
        case industryBriefs = "industry_briefs"
        case etfSignals = "etf_signals"
    }
}

public struct WidgetETFSignal: Codable, Sendable, Equatable, Identifiable {
    public let code: String
    public let name: String
    public let industry: String
    public let close: Double?
    public let totalShare: Double
    public let ntRatio: Double
    public let ntValue: Double?
    public let deltaShare1d: Double?
    public let deltaShare1dPct: Double?
    public let estNetFlow1d: Double?
    public let isAnomaly: Bool
    public let anomalyTags: [String]

    public var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code, name, industry, close
        case totalShare = "total_share"
        case ntRatio = "nt_ratio"
        case ntValue = "nt_value"
        case deltaShare1d = "delta_share_1d"
        case deltaShare1dPct = "delta_share_1d_pct"
        case estNetFlow1d = "est_net_flow_1d"
        case isAnomaly = "is_anomaly"
        case anomalyTags = "anomaly_tags"
    }
}

public struct WidgetIndustryBrief: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let industry: String
    public let numEtfs: Int
    public let ntValue: Double
    public let ntRatio: Double
    public let deltaShare1d: Double?
    public let deltaShare1dPct: Double?
    public let estNetFlow1d: Double?
    public let isAnomaly: Bool
    public let anomalyReason: String?

    enum CodingKeys: String, CodingKey {
        case id, industry
        case numEtfs = "num_etfs"
        case ntValue = "nt_value"
        case ntRatio = "nt_ratio"
        case deltaShare1d = "delta_share_1d"
        case deltaShare1dPct = "delta_share_1d_pct"
        case estNetFlow1d = "est_net_flow_1d"
        case isAnomaly = "is_anomaly"
        case anomalyReason = "anomaly_reason"
    }
}

// MARK: - v4 Watch Pool (ETF 关注)

public enum RadarWorkspaceMode: String, CaseIterable, Identifiable, Sendable {
    case nationalTeam = "nationalTeam"
    case watchPool = "watchPool"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nationalTeam: return "ETF 国家队"
        case .watchPool: return "ETF 关注"
        }
    }

    public var systemImage: String {
        switch self {
        case .nationalTeam: return "shield.lefthalf.filled"
        case .watchPool: return "scope"
        }
    }
}

public struct WatchPoolMeta: Codable, Sendable, Equatable {
    public let tradeDate: String
    public let prevTradeDate: String?
    public let numEtfs: Int
    public let numIndustries: Int
    public let totalMarketValue: Double
    public let netFlow1dYuan: Double
    public let anomalyIndustryCount: Int
    public let generatedAtIso: String

    enum CodingKeys: String, CodingKey {
        case tradeDate = "trade_date"
        case prevTradeDate = "prev_trade_date"
        case numEtfs = "num_etfs"
        case numIndustries = "num_industries"
        case totalMarketValue = "total_market_value"
        case netFlow1dYuan = "net_flow_1d_yuan"
        case anomalyIndustryCount = "anomaly_industry_count"
        case generatedAtIso = "generated_at_iso"
    }
}

public struct WatchIndustryItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let industry: String
    public let id: Int
    public let displayOrder: Int
    public let iconSymbol: String?
    public let tintHex: String?
    public let numEtfs: Int
    public let dailyMembers: Int
    public let marketValue: Double
    public let shareRatio: Double
    public let totalShare: Double
    public let deltaShare1d: Double?
    public let deltaShare1dPct: Double?
    public let estNetFlow1d: Double?
    public let deltaShare5dPct: Double?
    public let sparkline10d: [Double]
    public let isAnomaly: Bool
    public let anomalyReason: String?

    enum CodingKeys: String, CodingKey {
        case industry, id
        case displayOrder = "display_order"
        case iconSymbol = "icon_symbol"
        case tintHex = "tint_hex"
        case numEtfs = "num_etfs"
        case dailyMembers = "daily_members"
        case marketValue = "market_value"
        case shareRatio = "share_ratio"
        case totalShare = "total_share"
        case deltaShare1d = "delta_share_1d"
        case deltaShare1dPct = "delta_share_1d_pct"
        case estNetFlow1d = "est_net_flow_1d"
        case deltaShare5dPct = "delta_share_5d_pct"
        case sparkline10d = "sparkline_10d"
        case isAnomaly = "is_anomaly"
        case anomalyReason = "anomaly_reason"
    }

    public func asIndustryItem() -> IndustryItem {
        IndustryItem(
            industry: industry,
            id: id,
            displayOrder: displayOrder,
            numEtfs: numEtfs,
            dailyMembers: dailyMembers,
            ntAmount: 0,
            ntAmountPrev: 0,
            ntValue: marketValue,
            ntRatio: shareRatio,
            totalShare: totalShare,
            reportShare: 0,
            amountChange: 0,
            amountChangePct: nil,
            newEntries: 0,
            groupsJson: [:],
            deltaShare1d: deltaShare1d,
            deltaShare1dPct: deltaShare1dPct,
            estNetFlow1d: estNetFlow1d,
            deltaShare5dPct: deltaShare5dPct,
            sparkline10d: sparkline10d,
            isAnomaly: isAnomaly,
            anomalyReason: anomalyReason
        )
    }
}

public struct WatchETFItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let code: String
    public let name: String
    public let exchange: String
    public let industry: String
    public let indexName: String
    public let close: Double?
    public let totalShare: Double
    public let marketValue: Double
    public let deltaShare1d: Double?
    public let deltaShare1dPct: Double?
    public let estNetFlow1d: Double?
    public let deltaShare5dPct: Double?
    public let deltaShare20dPct: Double?
    public let sparkline10d: [Double]
    public let isAnomaly: Bool
    public let anomalyTags: [String]
    public let syncStatus: String
    public let syncError: String?

    public var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code, name, exchange, industry, close
        case indexName = "index_name"
        case totalShare = "total_share"
        case marketValue = "market_value"
        case deltaShare1d = "delta_share_1d"
        case deltaShare1dPct = "delta_share_1d_pct"
        case estNetFlow1d = "est_net_flow_1d"
        case deltaShare5dPct = "delta_share_5d_pct"
        case deltaShare20dPct = "delta_share_20d_pct"
        case sparkline10d = "sparkline_10d"
        case isAnomaly = "is_anomaly"
        case anomalyTags = "anomaly_tags"
        case syncStatus = "sync_status"
        case syncError = "sync_error"
    }

    public func asETFBrief() -> ETFBrief {
        ETFBrief(
            code: code,
            name: name,
            exchange: exchange,
            industry: industry,
            indexName: indexName,
            close: close,
            totalShare: totalShare,
            reportShare: 0,
            ntAmount: 0,
            ntAmountPrev: 0,
            ntRatio: 0,
            ntRatioPrev: 0,
            ntValue: marketValue,
            isNew: false,
            reportDate: nil,
            prevReportDate: nil,
            ntHoldersJson: [],
            deltaShare1d: deltaShare1d,
            deltaShare1dPct: deltaShare1dPct,
            estNetFlow1d: estNetFlow1d,
            deltaShare5dPct: deltaShare5dPct,
            deltaShare20dPct: deltaShare20dPct,
            sparkline10d: sparkline10d,
            isAnomaly: isAnomaly,
            anomalyTags: anomalyTags,
            years: []
        )
    }
}

public struct WatchPoolSnapshot: Codable, Sendable, Equatable {
    public let meta: WatchPoolMeta?
    public let industries: [WatchIndustryItem]
    public let etfs: [WatchETFItem]

    public init(
        meta: WatchPoolMeta?,
        industries: [WatchIndustryItem],
        etfs: [WatchETFItem]
    ) {
        self.meta = meta
        self.industries = industries
        self.etfs = etfs
    }
}

public struct WatchETFLookupResult: Codable, Sendable, Equatable {
    public let code: String
    public let name: String
    public let exchange: String
    public let close: Double?
    public let historyReady: Bool
    public let inWatchPool: Bool
    public let existingIndustry: String?

    enum CodingKeys: String, CodingKey {
        case code, name, exchange, close
        case historyReady = "history_ready"
        case inWatchPool = "in_watch_pool"
        case existingIndustry = "existing_industry"
    }
}

public struct WatchMutationResponse: Codable, Sendable, Equatable {
    public let ok: Bool?
    public let code: String?
    public let name: String?
    public let industry: String?
    public let syncStatus: String?
    public let backfillTriggered: Bool?
    public let importedIndustries: Int?
    public let importedEtfs: Int?

    enum CodingKeys: String, CodingKey {
        case ok, code, name, industry
        case syncStatus = "sync_status"
        case backfillTriggered = "backfill_triggered"
        case importedIndustries = "imported_industries"
        case importedEtfs = "imported_etfs"
    }
}
