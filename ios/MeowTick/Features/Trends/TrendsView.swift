import SwiftUI
import Charts

private enum TrendsMode: String, CaseIterable, Identifiable {
    case dailyShare = "行业总份额"
    case holderPeriods = "报告期持仓"
    var id: String { rawValue }
}

private enum ResampleFreq: String, CaseIterable, Identifiable {
    case daily = "日"
    case weekly = "周"
    case monthly = "月"
    var id: String { rawValue }
}

private struct ChartSeriesPoint: Identifiable {
    let id: String
    let series: String
    let date: String
    let valueYi: Double
}

private struct IndexedSeriesPoint: Identifiable {
    let id: String
    let series: String
    let date: String
    let xIndex: Int
    let valueYi: Double
}

private struct PreparedTrendsData {
    let dates: [String]
    let seriesDomain: [String]
    let indexedPts: [IndexedSeriesPoint]
    let pointsByXIndex: [Int: [IndexedSeriesPoint]]
    let pointMap: [String: [String: Double]]

    static let empty = PreparedTrendsData(dates: [], seriesDomain: [], indexedPts: [], pointsByXIndex: [:], pointMap: [:])
}

struct TrendsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(MarketStore.self) private var marketStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var mode: TrendsMode = .dailyShare
    @State private var freq: ResampleFreq = .weekly
    @State private var range: ChartRange = .oneYear
    @State private var selectedIndustries: [String] = []
    @State private var dailySeriesMap: [String: [IndustryDailyPoint]] = [:]
    @State private var periodRows: [IndustryHolderPeriod] = []
    @State private var preparedData: PreparedTrendsData = .empty
    @State private var scrub = ChartScrubState()
    @State private var isLoading = false
    @State private var loadGeneration = 0

    private var isMarketMode: Bool {
        prefs.workspaceMode == .etfMarket
    }

    private var availableIndustries: [IndustryItem] {
        isMarketMode ? marketStore.industryItems : store.snapshot.industries
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar
                if !isMarketMode {
                    modeSegmented
                }
                industryPickerStrip
                chartCard
                TrendsSummaryListCard(
                    selectedIndustries: selectedIndustries,
                    dates: preparedData.dates,
                    pointMap: preparedData.pointMap,
                    scrub: scrub,
                    isMarketMode: isMarketMode,
                    isHolderPeriodsMode: !isMarketMode && mode == .holderPeriods
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationBarHidden(true)
        .task(id: "\(prefs.workspaceMode.rawValue)-\(mode.rawValue)-\(range.rawValue)-\(selectedIndustries.joined(separator: ","))") {
            let validSet = Set(availableIndustries.map(\.industry))
            let normalized: [String]
            if selectedIndustries.isEmpty || selectedIndustries.allSatisfy({ !validSet.contains($0) }) {
                normalized = Array(availableIndustries.prefix(4).map(\.industry))
            } else {
                normalized = selectedIndustries.filter { validSet.contains($0) }
            }
            if normalized != selectedIndustries {
                selectedIndustries = normalized
                return
            }
            if isMarketMode && mode != .dailyShare {
                mode = .dailyShare
                return
            }
            scrub.clear()
            await loadChartData()
        }
        .onChange(of: freq) { _, _ in
            scrub.clear()
            rebuildPreparedData()
        }
        .onChange(of: mode) { _, _ in
            scrub.clear()
            rebuildPreparedData()
        }
    }

    private var headerBar: some View {
        HStack {
            Text("走势")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            Spacer()
            if isMarketMode {
                Text("ETF 市场 · 行业总份额")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))
            }
        }
    }

    private var modeSegmented: some View {
        HStack(spacing: 0) {
            ForEach(TrendsMode.allCases) { m in
                let isActive = mode == m
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        mode = m
                        scrub.clear()
                    }
                } label: {
                    Text(m.rawValue)
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink2(scheme, style: themeStyle))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isActive ? MeowTheme.bgSurface(scheme, style: themeStyle) : Color.clear)
                                .shadow(color: isActive ? Color(hex: 0x1A2B24, opacity: 0.06) : .clear, radius: 4, y: 2)
                        )
                }
                .buttonStyle(AiryPressButtonStyle())
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
        )
    }

    private var industryPickerStrip: some View {
        IndustrySelectionBar(
            industries: availableIndustries,
            selectedIndustries: selectedIndustries,
            maxSelection: 5
        ) { name in
            toggleIndustry(name)
        }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isMarketMode || mode == .dailyShare {
                HStack(spacing: 8) {
                    HStack(spacing: 0) {
                        ForEach(ResampleFreq.allCases) { f in
                            let active = freq == f
                            Button {
                                freq = f
                            } label: {
                                Text(f.rawValue)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink2(scheme, style: themeStyle))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(active ? MeowTheme.bgSurface(scheme, style: themeStyle) : Color.clear)
                                    )
                            }
                        }
                    }
                    .padding(2.5)
                    .background(RoundedRectangle(cornerRadius: 10).fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle)))

                    Spacer()
                }
            }

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 210)
            } else if preparedData.indexedPts.isEmpty {
                if isMarketMode || mode == .dailyShare {
                    Text("暂无日频总份额数据")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MeowTheme.ink3(scheme))
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    Text(SupabaseConfig.current().isConfigured ? "暂无报告期序列数据" : "配置 Supabase 后可查看 2006 年至今完整报告期点位序列")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MeowTheme.ink3(scheme))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            } else {
                multiLineChartView(data: preparedData)
            }

            if isMarketMode || mode == .dailyShare {
                ChartRangeBar(selection: $range)
            }
        }
        .padding(16)
        .airyCard(cornerRadius: 22)
    }

    private func multiLineChartView(data: PreparedTrendsData) -> some View {
        let dates = data.dates
        let xTicks = ChartAxisHelper.alipayTicks(count: dates.count)
        let interp: InterpolationMethod = dates.count > 120 ? .linear : .catmullRom
        let industries = data.seriesDomain

        return Chart(data.indexedPts) { pt in
            LineMark(
                x: .value("序号", pt.xIndex),
                y: .value("份额(亿)", pt.valueYi),
                series: .value("行业", pt.series)
            )
            .interpolationMethod(interp)
            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))
            .foregroundStyle(by: .value("行业", pt.series))
        }
        .chartForegroundStyleScale(
            domain: industries,
            range: industries.indices.map { MeowTheme.chartPalette[$0 % MeowTheme.chartPalette.count] }
        )
        .chartXScale(domain: 0...max(1, dates.count - 1))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: xTicks) { value in
                if let idx = value.as(Int.self), idx >= 0, idx < dates.count {
                    let anchor: UnitPoint = {
                        if idx == 0 { return .topLeading }
                        if idx == dates.count - 1 { return .topTrailing }
                        return .top
                    }()
                    AxisValueLabel(anchor: anchor) {
                        Text(ChartAxisHelper.axisDateLabel(dates[idx]))
                            .meowNumeric(10, weight: .regular)
                            .foregroundStyle(MeowTheme.ink3(scheme))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                    .foregroundStyle(MeowTheme.hairline(scheme))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(String(format: "%.0f亿", v))
                            .meowNumeric(10, weight: .regular)
                            .foregroundStyle(MeowTheme.ink3(scheme))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            ChartCrosshairOverlay(
                proxy: proxy,
                scrub: scrub,
                datesCount: dates.count,
                pointProvider: { idx, focused in
                    let pointsAtActive = data.pointsByXIndex[idx] ?? []
                    let targetSeries = focused.flatMap { name in
                        pointsAtActive.contains { $0.series == name } ? name : nil
                    } ?? industries.first
                    guard let pt = pointsAtActive.first(where: { $0.series == targetSeries }) ?? pointsAtActive.first else {
                        return nil
                    }
                    let accentColor: Color = {
                        if let sIdx = industries.firstIndex(of: pt.series) {
                            return MeowTheme.chartPalette[sIdx % MeowTheme.chartPalette.count]
                        }
                        return MeowTheme.sage(scheme)
                    }()
                    return ChartCrosshairPoint(
                        dateText: ChartAxisHelper.axisDateLabel(pt.date),
                        yValue: pt.valueYi,
                        yText: String(format: "%.1f亿", pt.valueYi),
                        accentColor: accentColor
                    )
                }
            ) { location, rect, chartProxy, idx in
                let localY = location.y - rect.minY
                if let hoveredVal = chartProxy.value(atY: localY, as: Double.self) {
                    let candidates = data.pointsByXIndex[idx] ?? []
                    if let nearest = candidates.min(by: { abs($0.valueYi - hoveredVal) < abs($1.valueYi - hoveredVal) }),
                       scrub.focusedSeries != nearest.series {
                        scrub.focusedSeries = nearest.series
                    }
                }
            }
        }
        .frame(height: 214)
        .transaction { $0.animation = nil }
    }

    private func toggleIndustry(_ name: String) {
        scrub.clear()
        if let idx = selectedIndustries.firstIndex(of: name) {
            if selectedIndustries.count > 1 {
                selectedIndustries.remove(at: idx)
            }
        } else {
            if selectedIndustries.count >= 5 {
                selectedIndustries.removeFirst()
            }
            selectedIndustries.append(name)
        }
    }

    private func loadChartData() async {
        loadGeneration += 1
        let generation = loadGeneration

        let targetIndustries = selectedIndustries
        let targetMode = mode
        let targetRange = range
        let targetMarketMode = isMarketMode

        guard !targetIndustries.isEmpty else {
            preparedData = .empty
            isLoading = false
            return
        }
        isLoading = true
        defer {
            if loadGeneration == generation {
                isLoading = false
            }
        }

        if targetMarketMode || targetMode == .dailyShare {
            var nextMap: [String: [IndustryDailyPoint]] = [:]
            for ind in targetIndustries {
                if Task.isCancelled || loadGeneration != generation { return }
                if targetMarketMode {
                    nextMap[ind] = await marketStore.loadIndustryDailyTrends(industry: ind, range: targetRange)
                } else {
                    nextMap[ind] = await store.loadIndustryDailyTrends(industry: ind, range: targetRange)
                }
            }
            if Task.isCancelled || loadGeneration != generation { return }
            dailySeriesMap = nextMap
        } else {
            let rows = await store.loadIndustryHolderPeriods(industries: targetIndustries)
            if Task.isCancelled || loadGeneration != generation { return }
            periodRows = rows
        }
        rebuildPreparedData()
    }

    private func rebuildPreparedData() {
        let activeIndustries = selectedIndustries
        let activeSet = Set(activeIndustries)
        var pts: [ChartSeriesPoint] = []

        if isMarketMode || mode == .dailyShare {
            for ind in activeIndustries {
                var dedupedRaw: [(String, Double)] = []
                var indexByDate: [String: Int] = [:]
                for pt in dailySeriesMap[ind] ?? [] {
                    guard let sh = pt.totalShare else { continue }
                    let valYi = sh / 1e8
                    if let existingIdx = indexByDate[pt.tradeDate] {
                        dedupedRaw[existingIdx] = (pt.tradeDate, valYi)
                    } else {
                        indexByDate[pt.tradeDate] = dedupedRaw.count
                        dedupedRaw.append((pt.tradeDate, valYi))
                    }
                }
                for (d, v) in resample(dedupedRaw, freq: freq) {
                    pts.append(ChartSeriesPoint(id: "\(ind)-\(d)", series: ind, date: d, valueYi: v))
                }
            }
        } else {
            var indexByKey: [String: Int] = [:]
            for row in periodRows {
                guard activeSet.contains(row.industry), let amt = row.ntAmount else { continue }
                let id = "\(row.industry)-\(row.reportDate)"
                let point = ChartSeriesPoint(
                    id: id,
                    series: row.industry,
                    date: row.reportDate,
                    valueYi: amt / 1e8
                )
                if let existingIdx = indexByKey[id] {
                    pts[existingIdx] = point
                } else {
                    indexByKey[id] = pts.count
                    pts.append(point)
                }
            }
        }

        guard !pts.isEmpty else {
            preparedData = .empty
            return
        }

        let dates = Array(Set(pts.map(\.date))).sorted()
        let dateIndexMap = Dictionary(uniqueKeysWithValues: dates.enumerated().map { ($1, $0) })
        var indexedPts: [IndexedSeriesPoint] = []
        indexedPts.reserveCapacity(pts.count)
        var pointMap: [String: [String: Double]] = [:]

        for pt in pts {
            guard let idx = dateIndexMap[pt.date] else { continue }
            indexedPts.append(
                IndexedSeriesPoint(
                    id: pt.id,
                    series: pt.series,
                    date: pt.date,
                    xIndex: idx,
                    valueYi: pt.valueYi
                )
            )
            pointMap[pt.series, default: [:]][pt.date] = pt.valueYi
        }

        var seriesDomain = activeIndustries
        let domainSet = Set(seriesDomain)
        for pt in indexedPts where !domainSet.contains(pt.series) {
            if !seriesDomain.contains(pt.series) {
                seriesDomain.append(pt.series)
            }
        }

        let pointsByXIndex = Dictionary(grouping: indexedPts, by: \.xIndex)
        preparedData = PreparedTrendsData(
            dates: dates,
            seriesDomain: seriesDomain,
            indexedPts: indexedPts,
            pointsByXIndex: pointsByXIndex,
            pointMap: pointMap
        )
    }

    private func resample(_ pts: [(String, Double)], freq: ResampleFreq) -> [(String, Double)] {
        guard freq != .daily, pts.count > 2 else { return pts }
        var buckets: [(key: String, date: String, val: Double)] = []
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let cal = Calendar(identifier: .iso8601)

        for (d, v) in pts {
            let bucketKey: String
            if freq == .monthly {
                bucketKey = String(d.prefix(7))
            } else if let dt = df.date(from: d) {
                let wk = cal.component(.weekOfYear, from: dt)
                let yr = cal.component(.yearForWeekOfYear, from: dt)
                bucketKey = "\(yr)-W\(wk)"
            } else {
                bucketKey = d
            }
            if let lastIdx = buckets.indices.last, buckets[lastIdx].key == bucketKey {
                buckets[lastIdx] = (bucketKey, d, v)
            } else {
                buckets.append((bucketKey, d, v))
            }
        }
        return buckets.map { ($0.date, $0.val) }
    }
}

private struct TrendsSummaryListCard: View {
    @Environment(RadarStore.self) private var store
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let selectedIndustries: [String]
    let dates: [String]
    let pointMap: [String: [String: Double]]
    let scrub: ChartScrubState
    let isMarketMode: Bool
    let isHolderPeriodsMode: Bool

    var body: some View {
        let activeDate: String? = scrub.selectedIndex.flatMap { idx in
            guard !dates.isEmpty else { return nil }
            let clamped = min(max(idx, 0), dates.count - 1)
            return dates[clamped]
        }

        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(selectedIndustries.enumerated()), id: \.element) { idx, indName in
                let item = isMarketMode ? marketStore.industryItem(named: indName) : store.industryItem(named: indName)
                if let item {
                    if idx > 0 {
                        Divider().overlay(MeowTheme.hairline(scheme, style: themeStyle)).padding(.horizontal, 15)
                    }
                    let valAtDate = activeDate.flatMap { d in
                        pointMap[indName]?[d].map { (d, $0) }
                    }
                    HStack {
                        Circle()
                            .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                            .frame(width: 8, height: 8)
                        Text(item.industry)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            if let (d, valYi) = valAtDate {
                                Text(String(format: "%.1f亿份", valYi))
                                    .meowNumeric(13.5, weight: .semibold)
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text("\(ChartAxisHelper.axisDateLabel(d)) \(isHolderPeriodsMode ? "报告期持仓" : "总份额")")
                                    .meowNumeric(11, weight: .medium)
                                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                            } else {
                                Text(CNFormatter.formatShares(item.totalShare))
                                    .meowNumeric(13.5, weight: .semibold)
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text("\(isMarketMode ? "占市场" : "国家队占比") \(CNFormatter.formatPercent(item.ntRatio))")
                                    .meowNumeric(11, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                }
            }
        }
        .airyCard(cornerRadius: 22)
    }
}
