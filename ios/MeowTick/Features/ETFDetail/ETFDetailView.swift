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
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var scheme

    @Query private var watchlist: [WatchlistItem]

    let code: String

    @State private var range: ChartRange = .threeMonths
    @State private var metric: ETFChartMetric = .share
    @State private var seriesPoints: [ETFDailyPoint] = []
    @State private var holders: [AllHolder] = []
    @State private var selectedDate: String?
    @State private var starToggleCount = 0

    private var etf: ETFBrief? {
        store.etf(code: code)
    }

    private var isStarred: Bool {
        watchlist.contains { $0.code == code }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                matrixCard
                chartCard
                holdersSection
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
        .navigationTitle(etf?.name ?? code)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(etf?.name ?? code)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink1(scheme))
                    Text("\(code) · \(etf?.industry ?? "")")
                        .meowNumeric(11, weight: .medium)
                        .foregroundStyle(MeowTheme.ink2(scheme))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    toggleWatchlist()
                } label: {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isStarred ? MeowTheme.malt(scheme) : MeowTheme.ink2(scheme))
                }
                .sensoryFeedback(.impact(flexibility: .soft), trigger: starToggleCount)
            }
        }
        .task(id: range) {
            seriesPoints = await store.loadETFDailySeries(code: code, range: range)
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

        return ZStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    matrixCell(
                        key: "最新收盘价",
                        val: CNFormatter.formatPrice(etf?.close),
                        color: MeowTheme.ink1(scheme)
                    )
                    matrixCell(
                        key: "最新总份额",
                        val: CNFormatter.formatShares(etf?.totalShare),
                        color: MeowTheme.ink1(scheme)
                    )
                }
                HStack(spacing: 0) {
                    matrixCell(
                        key: "今日份额变动",
                        val: etf?.deltaShare1d.map { CNFormatter.formatShares($0, signed: true) } ?? "--",
                        color: etf?.deltaShare1d != nil ? deltaColor : MeowTheme.ink2(scheme)
                    )
                    matrixCell(
                        key: "国家队占比",
                        val: CNFormatter.formatPercent(etf?.ntRatio),
                        color: MeowTheme.sage(scheme)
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
        let selectedPoint = selectedDate.flatMap { sel in points.first { $0.date == sel } } ?? points.last
        let lineColor = MeowTheme.sage(scheme)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                ForEach(ChartRange.allCases) { r in
                    let active = range == r
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            range = r
                            selectedDate = nil
                        }
                    } label: {
                        Text(r.title)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(active ? MeowTheme.bgSurface(scheme) : Color.clear)
                                    .shadow(color: active ? Color(hex: 0x1A2B24, opacity: 0.06) : .clear, radius: 4, y: 2)
                            )
                    }
                    .buttonStyle(AiryPressButtonStyle())
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 12).fill(MeowTheme.bgSurfaceSoft(scheme)))

            HStack {
                if let sp = selectedPoint {
                    let formattedVal = metric == .share
                        ? String(format: "%.1f亿份", sp.value)
                        : String(format: "¥%.3f", sp.value)
                    Text("\(CNFormatter.shortDate(sp.date)) · \(formattedVal)")
                        .meowNumeric(11, weight: .semibold)
                        .foregroundStyle(scheme == .dark ? MeowTheme.ink1(scheme) : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(scheme == .dark ? MeowTheme.bgSurfaceSoft(scheme) : Color(hex: 0x1A2B24))
                        )
                }

                Spacer()

                HStack(spacing: 4) {
                    ForEach(ETFChartMetric.allCases) { m in
                        let active = metric == m
                        Button {
                            metric = m
                        } label: {
                            Text(m.rawValue)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(active ? MeowTheme.sageBg(scheme) : Color.clear)
                                )
                        }
                    }
                }
            }

            if points.isEmpty {
                Text("暂无曲线数据")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MeowTheme.ink3(scheme))
                    .frame(maxWidth: .infinity, minHeight: 154)
            } else {
                let minV = (points.map(\.value).min() ?? 0) * 0.96
                let maxV = (points.map(\.value).max() ?? 1) * 1.03

                Chart(points, id: \.date) { pt in
                    AreaMark(
                        x: .value("日期", pt.date),
                        yStart: .value("基线", minV),
                        yEnd: .value("数值", pt.value)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [lineColor.opacity(0.16), lineColor.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("日期", pt.date),
                        y: .value("数值", pt.value)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.1, lineCap: .round))
                    .foregroundStyle(lineColor)

                    if let sp = selectedPoint, pt.date == sp.date {
                        RuleMark(x: .value("游标", sp.date))
                            .foregroundStyle(MeowTheme.ink3(scheme).opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 0.9))
                        PointMark(
                            x: .value("日期", sp.date),
                            y: .value("数值", sp.value)
                        )
                        .symbolSize(48)
                        .foregroundStyle(lineColor)
                    }
                }
                .chartYScale(domain: minV...max(maxV, minV + 0.05))
                .chartXSelection(value: $selectedDate)
                .sensoryFeedback(.selection, trigger: selectedDate)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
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
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                            .foregroundStyle(MeowTheme.hairline(scheme))
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(metric == .share ? String(format: "%.0f亿", v) : String(format: "%.2f", v))
                                    .meowNumeric(10, weight: .regular)
                                    .foregroundStyle(MeowTheme.ink3(scheme))
                            }
                        }
                    }
                }
                .frame(height: 158)
            }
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
