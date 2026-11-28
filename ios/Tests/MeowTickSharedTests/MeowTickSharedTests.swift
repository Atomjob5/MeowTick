import Foundation
import Testing
@testable import MeowTickShared

@Suite("MeowTick Shared Layer Tests")
struct MeowTickSharedTests {

    @Test("SeedSnapshot.json decodes all 52 ETFs and 19 industries")
    func seedSnapshotDecodes() {
        let snapshot = SeedDataLoader.loadSnapshot()
        #expect(snapshot != nil)
        guard let snapshot else { return }

        #expect(snapshot.meta?.tradeDate == "2026-11-26")
        #expect(snapshot.meta?.numNtEtfs == 52)
        #expect(snapshot.meta?.numIndustries == 19)
        #expect(snapshot.etfBriefs.count == 52)
        #expect(snapshot.industries.count == 19)
        #expect(snapshot.recentRuns16.count == 16)

        let totalVal = snapshot.meta?.totalNtValue ?? 0
        #expect(totalVal > 1.28e12 && totalVal < 1.29e12)

        let widget = SeedDataLoader.loadWidgetSignals()
        #expect(widget != nil)
        #expect((widget?.topAnomalies.count ?? 0) >= 3)
        #expect(widget?.etfSignals.count == 52)
    }

    @Test("Institution filtering computes accurate sub-totals")
    func institutionFilteringMath() {
        let snapshot = SeedDataLoader.loadSnapshot()!
        let etf300 = snapshot.etfBriefs.first { $0.code == "510300" }!
        let total = etf300.ntValue(for: .all)
        let huijin = etf300.ntValue(for: .huijin)
        let huijinAM = etf300.ntValue(for: .huijinAM)
        let ssf = etf300.ntValue(for: .ssf)

        #expect(huijin > 0)
        #expect(huijinAM > 0)
        #expect(ssf == 0)
        #expect(abs((huijin + huijinAM) - total) < 1.0)
    }

    @Test("CNFormatter formats Yuan, Shares, and Dates accurately")
    func formatterChecks() {
        #expect(CNFormatter.formatYuan(1.284e12) == "¥1.28万亿")
        #expect(CNFormatter.formatYuan(68.5e8, signed: true) == "+68.50亿")
        #expect(CNFormatter.formatShares(5.61e10) == "561.00亿份")
        #expect(CNFormatter.formatShares(-2.85e8, signed: true) == "-2.85亿份")
        #expect(CNFormatter.shortDate("2026-11-26") == "11-26")
        #expect(CNFormatter.slashDate("2026-11-26") == "11/26")

        let since1M = CNFormatter.sinceDateString(for: .oneMonth, from: "2026-11-26")
        #expect(since1M == "2026-10-26")
        let since3Y = CNFormatter.sinceDateString(for: .threeYears, from: "2026-11-26")
        #expect(since3Y == "2023-11-26")
        let since5Y = CNFormatter.sinceDateString(for: .fiveYears, from: "2026-11-26")
        #expect(since5Y == "2021-11-25")
        #expect(CNFormatter.sinceDateString(for: .all, from: "2026-11-26") == nil)
    }

    @Test("DeepLink round-trips URLs with Chinese industry names")
    func deepLinkRoundTrip() {
        let etfLink = DeepLink.etf(code: "510300")
        #expect(DeepLink.parse(etfLink.url) == .etf(code: "510300"))

        let indLink = DeepLink.industry(name: "医药生物")
        #expect(DeepLink.parse(indLink.url) == .industry(name: "医药生物"))

        #expect(DeepLink.parse(URL(string: "meowtick://radar")!) == .radar)
        #expect(DeepLink.parse(URL(string: "https://example.com")!) == nil)
    }

    @Test("DiskCacheStore saves, loads, measures, and clears atomically")
    func diskCacheRoundTrip() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("meowtick_test_\(UUID().uuidString)", isDirectory: true)
        let store = DiskCacheStore(directoryName: "CacheUnit", customRoot: tmp)
        let snapshot = SeedDataLoader.loadSnapshot()!

        try await store.save(snapshot, key: "radar_snapshot")
        let loaded = await store.load(RadarSnapshot.self, key: "radar_snapshot")
        #expect(loaded == snapshot)

        let bytes = await store.totalCacheBytes()
        #expect(bytes > 10_000)

        try await store.clearAll()
        let afterClear = await store.load(RadarSnapshot.self, key: "radar_snapshot")
        #expect(afterClear == nil)
        try? FileManager.default.removeItem(at: tmp)
    }

    @Test("ETFIndustryCatalog classifies abbreviations and searches keywords")
    func industryCatalogAndHistoryRange() {
        #expect(ETFIndustryCatalog.classify(name: "半导设备") == "半导体电子")
        #expect(ETFIndustryCatalog.classify(name: "中证500ETF") == "宽基")
        #expect(ETFIndustryCatalog.classify(name: "恒生科技ETF") == "海外QDII")

        let hits = ETFIndustryCatalog.search(query: "芯片")
        #expect(hits.contains { $0.name == "半导体电子" })

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let ref = cal.date(from: DateComponents(year: 2026, month: 11, day: 28))!
        let early = cal.date(from: DateComponents(year: 2012, month: 5, day: 1))!

        #expect(WatchHistoryRange.oneMonth.startDateString(referenceDate: ref) == "2026-10-28")
        #expect(WatchHistoryRange.oneYear.startDateString(referenceDate: ref) == "2025-11-28")
        #expect(WatchHistoryRange.all.startDateString(referenceDate: ref) == "2016-01-01")
        #expect(WatchHistoryRange.custom.startDateString(customDate: early, referenceDate: ref) == "2016-01-01")
    }
}
