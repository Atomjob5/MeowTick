import SwiftUI
import Charts

struct IndustryDetailView: View {
    @Environment(RadarStore.self) private var store
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme

    let industryName: String

    @State private var range: ChartRange = .threeMonths
    @State private var trendPoints: [IndustryDailyPoint] = []
    @State private var isLoading = false

    private var industryItem: IndustryItem? {
        store.industryItem(named: industryName)
    }

    private var members: [ETFBrief] {
        store.etfs(inIndustry: industryName)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                trendChartCard
                membersSection
                if let item = industryItem, !item.groupsJson.isEmpty {
                    institutionBreakdownCard(item)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
        .navigationTitle(industryName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text("\(members.count) 只 ETF")
                    .meowNumeric(12.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }
        }
        .task(id: range) {
            isLoading = true
            trendPoints = await store.loadIndustryDailyTrends(industry: industryName, range: range)
            isLoading = false
        }
    }

    private var trendChartCard: some View {
        let valid = trendPoints.compactMap { pt -> (date: String, shareYi: Double)? in
            guard let sh = pt.totalShare else { return nil }
            return (pt.tradeDate, sh / 1e8)
        }
        let lineColor = MeowTheme.flowColor(
            value: industryItem?.deltaShare1d ?? 0,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )
        let latestShare = industryItem?.totalShare ?? (valid.last.map { $0.shareYi * 1e8 } ?? 0)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("行业总份额走势")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink2(scheme))
                Spacer()
                Text("\(range.title) · \(CNFormatter.formatShares(latestShare))")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink3(scheme))
            }

            rangeSelector

            if valid.isEmpty {
                HStack {
                    Spacer()
                    if isLoading {
                        ProgressView()
                    } else {
                        Text("该行业暂无逐日总份额曲线（仅深市单点标的）")
                            .font(.system(size: 12))
                            .foregroundStyle(MeowTheme.ink3(scheme))
                    }
                    Spacer()
                }
                .frame(height: 156)
            } else {
                let minVal = (valid.map(\.shareYi).min() ?? 0) * 0.96
                let maxVal = (valid.map(\.shareYi).max() ?? 1) * 1.03
                Chart(valid, id: \.date) { pt in
                    AreaMark(
                        x: .value("日期", pt.date),
                        yStart: .value("基线", minVal),
                        yEnd: .value("份额", pt.shareYi)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [lineColor.opacity(0.18), lineColor.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("日期", pt.date),
                        y: .value("份额", pt.shareYi)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    .foregroundStyle(lineColor)
                }
                .chartYScale(domain: minVal...max(maxVal, minVal + 0.1))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisValueLabel {
                            if let str = value.as(String.self) {
                                Text(CNFormatter.shortDate(str))
                                    .meowNumeric(10, weight: .regular)
                                    .foregroundStyle(MeowTheme.ink3(scheme))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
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
                .frame(height: 156)
            }
        }
        .padding(16)
        .airyCard(cornerRadius: 22)
    }

    private var rangeSelector: some View {
        HStack(spacing: 0) {
            ForEach(ChartRange.allCases) { r in
                let isActive = range == r
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        range = r
                    }
                } label: {
                    Text(r.title)
                        .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isActive ? MeowTheme.bgSurface(scheme) : Color.clear)
                                .shadow(color: isActive ? Color(hex: 0x1A2B24, opacity: 0.06) : .clear, radius: 4, y: 2)
                        )
                }
                .buttonStyle(AiryPressButtonStyle())
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MeowTheme.bgSurfaceSoft(scheme))
        )
    }

    private var membersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("成分标的与机构持仓")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme))
                Spacer()
                Text("按持仓市值排序")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }

            ForEach(members) { etf in
                NavigationLink(value: RadarRoute.etf(etf.code)) {
                    let deltaVal = etf.deltaShare1d ?? 0
                    let deltaColor = MeowTheme.flowColor(
                        value: deltaVal,
                        redUpGreenDown: prefs.redUpGreenDown,
                        scheme: scheme
                    )
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(etf.name)
                                    .font(.system(size: 15.5, weight: .semibold))
                                    .foregroundStyle(MeowTheme.ink1(scheme))
                                Text(etf.code)
                                    .meowNumeric(11.5, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink3(scheme))
                            }
                            Text("收盘 \(CNFormatter.formatPrice(etf.close)) · 国家队占比 \(CNFormatter.formatPercent(etf.ntRatio))")
                                .meowNumeric(11, weight: .medium)
                                .foregroundStyle(MeowTheme.ink2(scheme))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            if let d1 = etf.deltaShare1d {
                                Text(CNFormatter.formatShares(d1, signed: true))
                                    .meowNumeric(14.5, weight: .semibold)
                                    .foregroundStyle(deltaColor)
                            } else {
                                Text(CNFormatter.formatYuan(etf.ntValue))
                                    .meowNumeric(14.5, weight: .semibold)
                                    .foregroundStyle(MeowTheme.ink1(scheme))
                            }
                            HStack(spacing: 4) {
                                if etf.isNew {
                                    TagPill("新进", kind: .newEntry)
                                } else if etf.isAnomaly {
                                    TagPill("异动", kind: .anomaly)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .airyCard(cornerRadius: 20)
                }
                .buttonStyle(AiryPressButtonStyle())
            }
        }
    }

    private func institutionBreakdownCard(_ item: IndustryItem) -> some View {
        let sorted = item.groupsJson.sorted { $0.value > $1.value }
        let total = max(sorted.reduce(0) { $0 + $1.value }, 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("机构持仓分布（\(store.snapshot.meta?.reportDate ?? "--") 报）")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme))
                Spacer()
                Text(CNFormatter.formatShares(item.ntAmount))
                    .meowNumeric(12, weight: .semibold)
                    .foregroundStyle(MeowTheme.sage(scheme))
            }

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(sorted.enumerated()), id: \.element.key) { idx, entry in
                        let w = max(4, (geo.size.width - CGFloat(max(0, sorted.count - 1)) * 2) * CGFloat(entry.value / total))
                        Capsule()
                            .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                            .frame(width: w, height: 6)
                    }
                }
            }
            .frame(height: 6)

            FlowLayout(spacing: 12) {
                ForEach(Array(sorted.enumerated()), id: \.element.key) { idx, entry in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                            .frame(width: 7, height: 7)
                        Text("\(entry.key) \(CNFormatter.formatPercent(entry.value / total * 100.0, decimals: 1))")
                            .meowNumeric(11.5, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme))
                    }
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .airyCard(cornerRadius: 22)
    }
}

private struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 300
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > maxW && x > 0 {
                x = 0
                y += rowH + 6
                rowH = 0
            }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowH + 6
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}
