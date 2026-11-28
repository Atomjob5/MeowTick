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

struct TrendsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var mode: TrendsMode = .dailyShare
    @State private var freq: ResampleFreq = .weekly
    @State private var range: ChartRange = .oneYear
    @State private var selectedIndustries: [String] = []
    @State private var dailySeriesMap: [String: [IndustryDailyPoint]] = [:]
    @State private var periodRows: [IndustryHolderPeriod] = []
    @State private var selectedIndex: Int?
    @State private var focusedSeries: String?
    @State private var isLoading = false

    private var isWatchMode: Bool {
        prefs.workspaceMode == .watchPool
    }

    private var availableIndustries: [IndustryItem] {
        isWatchMode ? watchStore.industryItems : store.snapshot.industries
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar
                if !isWatchMode {
                    modeSegmented
                }
                industryPickerStrip
                chartCard
                summaryListCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationBarHidden(true)
        .task(id: "\(prefs.workspaceMode.rawValue)-\(mode.rawValue)-\(range.rawValue)-\(selectedIndustries.joined(separator: ","))") {
            let validSet = Set(availableIndustries.map(\.industry))
            if selectedIndustries.isEmpty || selectedIndustries.allSatisfy({ !validSet.contains($0) }) {
                selectedIndustries = Array(availableIndustries.prefix(4).map(\.industry))
            } else {
                selectedIndustries = selectedIndustries.filter { validSet.contains($0) }
            }
            if isWatchMode && mode != .dailyShare {
                mode = .dailyShare
            }
            selectedIndex = nil
            await loadChartData()
        }
    }

    private var headerBar: some View {
        HStack {
            Text("走势")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            Spacer()
            if isWatchMode {
                Text("ETF 关注 · 行业总份额")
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
                        selectedIndex = nil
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
            if mode == .dailyShare {
                HStack(spacing: 8) {
                    HStack(spacing: 0) {
                        ForEach(ResampleFreq.allCases) { f in
                            let active = freq == f
                            Button {
                                freq = f
                                selectedIndex = nil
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
            } else if isWatchMode || mode == .dailyShare {
                dailyMultiLineChart
            } else {
                periodMultiLineChart
            }

            if isWatchMode || mode == .dailyShare {
                ChartRangeBar(selection: $range)
            }
        }
        .padding(16)
        .airyCard(cornerRadius: 22)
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

    private var dailyChartPoints: [ChartSeriesPoint] {
        var out: [ChartSeriesPoint] = []
        for ind in selectedIndustries {
            let raw = (dailySeriesMap[ind] ?? []).compactMap { pt -> (String, Double)? in
                guard let sh = pt.totalShare else { return nil }
                return (pt.tradeDate, sh / 1e8)
            }
            let resampled = resample(raw, freq: freq)
            for (d, v) in resampled {
                out.append(ChartSeriesPoint(id: "\(ind)-\(d)", series: ind, date: d, valueYi: v))
            }
        }
        return out
    }

    private var periodChartPoints: [ChartSeriesPoint] {
        periodRows.compactMap { row in
            guard let amt = row.ntAmount else { return nil }
            return ChartSeriesPoint(
                id: "\(row.industry)-\(row.reportDate)",
                series: row.industry,
                date: row.reportDate,
                valueYi: amt / 1e8
            )
        }
    }

    @ViewBuilder
    private var dailyMultiLineChart: some View {
        let pts = dailyChartPoints
        if pts.isEmpty {
            Text("暂无日频总份额数据")
                .font(.system(size: 12.5))
                .foregroundStyle(MeowTheme.ink3(scheme))
                .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            multiLineChartView(pts: pts)
        }
    }

    @ViewBuilder
    private var periodMultiLineChart: some View {
        let pts = periodChartPoints
        if pts.isEmpty {
            Text(SupabaseConfig.current().isConfigured ? "暂无报告期序列数据" : "配置 Supabase 后可查看 2006 年至今完整报告期点位序列")
                .font(.system(size: 12.5))
                .foregroundStyle(MeowTheme.ink3(scheme))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            multiLineChartView(pts: pts)
        }
    }

    private func multiLineChartView(pts: [ChartSeriesPoint]) -> some View {
        let dates = Array(Set(pts.map(\.date))).sorted()
        let dateIndexMap = Dictionary(uniqueKeysWithValues: dates.enumerated().map { ($1, $0) })
        let indexedPts = pts.compactMap { pt -> IndexedSeriesPoint? in
            guard let idx = dateIndexMap[pt.date] else { return nil }
            return IndexedSeriesPoint(
                id: pt.id,
                series: pt.series,
                date: pt.date,
                xIndex: idx,
                valueYi: pt.valueYi
            )
        }
        let xTicks = ChartAxisHelper.alipayTicks(count: dates.count)
        let activeIdx = selectedIndex.map { min(max($0, 0), max(0, dates.count - 1)) }
        let pointsAtActive = activeIdx.map { idx in indexedPts.filter { $0.xIndex == idx } } ?? []
        let targetSeries = focusedSeries.flatMap { name in
            pointsAtActive.contains { $0.series == name } ? name : nil
        } ?? selectedIndustries.first
        let activePoint = pointsAtActive.first { $0.series == targetSeries } ?? pointsAtActive.first
        let accentColor: Color = {
            if let s = activePoint?.series, let sIdx = selectedIndustries.firstIndex(of: s) {
                return MeowTheme.chartPalette[sIdx % MeowTheme.chartPalette.count]
            }
            return MeowTheme.sage(scheme)
        }()

        return Chart(indexedPts) { pt in
            LineMark(
                x: .value("序号", pt.xIndex),
                y: .value("份额(亿)", pt.valueYi),
                series: .value("行业", pt.series)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))
            .foregroundStyle(by: .value("行业", pt.series))

            if let activePoint {
                RuleMark(x: .value("选中X", activePoint.xIndex))
                    .foregroundStyle(accentColor.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                RuleMark(y: .value("选中Y", activePoint.valueYi))
                    .foregroundStyle(accentColor.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if pt.id == activePoint.id {
                    PointMark(
                        x: .value("序号", activePoint.xIndex),
                        y: .value("份额(亿)", activePoint.valueYi)
                    )
                    .symbolSize(56)
                    .foregroundStyle(accentColor)
                }
            }
        }
        .chartForegroundStyleScale(
            domain: selectedIndustries,
            range: selectedIndustries.indices.map { MeowTheme.chartPalette[$0 % MeowTheme.chartPalette.count] }
        )
        .chartXScale(domain: 0...max(1, dates.count - 1))
        .sensoryFeedback(.selection, trigger: activeIdx)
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
                selectedIndex: $selectedIndex,
                datesCount: dates.count,
                activeIndex: activePoint?.xIndex,
                activeDateText: activePoint.map { ChartAxisHelper.axisDateLabel($0.date) },
                activeYValue: activePoint?.valueYi,
                activeYText: activePoint.map { String(format: "%.1f亿", $0.valueYi) },
                accentColor: accentColor
            ) { location, rect, chartProxy, idx in
                let localY = location.y - rect.minY
                if let hoveredVal = chartProxy.value(atY: localY, as: Double.self) {
                    let candidates = indexedPts.filter { $0.xIndex == idx }
                    if let nearest = candidates.min(by: { abs($0.valueYi - hoveredVal) < abs($1.valueYi - hoveredVal) }) {
                        focusedSeries = nearest.series
                    }
                }
            }
        }
        .frame(height: 214)
    }

    private var summaryListCard: some View {
        let dates = Array(Set(dailyChartPoints.map(\.date))).sorted()
        let activeDate: String? = selectedIndex.flatMap { idx in
            guard !dates.isEmpty else { return nil }
            let clamped = min(max(idx, 0), dates.count - 1)
            return dates[clamped]
        }

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(selectedIndustries.enumerated()), id: \.element) { idx, indName in
                let item = isWatchMode ? watchStore.industryItem(named: indName) : store.industryItem(named: indName)
                if let item {
                    if idx > 0 {
                        Divider().overlay(MeowTheme.hairline(scheme, style: themeStyle)).padding(.horizontal, 15)
                    }
                    let pointAtDate = activeDate.flatMap { d in
                        dailyChartPoints.first { $0.series == indName && $0.date == d }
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
                            if let p = pointAtDate {
                                Text(String(format: "%.1f亿份", p.valueYi))
                                    .meowNumeric(13.5, weight: .semibold)
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text("\(ChartAxisHelper.axisDateLabel(p.date)) 总份额")
                                    .meowNumeric(11, weight: .medium)
                                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                            } else {
                                Text(CNFormatter.formatShares(item.totalShare))
                                    .meowNumeric(13.5, weight: .semibold)
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text("\(isWatchMode ? "占关注池" : "国家队占比") \(CNFormatter.formatPercent(item.ntRatio))")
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

    private func toggleIndustry(_ name: String) {
        selectedIndex = nil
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
        guard !selectedIndustries.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }

        if isWatchMode || mode == .dailyShare {
            var nextMap: [String: [IndustryDailyPoint]] = [:]
            for ind in selectedIndustries {
                if isWatchMode {
                    nextMap[ind] = await watchStore.loadIndustryDailyTrends(industry: ind, range: range)
                } else {
                    nextMap[ind] = await store.loadIndustryDailyTrends(industry: ind, range: range)
                }
            }
            dailySeriesMap = nextMap
        } else {
            periodRows = await store.loadIndustryHolderPeriods(industries: selectedIndustries)
        }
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
