import AppIntents
import Foundation

public enum WidgetRadarMode: String, AppEnum, Sendable {
    case topAnomalies = "topAnomalies"
    case industry = "industry"
    case etf = "etf"

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "盯盘模式"
    public static let caseDisplayRepresentations: [WidgetRadarMode: DisplayRepresentation] = [
        .topAnomalies: "全市场异动榜",
        .industry: "指定行业",
        .etf: "指定 ETF"
    ]
}

public struct IndustryEntity: AppEntity, Sendable {
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "行业"
    public static let defaultQuery = IndustryEntityQuery()

    public let id: String
    public let name: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct IndustryEntityQuery: EntityQuery, Sendable {
    public init() {}

    public func entities(for identifiers: [String]) async throws -> [IndustryEntity] {
        let all = await loadAllIndustries()
        let set = Set(identifiers)
        return all.filter { set.contains($0.id) }
    }

    public func suggestedEntities() async throws -> [IndustryEntity] {
        await loadAllIndustries()
    }

    public func defaultResult() async -> IndustryEntity? {
        await loadAllIndustries().first
    }

    private func loadAllIndustries() async -> [IndustryEntity] {
        if let cached = await DiskCacheStore(directoryName: "MeowTickWidgetCache")
            .load(WidgetSignals.self, key: RadarTimelineProvider.widgetCacheKey) {
            return cached.industryBriefs.map { IndustryEntity(id: $0.industry, name: $0.industry) }
        }
        if let seed = SeedDataLoader.loadWidgetSignals() {
            return seed.industryBriefs.map { IndustryEntity(id: $0.industry, name: $0.industry) }
        }
        return [IndustryEntity(id: "宽基", name: "宽基")]
    }
}

public struct ETFEntity: AppEntity, Sendable {
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "ETF 标的"
    public static let defaultQuery = ETFEntityQuery()

    public let id: String
    public let name: String
    public let industry: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(id) · \(industry)")
    }

    public init(id: String, name: String, industry: String) {
        self.id = id
        self.name = name
        self.industry = industry
    }
}

public struct ETFEntityQuery: EntityQuery, Sendable {
    public init() {}

    public func entities(for identifiers: [String]) async throws -> [ETFEntity] {
        let all = await loadAllETFs()
        let set = Set(identifiers)
        return all.filter { set.contains($0.id) }
    }

    public func suggestedEntities() async throws -> [ETFEntity] {
        await loadAllETFs()
    }

    public func defaultResult() async -> ETFEntity? {
        await loadAllETFs().first
    }

    private func loadAllETFs() async -> [ETFEntity] {
        if let cached = await DiskCacheStore(directoryName: "MeowTickWidgetCache")
            .load(WidgetSignals.self, key: RadarTimelineProvider.widgetCacheKey) {
            return cached.etfSignals.map { ETFEntity(id: $0.code, name: $0.name, industry: $0.industry) }
        }
        if let seed = SeedDataLoader.loadWidgetSignals() {
            return seed.etfSignals.map { ETFEntity(id: $0.code, name: $0.name, industry: $0.industry) }
        }
        return [ETFEntity(id: "510300", name: "300ETF", industry: "宽基")]
    }
}

public struct SelectRadarTargetIntent: WidgetConfigurationIntent, Sendable {
    public static let title: LocalizedStringResource = "配置喵票雷达"
    public static let description = IntentDescription("选择展示全市场异动榜、指定行业或指定 ETF。")

    @Parameter(title: "显示模式", default: .topAnomalies)
    public var mode: WidgetRadarMode

    @Parameter(title: "选择行业")
    public var industry: IndustryEntity?

    @Parameter(title: "选择 ETF")
    public var etf: ETFEntity?

    public init() {}

    public init(mode: WidgetRadarMode, industry: IndustryEntity? = nil, etf: ETFEntity? = nil) {
        self.mode = mode
        self.industry = industry
        self.etf = etf
    }
}
