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
    @Environment(\.colorScheme) private var scheme

    @State private var mode: TrendsMode = .dailyShare
    @State private var freq: ResampleFreq = .weekly
    @State private var range: ChartRange = .oneYear
    @State private var selectedIndustries: [String] = []
    @State private var dailySeriesMap: [String: [IndustryDailyPoint]] = [:]
    @State private var periodRows: [IndustryHolderPeriod] = []
    @State private var selectedDate: String?
    @State private var isLoading = false

    private var availableIndustries: [IndustryItem] {
        store.snapshot.industries
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar
                modeSegmented
                industryPickerStrip
                chartCard
                summaryListCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
        .navigationBarHidden(true)
        .task(id: "\(mode.rawValue)-\(range.rawValue)-\(selectedIndustries.joined(separator: ","))") {
            if selectedIndustries.isEmpty {
                selectedIndustries = Array(availableIndustries.prefix(4).map(\.industry))
            }
            await loadChartData()
        }
    }

    private var headerBar: some View {
        HStack {
            Text("走势")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(MeowTheme.ink1(scheme))
            Spacer()
            Text(mode == .dailyShare ? "真实日频总份额" : "点位准确报告期")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MeowTheme.ink2(scheme))
        }
    }

    private var modeSegmented: some View {
        HStack(spacing: 0) {
            ForEach(TrendsMode.allCases) { m in
                let isActive = mode == m
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        mode = m
                        selectedDate = nil
                    }
                } label: {
                    Text(m.rawValue)
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isActive ? MeowTheme.bgSurface(scheme) : Color.clear)
                                .shadow(color: isActive ? Color(hex: 0x1A2B24, opacity: 0.06) : .clear, radius: 4, y: 2)
                        )
                }
                .buttonStyle(AiryPressButtonStyle())
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(MeowTheme.bgSurfaceSoft(scheme))
        )
    }

    private var industryPickerStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(availableIndustries) { ind in
                    let isSelected = selectedIndustries.contains(ind.industry)
                    Button {
                        toggleIndustry(ind.industry)
                    } label: {
                        HStack(spacing: 5) {
                            if isSelected, let idx = selectedIndustries.firstIndex(of: ind.industry) {
                                Circle()
                                    .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                                    .frame(width: 6, height: 6)
                            }
                            Text(ind.industry)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? MeowTheme.ink1(scheme) : MeowTheme.ink2(scheme))
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(
                            Capsule()
                                .fill(isSelected ? MeowTheme.bgSurface(scheme) : MeowTheme.bgSurfaceSoft(scheme))
                                .overlay(
                                    Capsule().stroke(
                                        isSelected ? MeowTheme.sage(scheme).opacity(0.45) : Color.clear,
                                        lineWidth: 1
                                    )
                                )
                        )
                    }
                    .buttonStyle(AiryPressButtonStyle())
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.horizontal, -18)
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if mode == .dailyShare {
                HStack(spacing: 8) {
                    HStack(spacing: 0) {
                        ForEach(ResampleFreq.allCases) { f in
                            let active = freq == f
                            Button {
                                freq = f
                            } label: {
                                Text(f.rawValue)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(active ? MeowTheme.bgSurface(scheme) : Color.clear)
                                    )
                            }
                        }
                    }
                    .padding(2.5)
                    .background(RoundedRectangle(cornerRadius: 10).fill(MeowTheme.bgSurfaceSoft(scheme)))

                    Spacer()

                    HStack(spacing: 4) {
                        ForEach([ChartRange.threeMonths, .sixMonths, .oneYear, .all]) { r in
                            let active = range == r
                            Button {
                                range = r
                            } label: {
                                Text(r.title)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(active ? MeowTheme.sageBg(scheme) : Color.clear)
                                    )
                            }
                        }
                    }
                }
            } else {
                Text("各行业历史报告期国家队持仓份额（含已退出标的 · 点位准确）")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 210)
            } else if mode == .dailyShare {
                dailyMultiLineChart
            } else {
                periodMultiLineChart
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
        Chart(pts) { pt in
            LineMark(
                x: .value("日期", pt.date),
                y: .value("份额(亿)", pt.valueYi),
                series: .value("行业", pt.series)
            )
            .interpolationMethod(.catmullRom)
            .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round))
            .foregroundStyle(by: .value("行业", pt.series))

            if let selectedDate, pt.date == selectedDate {
                RuleMark(x: .value("选中", selectedDate))
                    .foregroundStyle(MeowTheme.ink3(scheme).opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartForegroundStyleScale(
            domain: selectedIndustries,
            range: selectedIndustries.indices.map { MeowTheme.chartPalette[$0 % MeowTheme.chartPalette.count] }
        )
        .chartXSelection(value: $selectedDate)
        .sensoryFeedback(.selection, trigger: selectedDate)
        .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisValueLabel {
                    if let s = value.as(String.self) {
                        Text(CNFormatter.shortDate(s))
                            .meowNumeric(10, weight: .regular)
                            .foregroundStyle(MeowTheme.ink3(scheme))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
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
        .frame(height: 220)
    }

    private var summaryListCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(selectedIndustries.enumerated()), id: \.element) { idx, indName in
                if let item = store.industryItem(named: indName) {
                    if idx > 0 {
                        Divider().overlay(MeowTheme.hairline(scheme)).padding(.horizontal, 15)
                    }
                    HStack {
                        Circle()
                            .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                            .frame(width: 8, height: 8)
                        Text(item.industry)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink1(scheme))
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(CNFormatter.formatShares(item.totalShare))
                                .meowNumeric(13.5, weight: .semibold)
                                .foregroundStyle(MeowTheme.ink1(scheme))
                            Text("国家队占比 \(CNFormatter.formatPercent(item.ntRatio))")
                                .meowNumeric(11, weight: .medium)
                                .foregroundStyle(MeowTheme.ink2(scheme))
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

        if mode == .dailyShare {
            var nextMap: [String: [IndustryDailyPoint]] = [:]
            for ind in selectedIndustries {
                nextMap[ind] = await store.loadIndustryDailyTrends(industry: ind, range: range)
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
