import Foundation
import Observation

public enum SyncState: Equatable, Sendable {
    case seedOnly
    case syncing
    case live(latencyMs: Int)
    case offlineCached(reason: String)

    public var pillLabel: String {
        switch self {
        case .seedOnly: return "内置快照"
        case .syncing: return "同步中..."
        case .live: return "盘后更新"
        case .offlineCached: return "离线缓存"
        }
    }

    public var isHealthyLive: Bool {
        if case .live = self { return true }
        return false
    }
}

public struct FilteredHeroSummary: Sendable, Equatable {
    public let totalValue: Double
    public let etfCount: Int
    public let industryCount: Int
    public let netFlow1d: Double
}

public struct FilteredIndustryRow: Identifiable, Hashable, Sendable {
    public let item: IndustryItem
    public let filteredValue: Double
    public let filteredEtfCount: Int
    public let filteredAmount: Double

    public var id: String { item.industry }
}

public enum IndustrySortOption: String, CaseIterable, Identifiable, Sendable {
    case marketValue = "marketValue"
    case shareIncrement = "shareIncrement"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .marketValue: return "按持仓市值排序"
        case .shareIncrement: return "按持仓增量排序"
        }
    }
}

public enum IndustryDeltaMetric: String, CaseIterable, Identifiable, Sendable {
    case capitalFlow = "capitalFlow"
    case percent = "percent"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .capitalFlow: return "¥"
        case .percent: return "%"
        }
    }

    public var label: String {
        switch self {
        case .capitalFlow: return "增量资金"
        case .percent: return "较上日百分比"
        }
    }
}

@MainActor
@Observable
public final class RadarStore {
    public private(set) var snapshot: RadarSnapshot
    public private(set) var syncState: SyncState = .seedOnly
    public private(set) var isRefreshing = false
    public private(set) var lastLatencyMs: Int?
    public private(set) var cacheBytes: Int64 = 0
    public private(set) var lastErrorMessage: String?

    public var selectedInstitution: InstitutionFilter = .all
    public var industrySortOption: IndustrySortOption = .marketValue
    public var industryDeltaMetric: IndustryDeltaMetric = .capitalFlow

    private let client: SupabaseClient
    private let cache: DiskCacheStore

    private var etfSeriesCache: [String: [ETFDailyPoint]] = [:]
    private var etfHoldersCache: [String: ETFHoldersDetail] = [:]
    private var industryTrendCache: [String: [IndustryDailyPoint]] = [:]
    private var holderPeriodsCache: [IndustryHolderPeriod] = []
    private var collectorRunsCache: [CollectorRun]?
    private var activeRefreshTask: Task<Void, Never>?
    private var activeRefreshIsFull = false

    private static let snapshotCacheKey = "radar_snapshot_v1"

    public init(
        client: SupabaseClient = SupabaseClient(),
        cache: DiskCacheStore = .shared
    ) {
        self.client = client
        self.cache = cache
        self.snapshot = SeedDataLoader.loadSnapshot() ?? RadarSnapshot(
            meta: nil, industries: [], etfBriefs: [], recentRuns16: []
        )
    }

    public func resetConnection() async {
        await client.resetConnectionPool()
    }

    // MARK: - 3-Step Offline-First Boot & Refresh

    public func bootstrap() async {
        if let cached = await cache.load(RadarSnapshot.self, key: Self.snapshotCacheKey) {
            self.snapshot = cached
            self.syncState = .offlineCached(reason: "已加载本地缓存")
        }
        cacheBytes = await cache.totalCacheBytes()
        await refresh(forceFull: false)
    }

    public func refresh(forceFull: Bool = true) async {
        if let existing = activeRefreshTask {
            await existing.value
            if !forceFull || activeRefreshIsFull {
                return
            }
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh(forceFull: forceFull)
        }
        activeRefreshTask = task
        activeRefreshIsFull = forceFull
        await task.value
        if activeRefreshTask == task {
            activeRefreshTask = nil
            activeRefreshIsFull = false
        }
    }

    private func performRefresh(forceFull: Bool) async {
        let cfg = SupabaseConfig.current()
        guard cfg.isConfigured else {
            syncState = await cache.exists(key: Self.snapshotCacheKey)
                ? .offlineCached(reason: "未配置 Supabase")
                : .seedOnly
            lastErrorMessage = nil
            cacheBytes = await cache.totalCacheBytes()
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }
        if case .seedOnly = syncState {
            syncState = .syncing
        }
        lastErrorMessage = nil

        do {
            if !forceFull {
                // Step 2: Version probe (skipped on manual forceFull refresh)
                let (probe, probeMs) = try await client.probeMeta()
                lastLatencyMs = probeMs

                let currentMeta = snapshot.meta
                let hasLocal = await cache.exists(key: Self.snapshotCacheKey)
                let upToDate = hasLocal
                    && currentMeta?.tradeDate == probe.tradeDate
                    && currentMeta?.generatedAtIso == probe.generatedAtIso

                if upToDate {
                    syncState = .live(latencyMs: probeMs)
                    cacheBytes = await cache.totalCacheBytes()
                    return
                }
            }

            // Step 3: Fetch full lightweight snapshot (~30KB)
            let (fresh, fullMs) = try await client.fetchRadarSnapshot()
            self.snapshot = fresh
            self.lastLatencyMs = fullMs
            self.syncState = .live(latencyMs: fullMs)
            etfSeriesCache.removeAll()
            industryTrendCache.removeAll()
            holderPeriodsCache.removeAll()
            collectorRunsCache = nil
            try? await cache.save(fresh, key: Self.snapshotCacheKey)
            cacheBytes = await cache.totalCacheBytes()
        } catch {
            if SupabaseClient.isCancellation(error) {
                return
            }
            let msg = Self.friendlyErrorMessage(error)
            lastErrorMessage = msg
            syncState = .offlineCached(reason: msg)
            cacheBytes = await cache.totalCacheBytes()
        }
    }

    private static func friendlyErrorMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .networkConnectionLost:
                return "连接已断开，请检查网络或代理后重试"
            case .timedOut:
                return "连接 Supabase 超时，请稍后重试"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "无法连接 Supabase 服务器"
            case .notConnectedToInternet:
                return "当前无网络连接"
            default:
                return urlError.localizedDescription
            }
        }
        return error.localizedDescription
    }

    public func clearDiskCache() async {
        try? await cache.clearAll()
        etfSeriesCache.removeAll()
        etfHoldersCache.removeAll()
        industryTrendCache.removeAll()
        holderPeriodsCache.removeAll()
        collectorRunsCache = nil
        cacheBytes = 0
        if let seed = SeedDataLoader.loadSnapshot() {
            snapshot = seed
        }
        syncState = SupabaseConfig.current().isConfigured ? .seedOnly : .seedOnly
    }

    // MARK: - Live Institution Filtering

    public var heroSummary: FilteredHeroSummary {
        if selectedInstitution == .all {
            return FilteredHeroSummary(
                totalValue: snapshot.meta?.totalNtValue ?? snapshot.industries.reduce(0) { $0 + $1.ntValue },
                etfCount: snapshot.meta?.numNtEtfs ?? snapshot.etfBriefs.count,
                industryCount: snapshot.meta?.numIndustries ?? snapshot.industries.count,
                netFlow1d: snapshot.meta?.netFlow1dYuan ?? 0
            )
        }

        let matching = snapshot.etfBriefs.filter { $0.ntAmount(for: selectedInstitution) > 0 }
        let totalVal = matching.reduce(0.0) { $0 + $1.ntValue(for: selectedInstitution) }
        let industriesSet = Set(matching.map(\.industry))
        let flow = matching.reduce(0.0) { acc, e in
            guard let f = e.estNetFlow1d, e.ntAmount > 0 else { return acc }
            let weight = e.ntAmount(for: selectedInstitution) / e.ntAmount
            return acc + f * weight
        }
        return FilteredHeroSummary(
            totalValue: totalVal,
            etfCount: matching.count,
            industryCount: industriesSet.count,
            netFlow1d: flow
        )
    }

    public var anomalyIndustries: [IndustryItem] {
        let filteredNames = Set(filteredIndustries.map(\.item.industry))
        return snapshot.industries.filter { $0.isAnomaly && filteredNames.contains($0.industry) }
    }

    public var filteredIndustries: [FilteredIndustryRow] {
        if selectedInstitution == .all {
            return snapshot.industries.map {
                FilteredIndustryRow(
                    item: $0,
                    filteredValue: $0.ntValue,
                    filteredEtfCount: $0.numEtfs,
                    filteredAmount: $0.ntAmount
                )
            }
        }

        var byInd: [String: (val: Double, cnt: Int, amt: Double)] = [:]
        for etf in snapshot.etfBriefs {
            let amt = etf.ntAmount(for: selectedInstitution)
            guard amt > 0 else { continue }
            let val = etf.ntValue(for: selectedInstitution)
            let curr = byInd[etf.industry] ?? (0, 0, 0)
            byInd[etf.industry] = (curr.val + val, curr.cnt + 1, curr.amt + amt)
        }

        return snapshot.industries.compactMap { ind in
            guard let agg = byInd[ind.industry] else { return nil }
            return FilteredIndustryRow(
                item: ind,
                filteredValue: agg.val,
                filteredEtfCount: agg.cnt,
                filteredAmount: agg.amt
            )
        }
        .sorted { $0.filteredValue > $1.filteredValue }
    }

    public var sortedFilteredIndustries: [FilteredIndustryRow] {
        let rows = filteredIndustries
        switch industrySortOption {
        case .marketValue:
            return rows.sorted { lhs, rhs in
                if lhs.filteredValue != rhs.filteredValue {
                    return lhs.filteredValue > rhs.filteredValue
                }
                return lhs.item.displayOrder < rhs.item.displayOrder
            }
        case .shareIncrement:
            return rows.sorted { lhs, rhs in
                let lDelta: Double
                let rDelta: Double
                switch industryDeltaMetric {
                case .capitalFlow:
                    lDelta = lhs.item.estNetFlow1d ?? lhs.item.deltaShare1d ?? -Double.greatestFiniteMagnitude
                    rDelta = rhs.item.estNetFlow1d ?? rhs.item.deltaShare1d ?? -Double.greatestFiniteMagnitude
                case .percent:
                    lDelta = Self.effectiveDelta1dPct(for: lhs.item) ?? -Double.greatestFiniteMagnitude
                    rDelta = Self.effectiveDelta1dPct(for: rhs.item) ?? -Double.greatestFiniteMagnitude
                }
                if lDelta != rDelta {
                    return lDelta > rDelta
                }
                return lhs.filteredValue > rhs.filteredValue
            }
        }
    }

    public static func effectiveDelta1dPct(for item: IndustryItem) -> Double? {
        if let pct = item.deltaShare1dPct, pct.isFinite {
            return pct
        }
        if let d1 = item.deltaShare1d {
            let prev = item.totalShare - d1
            if prev > 0 {
                return (d1 / prev) * 100.0
            }
        }
        return nil
    }

    public func etfs(inIndustry industry: String) -> [ETFBrief] {
        snapshot.etfBriefs
            .filter { $0.industry == industry }
            .filter { selectedInstitution == .all || $0.ntAmount(for: selectedInstitution) > 0 }
            .sorted { $0.ntValue(for: selectedInstitution) > $1.ntValue(for: selectedInstitution) }
    }

    public func etf(code: String) -> ETFBrief? {
        snapshot.etfBriefs.first { $0.code == code }
    }

    public func industryItem(named name: String) -> IndustryItem? {
        snapshot.industries.first { $0.industry == name }
    }

    // MARK: - On-Demand Loaders (Series, Holders, Trends, Runs)

    public func loadETFDailySeries(code: String, range: ChartRange) async -> [ETFDailyPoint] {
        let tradeDate = snapshot.meta?.tradeDate ?? "2026-11-26"
        let since = CNFormatter.sinceDateString(for: range, from: tradeDate)

        if let cached = etfSeriesCache[code], !cached.isEmpty {
            let filtered = filterSeries(cached, since: since)
            if !filtered.isEmpty { return filtered }
        }

        let cacheKey = "etf_series_\(code)"
        if SupabaseConfig.current().isConfigured {
            do {
                let pts = try await client.fetchETFDailySeries(code: code, since: nil)
                if !pts.isEmpty {
                    etfSeriesCache[code] = pts
                    try? await cache.save(pts, key: cacheKey)
                    cacheBytes = await cache.totalCacheBytes()
                    return filterSeries(pts, since: since)
                }
            } catch {
                // fallback to disk cache / sparkline below
            }
        }

        if let disk = await cache.load([ETFDailyPoint].self, key: cacheKey) {
            etfSeriesCache[code] = disk
            return filterSeries(disk, since: since)
        }

        // Offline / seed fallback using 10-day sparkline
        if let brief = etf(code: code) {
            return syntheticPoints(code: code, sparkline: brief.sparkline10d, close: brief.close, endTradeDate: tradeDate)
        }
        return []
    }

    public func loadETFHolders(code: String) async -> [AllHolder] {
        if let cached = etfHoldersCache[code] {
            return cached.allHoldersJson
        }
        let cacheKey = "etf_holders_\(code)"
        if SupabaseConfig.current().isConfigured {
            do {
                let detail = try await client.fetchETFHolders(code: code)
                etfHoldersCache[code] = detail
                try? await cache.save(detail, key: cacheKey)
                return detail.allHoldersJson
            } catch {
                // fallback to disk or brief
            }
        }
        if let disk = await cache.load(ETFHoldersDetail.self, key: cacheKey) {
            etfHoldersCache[code] = disk
            return disk.allHoldersJson
        }
        if let brief = etf(code: code) {
            return brief.ntHoldersJson.enumerated().map { idx, h in
                AllHolder(rank: idx + 1, name: h.name, amount: h.amount, ratio: h.ratio, isNt: true)
            }
        }
        return []
    }

    public func loadIndustryDailyTrends(industry: String, range: ChartRange = .oneYear) async -> [IndustryDailyPoint] {
        let tradeDate = snapshot.meta?.tradeDate ?? "2026-11-26"
        let since = CNFormatter.sinceDateString(for: range, from: tradeDate)

        if let cached = industryTrendCache[industry], !cached.isEmpty {
            return filterIndustrySeries(cached, since: since)
        }

        let cacheKey = "ind_trend_\(industry)"
        if SupabaseConfig.current().isConfigured {
            do {
                let pts = try await client.fetchIndustryDailyTrends(industry: industry, since: nil)
                industryTrendCache[industry] = pts
                try? await cache.save(pts, key: cacheKey)
                return filterIndustrySeries(pts, since: since)
            } catch {
                // fallback
            }
        }

        if let disk = await cache.load([IndustryDailyPoint].self, key: cacheKey) {
            industryTrendCache[industry] = disk
            return filterIndustrySeries(disk, since: since)
        }

        if let item = industryItem(named: industry) {
            return syntheticIndustryPoints(item: item, endTradeDate: tradeDate)
        }
        return []
    }

    public func loadIndustryHolderPeriods(industries: [String]) async -> [IndustryHolderPeriod] {
        let cacheKey = "v_industry_holder_periods"
        if holderPeriodsCache.isEmpty {
            if SupabaseConfig.current().isConfigured {
                if let fetched = try? await client.fetchIndustryHolderPeriods(industry: nil), !fetched.isEmpty {
                    holderPeriodsCache = fetched
                    try? await cache.save(fetched, key: cacheKey)
                }
            }
            if holderPeriodsCache.isEmpty,
               let disk = await cache.load([IndustryHolderPeriod].self, key: cacheKey) {
                holderPeriodsCache = disk
            }
        }
        let targetSet = Set(industries)
        return holderPeriodsCache.filter { targetSet.contains($0.industry) }
    }

    public func loadCollectorRuns(force: Bool = false) async -> [CollectorRun] {
        if !force, let cached = collectorRunsCache, !cached.isEmpty {
            return cached
        }
        let page = await loadCollectorRunsPage(limit: 20, beforeId: nil)
        if !page.runs.isEmpty {
            return page.runs
        }
        return collectorRunsCache ?? snapshot.recentRuns16
    }

    public func loadCollectorRunsPage(limit: Int = 20, beforeId: Int? = nil) async -> (runs: [CollectorRun], fromRemote: Bool) {
        guard SupabaseConfig.current().isConfigured else {
            if beforeId == nil {
                return (collectorRunsCache ?? snapshot.recentRuns16, false)
            }
            return ([], false)
        }
        let task = Task { @MainActor [weak self] () -> [CollectorRun]? in
            guard let self else { return nil }
            return try? await self.client.fetchCollectorRuns(limit: limit, beforeId: beforeId)
        }
        if let rows = await task.value {
            if beforeId == nil, !rows.isEmpty {
                collectorRunsCache = rows
            }
            return (rows, true)
        }
        if beforeId == nil {
            return (collectorRunsCache ?? snapshot.recentRuns16, false)
        }
        return ([], false)
    }

    // MARK: - Private Helpers

    private func filterSeries(_ pts: [ETFDailyPoint], since: String?) -> [ETFDailyPoint] {
        guard let since else { return pts }
        return pts.filter { $0.tradeDate >= since }
    }

    private func filterIndustrySeries(_ pts: [IndustryDailyPoint], since: String?) -> [IndustryDailyPoint] {
        guard let since else { return pts }
        return pts.filter { $0.tradeDate >= since }
    }

    private func syntheticPoints(code: String, sparkline: [Double], close: Double?, endTradeDate: String) -> [ETFDailyPoint] {
        let dates = trailingDateStrings(count: sparkline.count, endDate: endTradeDate)
        return zip(dates, sparkline).map { d, sh in
            ETFDailyPoint(code: code, tradeDate: d, closePrice: close, totalShare: sh)
        }
    }

    private func syntheticIndustryPoints(item: IndustryItem, endTradeDate: String) -> [IndustryDailyPoint] {
        let dates = trailingDateStrings(count: item.sparkline10d.count, endDate: endTradeDate)
        return zip(dates, item.sparkline10d).map { d, sh in
            IndustryDailyPoint(
                industry: item.industry,
                tradeDate: d,
                totalShare: sh,
                numEtfs: item.numEtfs,
                dailyMembers: item.dailyMembers
            )
        }
    }

    private func trailingDateStrings(count: Int, endDate: String) -> [String] {
        guard count > 0 else { return [] }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let anchor = df.date(from: String(endDate.prefix(10))) ?? Date()
        return (0..<count).reversed().compactMap { offset in
            Calendar(identifier: .gregorian).date(byAdding: .day, value: -offset, to: anchor).map { df.string(from: $0) }
        }
    }
}

// MARK: - v5 ETF Market Store (ETF 市场)

@MainActor
@Observable
public final class MarketStore {
    public private(set) var snapshot = MarketSnapshot(meta: nil, industries: [], etfs: [])
    public private(set) var excludedETFs: [MarketETFItem] = []
    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var lastLatencyMs: Int?
    public private(set) var lastErrorMessage: String?
    public private(set) var hasAdminToken: Bool

    private let client: SupabaseClient
    private let cache: DiskCacheStore

    private var trendCache: [String: [IndustryDailyPoint]] = [:]
    private var etfSeriesCache: [String: [ETFDailyPoint]] = [:]
    private var activeRefreshTask: Task<Void, Never>?

    private static let snapshotCacheKey = "market_snapshot_v1"

    public init(
        client: SupabaseClient = SupabaseClient(),
        cache: DiskCacheStore = .shared
    ) {
        self.client = client
        self.cache = cache
        self.hasAdminToken = !AdminTokenStore.load().isEmpty
    }

    public func syncAdminTokenState() {
        hasAdminToken = !AdminTokenStore.load().isEmpty
    }

    public func resetConnection() async {
        await client.resetConnectionPool()
    }

    public func bootstrap() async {
        syncAdminTokenState()
        if let cached = await cache.load(MarketSnapshot.self, key: Self.snapshotCacheKey) {
            snapshot = cached
        }
        await refresh()
    }

    public func refresh() async {
        if let existing = activeRefreshTask {
            await existing.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh()
        }
        activeRefreshTask = task
        await task.value
        if activeRefreshTask == task {
            activeRefreshTask = nil
        }
    }

    private func performRefresh() async {
        guard SupabaseConfig.current().isConfigured else {
            lastErrorMessage = nil
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let (fresh, ms) = try await client.fetchMarketSnapshot()
            snapshot = fresh
            lastLatencyMs = ms
            lastErrorMessage = nil
            trendCache.removeAll()
            etfSeriesCache.removeAll()
            try? await cache.save(fresh, key: Self.snapshotCacheKey)
        } catch {
            if !SupabaseClient.isCancellation(error) {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func loadExcludedETFs() async {
        guard SupabaseConfig.current().isConfigured else { return }
        if let list = try? await client.fetchExcludedMarketETFs() {
            excludedETFs = list
        }
    }

    // MARK: - Computed View Projections

    public var activeIndustries: [MarketIndustryItem] {
        snapshot.industries.filter { $0.numEtfs > 0 }
    }

    public var industryItems: [IndustryItem] {
        activeIndustries.map { $0.asIndustryItem() }
    }

    public var anomalyIndustries: [IndustryItem] {
        activeIndustries
            .filter(\.isAnomaly)
            .map { $0.asIndustryItem() }
    }

    public func sortedIndustries(sort: IndustrySortOption, metric: IndustryDeltaMetric) -> [FilteredIndustryRow] {
        let rows = activeIndustries.map { ind in
            let item = ind.asIndustryItem()
            return FilteredIndustryRow(
                item: item,
                filteredValue: ind.marketValue,
                filteredEtfCount: ind.numEtfs,
                filteredAmount: ind.totalShare
            )
        }
        switch sort {
        case .marketValue:
            return rows.sorted { lhs, rhs in
                if lhs.filteredValue != rhs.filteredValue {
                    return lhs.filteredValue > rhs.filteredValue
                }
                return lhs.item.displayOrder < rhs.item.displayOrder
            }
        case .shareIncrement:
            return rows.sorted { lhs, rhs in
                let lDelta: Double
                let rDelta: Double
                switch metric {
                case .capitalFlow:
                    lDelta = lhs.item.estNetFlow1d ?? lhs.item.deltaShare1d ?? -Double.greatestFiniteMagnitude
                    rDelta = rhs.item.estNetFlow1d ?? rhs.item.deltaShare1d ?? -Double.greatestFiniteMagnitude
                case .percent:
                    lDelta = RadarStore.effectiveDelta1dPct(for: lhs.item) ?? -Double.greatestFiniteMagnitude
                    rDelta = RadarStore.effectiveDelta1dPct(for: rhs.item) ?? -Double.greatestFiniteMagnitude
                }
                if lDelta != rDelta {
                    return lDelta > rDelta
                }
                return lhs.filteredValue > rhs.filteredValue
            }
        }
    }

    public func industryItem(named name: String) -> IndustryItem? {
        snapshot.industries.first { $0.industry == name }?.asIndustryItem()
    }

    public func rawIndustry(named name: String) -> MarketIndustryItem? {
        snapshot.industries.first { $0.industry == name }
    }

    public func etfs(inIndustry industry: String) -> [ETFBrief] {
        snapshot.etfs
            .filter { $0.industry == industry }
            .sorted { $0.marketValue > $1.marketValue }
            .map { $0.asETFBrief() }
    }

    public func rawETFs(inIndustry industry: String) -> [MarketETFItem] {
        snapshot.etfs
            .filter { $0.industry == industry }
            .sorted { $0.marketValue > $1.marketValue }
    }

    public func rawETF(code: String) -> MarketETFItem? {
        snapshot.etfs.first { $0.code == code }
    }

    public func etf(code: String) -> ETFBrief? {
        snapshot.etfs.first { $0.code == code }?.asETFBrief()
    }

    public func loadIndustryDailyTrends(industry: String, range: ChartRange = .oneYear) async -> [IndustryDailyPoint] {
        let tradeDate = snapshot.meta?.tradeDate ?? "2026-11-27"
        let since = CNFormatter.sinceDateString(for: range, from: tradeDate)

        if let cached = trendCache[industry], !cached.isEmpty {
            return filterIndustrySeries(cached, since: since)
        }

        let cacheKey = "market_ind_trend_\(industry)"
        if SupabaseConfig.current().isConfigured {
            do {
                let pts = try await client.fetchMarketIndustryDailyTrends(industry: industry, since: nil)
                trendCache[industry] = pts
                try? await cache.save(pts, key: cacheKey)
                return filterIndustrySeries(pts, since: since)
            } catch {
                // fallback to disk
            }
        }
        if let disk = await cache.load([IndustryDailyPoint].self, key: cacheKey) {
            trendCache[industry] = disk
            return filterIndustrySeries(disk, since: since)
        }
        return []
    }

    public func loadETFDailySeries(code: String, range: ChartRange) async -> [ETFDailyPoint] {
        let tradeDate = snapshot.meta?.tradeDate ?? "2026-11-27"
        let since = CNFormatter.sinceDateString(for: range, from: tradeDate)

        if let cached = etfSeriesCache[code], !cached.isEmpty {
            let filtered = filterSeries(cached, since: since)
            if !filtered.isEmpty { return filtered }
        }

        let cacheKey = "etf_series_\(code)"
        if SupabaseConfig.current().isConfigured {
            do {
                let pts = try await client.fetchETFDailySeries(code: code, since: nil)
                if !pts.isEmpty {
                    etfSeriesCache[code] = pts
                    try? await cache.save(pts, key: cacheKey)
                    return filterSeries(pts, since: since)
                }
            } catch {
                // fallback
            }
        }
        if let disk = await cache.load([ETFDailyPoint].self, key: cacheKey) {
            etfSeriesCache[code] = disk
            return filterSeries(disk, since: since)
        }
        return []
    }

    // MARK: - Admin Token & Maintenance Mutations

    public func verifyAndSaveToken(_ rawToken: String) async throws {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SupabaseClientError.httpError(statusCode: 400, message: "口令不能为空")
        }
        isMutating = true
        defer { isMutating = false }
        let ok = try await client.verifyMarketAdminToken(trimmed)
        guard ok else {
            throw SupabaseClientError.httpError(statusCode: 401, message: "口令验证失败")
        }
        _ = AdminTokenStore.save(trimmed)
        hasAdminToken = true
    }

    public func clearAdminToken() {
        AdminTokenStore.clear()
        hasAdminToken = false
    }

    private func requireToken() throws -> String {
        let token = AdminTokenStore.load()
        guard !token.isEmpty else {
            hasAdminToken = false
            throw SupabaseClientError.httpError(statusCode: 401, message: "请先在「设置 → 维护口令」解锁")
        }
        return token
    }

    public func upsertIndustry(oldIndustry: String? = nil, industry: String) async throws {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        _ = try await client.upsertMarketIndustry(token: token, oldIndustry: oldIndustry, industry: industry)
        await refresh()
    }

    public func deleteIndustry(_ industry: String, migrateTo: String? = nil) async throws {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        _ = try await client.deleteMarketIndustry(token: token, industry: industry, migrateTo: migrateTo)
        await refresh()
    }

    public func reorderIndustries(_ ordered: [String]) async throws {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        _ = try await client.reorderMarketIndustries(token: token, orderedIndustries: ordered)
        await refresh()
    }

    public func overrideETFIndustry(
        code: String,
        industry: String?,
        resetToAuto: Bool = false
    ) async throws -> MarketMutationResponse {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        let res = try await client.overrideMarketETFIndustry(
            token: token,
            code: code,
            industry: industry,
            resetToAuto: resetToAuto
        )
        await refresh()
        return res
    }

    public func setETFExcluded(code: String, excluded: Bool) async throws {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        _ = try await client.setMarketETFExcluded(token: token, code: code, excluded: excluded)
        await refresh()
        await loadExcludedETFs()
    }

    public func enqueueBackfill(
        scope: String,
        code: String? = nil,
        industry: String? = nil,
        startDate: String
    ) async throws -> MarketMutationResponse {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        return try await client.enqueueMarketBackfill(
            token: token,
            scope: scope,
            code: code,
            industry: industry,
            startDate: startDate
        )
    }

    public func triggerSync(
        mode: String = "daily_sync",
        codes: [String] = [],
        startDate: String? = nil,
        force: Bool = false
    ) async throws -> MarketMutationResponse {
        let token = try requireToken()
        isMutating = true
        defer { isMutating = false }
        return try await client.triggerMarketSync(
            token: token,
            mode: mode,
            codes: codes,
            startDate: startDate,
            force: force
        )
    }

    private func filterSeries(_ pts: [ETFDailyPoint], since: String?) -> [ETFDailyPoint] {
        guard let since else { return pts }
        return pts.filter { $0.tradeDate >= since }
    }

    private func filterIndustrySeries(_ pts: [IndustryDailyPoint], since: String?) -> [IndustryDailyPoint] {
        guard let since else { return pts }
        return pts.filter { $0.tradeDate >= since }
    }
}
