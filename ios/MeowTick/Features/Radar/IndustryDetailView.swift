import SwiftUI
import Charts

struct IndustryDetailView: View {
    @Environment(RadarStore.self) private var store
    @Environment(MarketStore.self) private var marketStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let industryName: String

    @State private var range: ChartRange = .threeMonths
    @State private var trendPoints: [IndustryDailyPoint] = []
    @State private var scrub = ChartScrubState()
    @State private var isLoading = false
    @State private var showBackfillSheet = false
    @State private var showAdminTokenSheet = false

    private var isMarketMode: Bool {
        prefs.workspaceMode == .etfMarket
    }

    private var industryItem: IndustryItem? {
        if isMarketMode {
            return marketStore.industryItem(named: industryName) ?? store.industryItem(named: industryName)
        }
        return store.industryItem(named: industryName)
    }

    private var rawMarketIndustry: MarketIndustryItem? {
        marketStore.rawIndustry(named: industryName)
    }

    private var members: [ETFBrief] {
        if isMarketMode {
            let marketETFs = marketStore.etfs(inIndustry: industryName)
            if !marketETFs.isEmpty || marketStore.industryItem(named: industryName) != nil {
                return marketETFs
            }
        }
        return store.etfs(inIndustry: industryName)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                trendChartCard
                membersSection
                if !isMarketMode, let item = industryItem, !item.groupsJson.isEmpty {
                    institutionBreakdownCard(item)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationTitle(industryName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    Text("\(members.count) 只")
                        .meowNumeric(12, weight: .medium)
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

                    Menu {
                        Button {
                            if marketStore.hasAdminToken {
                                showBackfillSheet = true
                            } else {
                                showAdminTokenSheet = true
                            }
                        } label: {
                            Label("获取更多历史数据", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        }

                        if !marketStore.hasAdminToken {
                            Button {
                                showAdminTokenSheet = true
                            } label: {
                                Label("解锁维护口令", systemImage: "lock.open")
                            }
                        }
                    } label: {
                        LiquidGlassMoreButtonLabel()
                    }
                    .accessibilityLabel("行业更多操作")
                }
            }
        }
        .sheet(isPresented: $showBackfillSheet) {
            MarketHistoryBackfillSheet(
                scope: "industry",
                code: nil,
                industry: industryName,
                displayTitle: "\(industryName)（\(members.count) 只 ETF）",
                earliestDate: rawMarketIndustry?.earliestTradeDate ?? trendPoints.first?.tradeDate
            )
        }
        .sheet(isPresented: $showAdminTokenSheet) {
            AdminTokenSheet()
        }
        .task(id: "\(prefs.workspaceMode.rawValue)-\(range.rawValue)") {
            isLoading = true
            scrub.clear()
            if isMarketMode {
                trendPoints = await marketStore.loadIndustryDailyTrends(industry: industryName, range: range)
            } else {
                trendPoints = await store.loadIndustryDailyTrends(industry: industryName, range: range)
            }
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

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("行业总份额走势")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink2(scheme))
                Spacer()
                Text("\(range.title) · \(CNFormatter.formatShares(latestShare))")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink3(scheme))
            }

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
                .frame(height: 170)
            } else {
                let minVal = (valid.map(\.shareYi).min() ?? 0) * 0.96
                let maxVal = (valid.map(\.shareYi).max() ?? 1) * 1.03
                let indexed = Array(valid.enumerated())
                let xTicks = ChartAxisHelper.alipayTicks(count: valid.count)
                let interp: InterpolationMethod = valid.count > 120 ? .linear : .catmullRom

                Chart(indexed, id: \.offset) { idx, pt in
                    AreaMark(
                        x: .value("序号", idx),
                        yStart: .value("基线", minVal),
                        yEnd: .value("份额", pt.shareYi)
                    )
                    .interpolationMethod(interp)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [lineColor.opacity(0.18), lineColor.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("序号", idx),
                        y: .value("份额", pt.shareYi)
                    )
                    .interpolationMethod(interp)
                    .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    .foregroundStyle(lineColor)
                }
                .chartXScale(domain: 0...max(1, valid.count - 1))
                .chartYScale(domain: minVal...max(maxVal, minVal + 0.1))
                .chartXAxis {
                    AxisMarks(values: xTicks) { value in
                        if let idx = value.as(Int.self), idx >= 0, idx < valid.count {
                            let anchor: UnitPoint = {
                                if idx == 0 { return .topLeading }
                                if idx == valid.count - 1 { return .topTrailing }
                                return .top
                            }()
                            AxisValueLabel(anchor: anchor) {
                                Text(ChartAxisHelper.axisDateLabel(valid[idx].date))
                                    .meowNumeric(10, weight: .regular)
                                    .foregroundStyle(MeowTheme.ink3(scheme))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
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
                        datesCount: valid.count
                    ) { idx, _ in
                        guard idx >= 0, idx < valid.count else { return nil }
                        let pt = valid[idx]
                        return ChartCrosshairPoint(
                            dateText: ChartAxisHelper.axisDateLabel(pt.date),
                            yValue: pt.shareYi,
                            yText: String(format: "%.1f亿", pt.shareYi),
                            accentColor: lineColor
                        )
                    }
                }
                .frame(height: 172)
            }

            ChartRangeBar(selection: $range)
        }
        .padding(16)
        .airyCard(cornerRadius: 22)
    }

    private var membersSection: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(isMarketMode ? "成分标的" : "成分标的与机构持仓")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                Spacer()
                Text(isMarketMode ? "按基金规模排序" : "按持仓市值排序")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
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
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text(etf.code)
                                    .meowNumeric(11.5, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                            }
                            if isMarketMode {
                                Text("收盘 \(CNFormatter.formatPrice(etf.close)) · 规模 \(CNFormatter.formatYuan(etf.ntValue))")
                                    .meowNumeric(11, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            } else {
                                Text("收盘 \(CNFormatter.formatPrice(etf.close)) · 国家队占比 \(CNFormatter.formatPercent(etf.ntRatio))")
                                    .meowNumeric(11, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            }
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
