import WidgetKit
import Foundation

public struct RadarWidgetEntry: TimelineEntry, Sendable {
    public let date: Date
    public let family: WidgetFamily
    public let configuration: SelectRadarTargetIntent
    public let signals: WidgetSignals
    public let isLiveData: Bool
}

public struct RadarTimelineProvider: AppIntentTimelineProvider {
    public static let widgetCacheKey = "widget_signals_v1"

    private let client = SupabaseClient()
    private let cache = DiskCacheStore(directoryName: "MeowTickWidgetCache")

    public init() {}

    public func placeholder(in context: Context) -> RadarWidgetEntry {
        let signals = SeedDataLoader.loadWidgetSignals() ?? emptySignals()
        return RadarWidgetEntry(
            date: Date(),
            family: context.family,
            configuration: SelectRadarTargetIntent(),
            signals: signals,
            isLiveData: false
        )
    }

    public func snapshot(for configuration: SelectRadarTargetIntent, in context: Context) async -> RadarWidgetEntry {
        let (signals, isLive) = await resolveSignals()
        return RadarWidgetEntry(
            date: Date(),
            family: context.family,
            configuration: configuration,
            signals: signals,
            isLiveData: isLive
        )
    }

    public func timeline(for configuration: SelectRadarTargetIntent, in context: Context) async -> Timeline<RadarWidgetEntry> {
        let (signals, isLive) = await resolveSignals()
        let entry = RadarWidgetEntry(
            date: Date(),
            family: context.family,
            configuration: configuration,
            signals: signals,
            isLiveData: isLive
        )
        let nextUpdate = Self.nextBeijingRefreshDate(after: Date())
        return Timeline(entries: [entry], policy: .after(nextUpdate))
    }

    private func resolveSignals() async -> (WidgetSignals, Bool) {
        if SupabaseConfig.current().isConfigured {
            if let live = try? await client.fetchWidgetSignals() {
                try? await cache.save(live, key: Self.widgetCacheKey)
                return (live, true)
            }
        }
        if let cached = await cache.load(WidgetSignals.self, key: Self.widgetCacheKey) {
            return (cached, false)
        }
        return (SeedDataLoader.loadWidgetSignals() ?? emptySignals(), false)
    }

    private func emptySignals() -> WidgetSignals {
        WidgetSignals(
            tradeDate: nil,
            generatedAtIso: nil,
            totalNtValue: 0,
            netFlow1dYuan: 0,
            topAnomalies: [],
            industryBriefs: [],
            etfSignals: []
        )
    }

    /// 对齐北京时间盘后更新窗口：09:35, 10:20, 11:00, 11:45, 21:00
    public static func nextBeijingRefreshDate(after now: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

        let slots: [(hour: Int, minute: Int)] = [
            (9, 35), (10, 20), (11, 0), (11, 45), (21, 0)
        ]
        for slot in slots {
            if let candidate = cal.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: now),
               candidate > now.addingTimeInterval(60) {
                return candidate
            }
        }
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(3600 * 6)
        return cal.date(bySettingHour: 9, minute: 35, second: 0, of: tomorrow) ?? now.addingTimeInterval(3600 * 6)
    }
}
