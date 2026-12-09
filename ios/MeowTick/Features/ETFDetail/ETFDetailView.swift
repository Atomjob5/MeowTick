import SwiftUI
import SwiftData
import Charts

private enum ETFChartMetric: String, CaseIterable, Identifiable {
    case share = "总份额"
    case close = "收盘价"
    var id: String { rawValue }
}

struct ETFDetailView: View {
    @Environment(RadarStore.self) private var store
    @Environment(MarketStore.self) private var marketStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @Query private var watchlist: [WatchlistItem]

    let code: String

    @State private var range: ChartRange = .threeMonths
    @State private var metric: ETFChartMetric = .share
    @State private var seriesPoints: [ETFDailyPoint] = []
    @State private var holders: [AllHolder] = []
    @State private var scrub = ChartScrubState()
    @State private var starToggleCount = 0
    @State private var showBackfillSheet = false
    @State private var showOverrideSheet = false
    @State private var showAdminTokenSheet = false
    @State private var showExcludeConfirm = false
    @State private var actionError: String?

    private var isMarketMode: Bool {
        prefs.workspaceMode == .etfMarket
    }

    private var rawMarketETF: MarketETFItem? {
        marketStore.rawETF(code: code)
    }

    private var etf: ETFBrief? {
        if isMarketMode {
            return marketStore.etf(code: code) ?? store.etf(code: code)
        }
        return store.etf(code: code) ?? marketStore.etf(code: code)
    }

    private var isStarred: Bool {
        watchlist.contains { $0.code == code }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                matrixCard
                chartCard
                if !holders.isEmpty {
                    holdersSection
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationTitle(etf?.name ?? code)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(etf?.name ?? code)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                    Text("\(code) · \(etf?.industry ?? "")")
                        .meowNumeric(11, weight: .medium)
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 8) {
                    Button {
                        toggleWatchlist()
                    } label: {
                        Image(systemName: isStarred ? "star.fill" : "star")
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(isStarred ? MeowTheme.malt(scheme) : MeowTheme.ink2(scheme, style: themeStyle))
                    }
                    .sensoryFeedback(.impact(flexibility: .soft), trigger: starToggleCount)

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

                        if rawMarketETF != nil {
                            Button {
                                if marketStore.hasAdminToken {
                                    showOverrideSheet = true
                                } else {
                                    showAdminTokenSheet = true
                                }
                            } label: {
                                Label("修改所属行业", systemImage: "tag")
                            }

                            Divider()

                            Button(role: .destructive) {
                                if marketStore.hasAdminToken {
                                    showExcludeConfirm = true
                                } else {
                                    showAdminTokenSheet = true
                                }
                            } label: {
                                Label("从市场列表排除", systemImage: "eye.slash")
                            }
                        }

                        if !marketStore.hasAdminToken {
                            Divider()
                            Button {
                                showAdminTokenSheet = true
                            } label: {
                                Label("解锁维护口令", systemImage: "lock.open")
                            }
                        }
                    } label: {
                        LiquidGlassMoreButtonLabel()
                    }
                    .accessibilityLabel("ETF 更多操作")
                }
            }
        }
        .sheet(isPresented: $showBackfillSheet) {
            MarketHistoryBackfillSheet(
                scope: "etf",
                code: code,
                industry: nil,
                displayTitle: "\(etf?.name ?? code) (\(code))",
                earliestDate: rawMarketETF?.earliestTradeDate ?? seriesPoints.first?.tradeDate
            )
        }
        .sheet(isPresented: $showOverrideSheet) {
            if let marketETF = rawMarketETF {
                MarketOverrideIndustrySheet(etf: marketETF)
            }
        }
        .sheet(isPresented: $showAdminTokenSheet) {
            AdminTokenSheet()
        }
        .alert("从市场列表排除？", isPresented: $showExcludeConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认排除", role: .destructive) {
                Task {
                    do {
                        try await marketStore.setETFExcluded(code: code, excluded: true)
                        dismiss()
                    } catch {
                        actionError = error.localizedDescription
                    }
                }
            }
        } message: {
            Text("排除后，\(etf?.name ?? code) 将不再出现在 ETF 市场列表中（可在「设置 → 已排除 ETF」中随时恢复）。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .task(id: range) {
            scrub.clear()
            if isMarketMode && marketStore.etf(code: code) != nil {
                seriesPoints = await marketStore.loadETFDailySeries(code: code, range: range)
            } else {
                seriesPoints = await store.loadETFDailySeries(code: code, range: range)
            }
        }
        .task {
            holders = await store.loadETFHolders(code: code)
        }
    }

    private var matrixCard: some View {
        let deltaVal = etf?.deltaShare1d ?? 0
        let deltaColor = MeowTheme.flowColor(
            value: deltaVal,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )
        let fourthKey = (isMarketMode && marketStore.etf(code: code) != nil) ? "基金总规模" : "国家队占比"
        let fourthVal = (isMarketMode && marketStore.etf(code: code) != nil)
            ? CNFormatter.formatYuan(etf?.ntValue)
            : CNFormatter.formatPercent(etf?.ntRatio)

        return ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    matrixCell(
                        key: "最新收盘价",
                        val: CNFormatter.formatPrice(etf?.close),
                        color: MeowTheme.ink1(scheme, style: themeStyle)
                    )
                    matrixCell(
                        key: "最新总份额",
                        val: CNFormatter.formatShares(etf?.totalShare),
                        color: MeowTheme.ink1(scheme, style: themeStyle)
                    )
                }
                HStack(spacing: 0) {
                    matrixCell(
                        key: "今日份额变动",
                        val: etf?.deltaShare1d.map { CNFormatter.formatShares($0, signed: true) } ?? "--",
                        color: etf?.deltaShare1d != nil ? deltaColor : MeowTheme.ink2(scheme, style: themeStyle)
                    )
                    matrixCell(
                        key: fourthKey,
                        val: fourthVal,
                        color: MeowTheme.accent(scheme, style: themeStyle)
                    )
                }
            }

            // 十字发丝线
            Rectangle()
                .fill(MeowTheme.hairline(scheme))
                .frame(height: 0.5)
                .padding(.horizontal, 16)
            Rectangle()
                .fill(MeowTheme.hairline(scheme))
                .frame(width: 0.5)
                .padding(.vertical, 14)
        }
        .airyCard(cornerRadius: 22)
    }

    private func matrixCell(key: String, val: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(key)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MeowTheme.ink2(scheme))
            Text(val)
                .meowNumeric(19, weight: .bold)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var chartCard: some View {
        let points: [(date: String, value: Double)] = seriesPoints.compactMap { pt in
            switch metric {
            case .share:
                guard let sh = pt.totalShare else { return nil }
                return (pt.tradeDate, sh / 1e8)
            case .close:
                guard let px = pt.closePrice else { return nil }
                return (pt.tradeDate, px)
            }
        }
        let lineColor = MeowTheme.accent(scheme, style: themeStyle)
        let activeMetric = metric

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(metric == .share ? "ETF 份额走势" : "ETF 收盘价走势")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

                Spacer()

                HStack(spacing: 4) {
                    ForEach(ETFChartMetric.allCases) { m in
                        let active = metric == m
                        Button {
                            metric = m
                            scrub.clear()
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink2(scheme, style: themeStyle))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(active ? MeowTheme.accentBg(scheme, style: themeStyle) : Color.clear)
                                )
                        }
                    }
                }
            }

            if points.isEmpty {
                Text("暂无曲线数据")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MeowTheme.ink3(scheme))
                    .frame(maxWidth: .infinity, minHeight: 168)
            } else {
                let minV = (points.map(\.value).min() ?? 0) * 0.96
                let maxV = (points.map(\.value).max() ?? 1) * 1.03
                let indexed = Array(points.enumerated())
                let xTicks = ChartAxisHelper.alipayTicks(count: points.count)
                let interp: InterpolationMethod = points.count > 120 ? .linear : .catmullRom

                Chart(indexed, id: \.offset) { idx, pt in
                    AreaMark(
                        x: .value("序号", idx),
                        yStart: .value("基线", minV),
                        yEnd: .value("数值", pt.value)
                    )
                    .interpolationMethod(interp)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [lineColor.opacity(0.16), lineColor.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("序号", idx),
                        y: .value("数值", pt.value)
                    )
                    .interpolationMethod(interp)
                    .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    .foregroundStyle(lineColor)
                }
                .chartXScale(domain: 0...max(1, points.count - 1))
                .chartYScale(domain: minV...max(maxV, minV + 0.05))
                .chartXAxis {
                    AxisMarks(values: xTicks) { value in
                        if let idx = value.as(Int.self), idx >= 0, idx < points.count {
                            let anchor: UnitPoint = {
                                if idx == 0 { return .topLeading }
                                if idx == points.count - 1 { return .topTrailing }
                                return .top
                            }()
                            AxisValueLabel(anchor: anchor) {
                                Text(ChartAxisHelper.axisDateLabel(points[idx].date))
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
                                Text(activeMetric == .share ? String(format: "%.0f亿", v) : String(format: "%.2f", v))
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
                        datesCount: points.count
                    ) { idx, _ in
                        guard idx >= 0, idx < points.count else { return nil }
                        let pt = points[idx]
                        return ChartCrosshairPoint(
                            dateText: ChartAxisHelper.axisDateLabel(pt.date),
                            yValue: pt.value,
                            yText: activeMetric == .share
                                ? String(format: "%.1f亿", pt.value)
                                : String(format: "%.3f", pt.value),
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

    private var holdersSection: some View {
        let ntDeltaMap = Dictionary(
            uniqueKeysWithValues: (etf?.ntHoldersJson ?? []).map { ($0.name, $0.deltaRatio) }
        )

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("十大持有人")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme))
                Spacer()
                Text("报告期 \(etf?.reportDate ?? "--")")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }

            VStack(spacing: 0) {
                ForEach(Array(holders.enumerated()), id: \.element.id) { idx, h in
                    if idx > 0 {
                        Divider()
                            .overlay(MeowTheme.hairline(scheme))
                            .padding(.horizontal, 15)
                    }
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("\(h.rank)")
                                    .meowNumeric(12, weight: h.isNt ? .bold : .medium)
                                    .foregroundStyle(h.isNt ? MeowTheme.sage(scheme) : MeowTheme.ink3(scheme))
                                    .frame(width: 16, alignment: .leading)
                                Text(h.name)
                                    .font(.system(size: 13.5, weight: h.isNt ? .semibold : .regular))
                                    .foregroundStyle(h.isNt ? MeowTheme.ink1(scheme) : MeowTheme.ink2(scheme))
                                    .lineLimit(2)
                                if h.isNt {
                                    TagPill("国家队", kind: .nationalTeam)
                                }
                            }

                            let deltaText: String = {
                                if let d = ntDeltaMap[h.name] ?? nil {
                                    return " · 较上期 \(CNFormatter.formatPercent(d, signed: true))"
                                }
                                return ""
                            }()
                            Text("\(CNFormatter.formatShares(h.amount))\(deltaText)")
                                .meowNumeric(11, weight: .medium)
                                .foregroundStyle(MeowTheme.ink2(scheme))
                                .padding(.leading, 22)
                        }

                        Spacer(minLength: 8)

                        Text(CNFormatter.formatPercent(h.ratio))
                            .meowNumeric(14.5, weight: h.isNt ? .bold : .medium)
                            .foregroundStyle(h.isNt ? MeowTheme.ink1(scheme) : MeowTheme.ink2(scheme))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                    .background(h.isNt ? MeowTheme.ntHighlight(scheme) : Color.clear)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .airyCard(cornerRadius: 22)
        }
    }

    private func toggleWatchlist() {
        starToggleCount += 1
        if let existing = watchlist.first(where: { $0.code == code }) {
            modelContext.delete(existing)
        } else {
            let item = WatchlistItem(
                code: code,
                name: etf?.name ?? code,
                industry: etf?.industry ?? "宽基",
                sortOrder: watchlist.count
            )
            modelContext.insert(item)
        }
        try? modelContext.save()
    }
}
