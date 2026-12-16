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

public struct CollectorStep: Codable, Sendable, Equatable, Identifiable {
    public let key: String
    public let title: String
    public let status: String
    public let at: String?
    public let detail: String?

    public var id: String { key }

    public init(key: String, title: String, status: String, at: String? = nil, detail: String? = nil) {
        self.key = key
        self.title = title
        self.status = status
        self.at = at
        self.detail = detail
    }
}

public struct CollectorRunStats: Codable, Sendable, Equatable {
    public let steps: [CollectorStep]?

    public init(steps: [CollectorStep]? = nil) {
        self.steps = steps
    }
}

public struct CollectorRun: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let runAt: String
    public let runAtCn: String
    public let mode: String
    public let taskType: String?
    public let triggerSource: String?
    public let attemptCount: Int?
    public let maxAttempts: Int?
    public let createdAt: String?
    public let startedAt: String?
    public let finishedAt: String?
    public let status: String
    public let tradeDate: String?
    public let isNewTradingDay: Bool
    public let numNtEtfs: Int?
    public let numIndustries: Int?
    public let reportRescan: Bool
    public let durationSec: Double?
    public let warningsJson: [String]
    public let errorsJson: [String]
    public let statsJson: CollectorRunStats?

    enum CodingKeys: String, CodingKey {
        case id
        case runAt = "run_at"
        case runAtCn = "run_at_cn"
        case mode
        case taskType = "task_type"
        case triggerSource = "trigger_source"
        case attemptCount = "attempt_count"
        case maxAttempts = "max_attempts"
        case createdAt = "created_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case status
        case tradeDate = "trade_date"
        case isNewTradingDay = "is_new_trading_day"
        case numNtEtfs = "num_nt_etfs"
        case numIndustries = "num_industries"
        case reportRescan = "report_rescan"
        case durationSec = "duration_sec"
        case warningsJson = "warnings_json"
        case errorsJson = "errors_json"
        case statsJson = "stats_json"
    }

    public var isScheduled: Bool {
        (triggerSource ?? "").lowercased() == "schedule"
    }

    public var isActive: Bool {
        status == "pending" || status == "running"
    }

    public var displayTimeOnly: String {
        let parts = runAtCn.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[1])
        }
        return runAtCn
    }

    public var activeStepTitle: String? {
        guard status == "running" else { return nil }
        return statsJson?.steps?.first(where: { $0.status == "running" })?.title
    }

    /// 供竖向步骤条渲染的完整步骤列表（固定以「已入队」为第 1 步；旧日志自动兜底 3 步）。
    public var resolvedSteps: [CollectorStep] {
        let enqueueAt = Self.formatCNTime(fromISO: createdAt) ?? displayTimeOnly
        let enqueueDetail: String = {
            if isScheduled { return "定时调度自动入队" }
            if status == "pending" { return "等待执行器领取" }
            return "手动触发入队"
        }()
        let enqueueStep = CollectorStep(
            key: "enqueued",
            title: "已入队",
            status: "done",
            at: enqueueAt,
            detail: enqueueDetail
        )

        if let reported = statsJson?.steps, !reported.isEmpty {
            return [enqueueStep] + reported
        }

        // 旧历史日志或尚未心跳上报的 pending/running 任务：合成 3 步时间线
        let startAt = Self.formatCNTime(fromISO: startedAt)
        let finishAt = Self.formatCNTime(fromISO: finishedAt) ?? (isActive ? nil : displayTimeOnly)

        let startStatus: String
        let startDetail: String?
        if status == "pending" {
            startStatus = "pending"
            startDetail = "排队等待 GitHub Actions 执行器"
        } else if status == "running" {
            startStatus = "running"
            startDetail = "正在采集数据..."
        } else {
            startStatus = "done"
            startDetail = nil
        }

        let finalStatus: String
        let finalTitle: String
        switch status {
        case "ok":
            finalStatus = "done"
            finalTitle = "执行完成"
        case "warning":
            finalStatus = "warning"
            finalTitle = "完成（含警告）"
        case "error":
            finalStatus = "error"
            finalTitle = "执行失败"
        case "cancelled":
            finalStatus = "error"
            finalTitle = "已取消"
        default:
            finalStatus = "pending"
            finalTitle = "等待完成"
        }

        return [
            enqueueStep,
            CollectorStep(key: "running", title: "开始执行", status: startStatus, at: startAt, detail: startDetail),
            CollectorStep(key: "finished", title: finalTitle, status: finalStatus, at: finishAt, detail: nil),
        ]
    }

    private static func formatCNTime(fromISO raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let isoWithFrac = ISO8601DateFormatter()
        isoWithFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]
        guard let date = isoWithFrac.date(from: raw) ?? isoPlain.date(from: raw) else {
            return nil
        }
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        fmt.dateFormat = "HH:mm:ss"
        return fmt.string(from: date)
    }

    public var effectiveTaskType: String {
        taskType ?? mode
    }

    public var displayTaskName: String {
        switch effectiveTaskType {
        case "daily_sync", "daily":
            return "每日增量"
        case "holder_sync":
            return "股东信息"
        case "etf_sync", "backfill_codes":
            return "单标的同步"
        case "market_daily_sync", "market":
            return "全市场 ETF"
        case "market_backfill_sync", "market_backfill":
            return "历史数据回补"
        case "watch_pool_sync":
            return "关注池同步"
        case "full_init", "init":
            return "全量初始化"
        case "deep_history_sync", "deep":
            return "深度历史"
        default:
            return effectiveTaskType.uppercased()
        }
    }

    public var statusDisplayTitle: String {
        switch status {
        case "pending":
            return "待开始"
        case "running":
            return "执行中"
        case "ok":
            return "成功"
        case "warning":
            return "含警告"
        case "error":
            return "失败"
        case "cancelled":
            return "已取消"
        default:
            return status
        }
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

// MARK: - v5 ETF Market (ETF 市场)

public enum RadarWorkspaceMode: String, CaseIterable, Identifiable, Sendable {
    case nationalTeam = "nationalTeam"
    case etfMarket = "etfMarket"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nationalTeam: return "ETF 国家队"
        case .etfMarket: return "ETF 市场"
        }
    }

    public var systemImage: String {
        switch self {
        case .nationalTeam: return "shield.lefthalf.filled"
        case .etfMarket: return "chart.bar.xaxis"
        }
    }
}

public struct MarketMeta: Codable, Sendable, Equatable {
    public let tradeDate: String
    public let prevTradeDate: String?
    public let numEtfs: Int
    public let numIndustries: Int
    public let excludedCount: Int?
    public let totalMarketValue: Double
    public let netFlow1dYuan: Double
    public let anomalyIndustryCount: Int
    public let generatedAtIso: String

    enum CodingKeys: String, CodingKey {
        case tradeDate = "trade_date"
        case prevTradeDate = "prev_trade_date"
        case numEtfs = "num_etfs"
        case numIndustries = "num_industries"
        case excludedCount = "excluded_count"
        case totalMarketValue = "total_market_value"
        case netFlow1dYuan = "net_flow_1d_yuan"
        case anomalyIndustryCount = "anomaly_industry_count"
        case generatedAtIso = "generated_at_iso"
    }
}

public struct MarketIndustryItem: Codable, Sendable, Equatable, Hashable, Identifiable {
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
    public let earliestTradeDate: String?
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
        case earliestTradeDate = "earliest_trade_date"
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

public struct MarketETFItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let code: String
    public let name: String
    public let exchange: String
    public let industry: String
    public let autoIndustry: String?
    public let industryOverride: String?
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
    public let isActive: Bool
    public let isExcluded: Bool
    public let earliestTradeDate: String?
    public let backfillStartDate: String?
    public let syncStatus: String
    public let syncError: String?

    public var id: String { code }

    enum CodingKeys: String, CodingKey {
        case code, name, exchange, industry, close
        case autoIndustry = "auto_industry"
        case industryOverride = "industry_override"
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
        case isActive = "is_active"
        case isExcluded = "is_excluded"
        case earliestTradeDate = "earliest_trade_date"
        case backfillStartDate = "backfill_start_date"
        case syncStatus = "sync_status"
        case syncError = "sync_error"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        exchange = try c.decodeIfPresent(String.self, forKey: .exchange) ?? "sh"
        industry = try c.decodeIfPresent(String.self, forKey: .industry) ?? "其他主题"
        autoIndustry = try c.decodeIfPresent(String.self, forKey: .autoIndustry)
        industryOverride = try c.decodeIfPresent(String.self, forKey: .industryOverride)
        indexName = try c.decodeIfPresent(String.self, forKey: .indexName) ?? ""
        close = try c.decodeIfPresent(Double.self, forKey: .close)
        totalShare = try c.decodeIfPresent(Double.self, forKey: .totalShare) ?? 0
        marketValue = try c.decodeIfPresent(Double.self, forKey: .marketValue) ?? 0
        deltaShare1d = try c.decodeIfPresent(Double.self, forKey: .deltaShare1d)
        deltaShare1dPct = try c.decodeIfPresent(Double.self, forKey: .deltaShare1dPct)
        estNetFlow1d = try c.decodeIfPresent(Double.self, forKey: .estNetFlow1d)
        deltaShare5dPct = try c.decodeIfPresent(Double.self, forKey: .deltaShare5dPct)
        deltaShare20dPct = try c.decodeIfPresent(Double.self, forKey: .deltaShare20dPct)
        sparkline10d = try c.decodeIfPresent([Double].self, forKey: .sparkline10d) ?? []
        isAnomaly = try c.decodeIfPresent(Bool.self, forKey: .isAnomaly) ?? false
        anomalyTags = try c.decodeIfPresent([String].self, forKey: .anomalyTags) ?? []
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? true
        isExcluded = try c.decodeIfPresent(Bool.self, forKey: .isExcluded) ?? false
        earliestTradeDate = try c.decodeIfPresent(String.self, forKey: .earliestTradeDate)
        backfillStartDate = try c.decodeIfPresent(String.self, forKey: .backfillStartDate)
        syncStatus = try c.decodeIfPresent(String.self, forKey: .syncStatus) ?? "synced"
        syncError = try c.decodeIfPresent(String.self, forKey: .syncError)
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

public struct MarketSnapshot: Codable, Sendable, Equatable {
    public let meta: MarketMeta?
    public let industries: [MarketIndustryItem]
    public let etfs: [MarketETFItem]

    public init(
        meta: MarketMeta?,
        industries: [MarketIndustryItem],
        etfs: [MarketETFItem]
    ) {
        self.meta = meta
        self.industries = industries
        self.etfs = etfs
    }
}

public struct MarketMutationResponse: Codable, Sendable, Equatable {
    public let ok: Bool?
    public let code: String?
    public let name: String?
    public let industry: String?
    public let industryOverride: String?
    public let isExcluded: Bool?
    public let syncStatus: String?
    public let backfillTriggered: Bool?
    public let targetCount: Int?
    public let skippedCount: Int?
    public let batchCount: Int?
    public let startDate: String?
    public let taskId: Int?
    public let taskType: String?
    public let taskStatus: String?

    enum CodingKeys: String, CodingKey {
        case ok, code, name, industry
        case industryOverride = "industry_override"
        case isExcluded = "is_excluded"
        case syncStatus = "sync_status"
        case backfillTriggered = "backfill_triggered"
        case targetCount = "target_count"
        case skippedCount = "skipped_count"
        case batchCount = "batch_count"
        case startDate = "start_date"
        case taskId = "task_id"
        case taskType = "task_type"
        case taskStatus = "task_status"
    }
}

// MARK: - 历史数据回补范围 & 常用 ETF 行业目录

public enum MarketBackfillRange: String, CaseIterable, Identifiable, Sendable {
    case threeMonths = "近3个月"
    case sixMonths = "近6个月"
    case oneYear = "近1年"
    case threeYears = "近3年"
    case fiveYears = "近5年"
    case custom = "自定义"

    public var id: String { rawValue }
    public var title: String { rawValue }

    public static let minDateString = "2010-01-01"

    public static var minDate: Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let comps = DateComponents(year: 2010, month: 1, day: 1)
        return cal.date(from: comps) ?? Date(timeIntervalSince1970: 1262275200)
    }

    public func defaultDate(referenceDate: Date = Date()) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let minD = Self.minDate
        let candidate: Date
        switch self {
        case .threeMonths:
            candidate = cal.date(byAdding: .month, value: -3, to: referenceDate) ?? referenceDate
        case .sixMonths:
            candidate = cal.date(byAdding: .month, value: -6, to: referenceDate) ?? referenceDate
        case .oneYear:
            candidate = cal.date(byAdding: .year, value: -1, to: referenceDate) ?? referenceDate
        case .threeYears:
            candidate = cal.date(byAdding: .year, value: -3, to: referenceDate) ?? referenceDate
        case .fiveYears:
            candidate = cal.date(byAdding: .year, value: -5, to: referenceDate) ?? referenceDate
        case .custom:
            candidate = cal.date(byAdding: .year, value: -3, to: referenceDate) ?? minD
        }
        return max(candidate, minD)
    }

    public func startDateString(customDate: Date = Date(), referenceDate: Date = Date()) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let rawDate: Date = switch self {
        case .custom: max(customDate, Self.minDate)
        default: defaultDate(referenceDate: referenceDate)
        }
        let formatted = df.string(from: rawDate)
        return formatted < Self.minDateString ? Self.minDateString : formatted
    }
}

public enum ETFIndustryCatalog {
    public struct Entry: Identifiable, Hashable, Sendable {
        public let name: String
        public let keywords: [String]
        public var id: String { name }

        public init(name: String, keywords: [String]) {
            self.name = name
            self.keywords = keywords
        }
    }

    public static let ruleEntries: [Entry] = [
        Entry(name: "证券保险", keywords: ["券商", "证券", "保险", "非银", "金融科技", "证保"]),
        Entry(name: "银行", keywords: ["银行"]),
        Entry(name: "大金融", keywords: ["金融地产", "大金融", "金融"]),
        Entry(name: "房地产", keywords: ["地产", "房地产", "REIT", "reit"]),
        Entry(name: "债券货币", keywords: ["转债", "可转债", "国债", "政金债", "信用债", "公司债", "城投债", "短融", "国开债", "政策性金融债", "货币", "现金", "债ETF", "综合债", "地方债", "30年", "10年", "5年", "活跃债"]),
        Entry(name: "医药生物", keywords: ["医药", "生物", "医疗", "创新药", "疫苗", "中药", "器械", "CXO", "基因", "细胞", "养老产业", "大健康", "健康"]),
        Entry(name: "食品饮料", keywords: ["白酒", "食品", "饮料", "酒ETF", "乳业", "调味"]),
        Entry(name: "消费", keywords: ["消费", "家电", "免税", "旅游", "零售", "美容", "商贸", "纺织", "服装", "宠物"]),
        Entry(name: "农业", keywords: ["农业", "养殖", "畜牧", "种业", "种子", "生猪", "农牧", "乡村振兴"]),
        Entry(name: "半导体电子", keywords: ["半导体", "半导", "芯片", "集成电路", "电子", "面板", "存储", "消费电子", "光电"]),
        Entry(name: "计算机软件", keywords: ["计算机", "软件", "信创", "云计算", "大数据", "网络安全", "数字经济", "数据", "操作系统"]),
        Entry(name: "人工智能", keywords: ["人工智能", "AI", "算力", "智能", "机器人", "智慧"]),
        Entry(name: "通信", keywords: ["通信", "5G", "6G", "物联网"]),
        Entry(name: "传媒", keywords: ["传媒", "游戏", "影视", "文化", "动漫", "元宇宙", "教育", "出版"]),
        Entry(name: "新能源电力", keywords: ["新能源", "光伏", "电池", "锂电", "储能", "风电", "绿电", "碳中和", "氢能", "电力", "核电", "新能车", "电力设备"]),
        Entry(name: "汽车", keywords: ["汽车", "智能车", "车ETF", "整车", "汽零"]),
        Entry(name: "军工国防", keywords: ["军工", "国防", "航空", "航天", "兵器", "船舶"]),
        Entry(name: "有色金属", keywords: ["有色", "黄金", "稀土", "稀有", "金属", "铜", "锂矿", "金矿"]),
        Entry(name: "材料化工", keywords: ["化工", "化学", "新材料", "材料", "农化", "化纤"]),
        Entry(name: "钢铁", keywords: ["钢铁", "钢ETF"]),
        Entry(name: "煤炭", keywords: ["煤炭", "煤ETF"]),
        Entry(name: "石油石化", keywords: ["石油", "油气", "能源化工", "石化"]),
        Entry(name: "机械制造", keywords: ["机械", "高端装备", "工程机械", "智能制造", "工业母机", "专精特新", "先进制造", "装备"]),
        Entry(name: "建筑建材", keywords: ["建筑", "建材", "水泥", "基建", "工程"]),
        Entry(name: "电力设备", keywords: ["输配电", "特高压", "电网"]),
        Entry(name: "交通运输", keywords: ["交运", "运输", "物流", "航运", "港口", "铁路", "交通"]),
        Entry(name: "公用环保", keywords: ["环保", "水务", "公用", "燃气", "水利"]),
        Entry(name: "红利策略", keywords: ["红利", "股息", "低波", "价值", "质量", "现金流"]),
        Entry(name: "央国企", keywords: ["央企", "国企", "国资", "国新"]),
        Entry(name: "区域主题", keywords: ["长三角", "粤港澳", "大湾区", "一带一路", "雄安", "自贸"]),
    ]

    public static let commodityKeywords = ["原油", "豆粕", "白银", "商品", "能源化工品"]
    public static let overseasKeywords = [
        "恒生", "港股", "H股", "纳斯达克", "纳指", "标普", "日经", "德国",
        "法国", "美国", "中概", "亚太", "东南亚", "越南", "印度", "海外",
        "沙特", "日本", "英国", "全球",
    ]
    public static let broadKeywords = [
        "沪深300", "上证50", "上证180", "上证380", "上证综指", "上证指数",
        "中证500", "中证800", "中证100", "中证1000", "中证2000", "中证A500",
        "中证A50", "中证A100", "中证全指", "中证综指", "科创50", "科创100",
        "科创200", "科创综指", "创业板", "深证100", "深证成指", "深证综指",
        "MSCI", "国证2000", "国证1000", "双创", "380", "180", "100ETF",
        "50ETF", "300ETF", "500ETF", "1000ETF", "A50", "A500", "A100",
        "巨潮", "综指", "全指", "超大盘", "大盘", "中盘", "小盘", "价值",
        "科创", "科创板", "300", "500", "800", "1000", "2000", "50AH",
    ]

    public static let allEntries: [Entry] =
        [Entry(name: "宽基", keywords: broadKeywords)]
        + ruleEntries
        + [
            Entry(name: "商品", keywords: commodityKeywords),
            Entry(name: "海外QDII", keywords: overseasKeywords),
            Entry(name: "其他主题", keywords: ["其他"]),
        ]

    public static func classify(name: String, indexName: String = "") -> String {
        let text = "\(name) \(indexName)"
        for entry in ruleEntries {
            for kw in entry.keywords where text.contains(kw) {
                return entry.name
            }
        }
        for kw in commodityKeywords where text.contains(kw) {
            return "商品"
        }
        for kw in overseasKeywords where text.contains(kw) {
            return "海外QDII"
        }
        for kw in broadKeywords where text.contains(kw) {
            return "宽基"
        }
        return "其他主题"
    }

    public static func search(query: String, extraIndustries: [String] = []) -> [Entry] {
        var merged = allEntries
        var seen = Set(allEntries.map(\.name))
        for raw in extraIndustries {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                merged.append(Entry(name: trimmed, keywords: []))
            }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return merged }
        return merged.filter { entry in
            entry.name.localizedCaseInsensitiveContains(q)
                || entry.keywords.contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }
}
