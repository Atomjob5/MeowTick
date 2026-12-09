import SwiftUI

struct RadarHomeView: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    private var isWatchMode: Bool {
        prefs.workspaceMode == .watchPool
    }

    var body: some View {
        @Bindable var bindablePrefs = prefs

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                topBar(mode: $bindablePrefs.workspaceMode)

                if !isWatchMode,
                   case let .offlineCached(reason) = store.syncState,
                   SupabaseConfig.current().isConfigured {
                    offlineBanner(reason: reason)
                }

                MorningMistHeroCard()

                if isWatchMode && watchStore.snapshot.industries.isEmpty {
                    watchPoolEmptyCard
                } else {
                    let anomalies = isWatchMode ? watchStore.anomalyIndustries : store.anomalyIndustries
                    if !anomalies.isEmpty {
                        AnomalyStoryRail(industries: anomalies, isWatchPool: isWatchMode) { industryName in
                            router.radarPath.append(RadarRoute.industry(industryName))
                        }
                    }

                    let allRows = isWatchMode
                        ? watchStore.sortedIndustries(sort: store.industrySortOption, metric: store.industryDeltaMetric)
                        : store.sortedFilteredIndustries
                    let topRows = Array(allRows.prefix(5))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center) {
                            Button {
                                router.radarPath.append(RadarRoute.allIndustries)
                            } label: {
                                HStack(spacing: 4) {
                                    Text("全部行业")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                    Text("(\(allRows.count))")
                                        .meowNumeric(12, weight: .medium)
                                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(AiryPressButtonStyle())

                            Spacer()

                            HStack(spacing: 6) {
                                IndustrySortMenu()
                                IndustryDeltaMetricToggle()
                            }
                        }

                        ForEach(topRows) { row in
                            Button {
                                router.radarPath.append(RadarRoute.industry(row.item.industry))
                            } label: {
                                IndustryRowCard(
                                    row: row,
                                    isFiltered: !isWatchMode && store.selectedInstitution != .all,
                                    deltaMetric: store.industryDeltaMetric
                                )
                            }
                            .buttonStyle(AiryPressButtonStyle())
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationBarHidden(true)
        .refreshable {
            if isWatchMode {
                async let w: Void = watchStore.refresh()
                async let r: Void = store.refresh(forceFull: false)
                _ = await (w, r)
            } else {
                await store.refresh(forceFull: true)
            }
        }
        .sensoryFeedback(
            .impact(flexibility: .soft),
            trigger: isWatchMode
                ? (watchStore.snapshot.meta?.generatedAtIso ?? "")
                : (store.snapshot.meta?.generatedAtIso ?? "")
        )
    }

    private func topBar(mode: Binding<RadarWorkspaceMode>) -> some View {
        HStack {
            HStack(spacing: 8) {
                CatEarRadarIcon(size: 24, color: MeowTheme.accent(scheme, style: themeStyle), lineWidth: 1.75)
                Text("喵票")
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            }

            Spacer()

            Menu {
                ForEach(RadarWorkspaceMode.allCases) { item in
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) {
                            mode.wrappedValue = item
                        }
                    } label: {
                        Label {
                            Text(item.title)
                        } icon: {
                            Image(systemName: mode.wrappedValue == item ? "checkmark" : item.systemImage)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: mode.wrappedValue.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                    Text(mode.wrappedValue.title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .opacity(0.75)
                }
                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .liquidGlassSwitcherPill(scheme: scheme, style: themeStyle)
            }
            .accessibilityLabel("切换雷达模式")
        }
        .padding(.bottom, 2)
    }

    private var watchPoolEmptyCard: some View {
        VStack(spacing: 12) {
            CatEarRadarIcon(size: 40, color: MeowTheme.accent(scheme, style: themeStyle), lineWidth: 1.8)
            Text("还没有配置关注池行业")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            Text("前往「设置 → ETF 关注维护」可从国家队行业批量导入，或单笔新建行业并添加任意 ETF 代码。")
                .font(.system(size: 12.5))
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)

            HStack(spacing: 10) {
                Button {
                    router.selectedTab = .settings
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        router.settingsPath.append(RadarRoute.watchIndustriesManage)
                    }
                } label: {
                    Text("行业维护")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(MeowTheme.accent(scheme, style: themeStyle)))
                }
                .buttonStyle(AiryPressButtonStyle())

                Button {
                    router.selectedTab = .settings
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        router.settingsPath.append(RadarRoute.watchETFsManage)
                    }
                } label: {
                    Text("ETF 维护")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))
                }
                .buttonStyle(AiryPressButtonStyle())
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 18)
        .airyCard(cornerRadius: 22)
    }

    private func offlineBanner(reason: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MeowTheme.malt(scheme))
            Text("离线缓存模式（数据截至 \(CNFormatter.shortDate(store.snapshot.meta?.tradeDate))）· \(reason)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                .lineLimit(1)
            Spacer()
            Button {
                Task {
                    await store.resetConnection()
                    await store.refresh(forceFull: true)
                }
            } label: {
                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Text("重试")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                }
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MeowTheme.maltBg(scheme))
        )
    }
}

private extension View {
    @ViewBuilder
    func liquidGlassSwitcherPill(scheme: ColorScheme, style: RadarThemeStyle) -> some View {
        if #available(iOS 26.0, *) {
            self
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(MeowTheme.hairline(scheme, style: style), lineWidth: 0.7)
                        )
                )
        }
    }
}

// MARK: - 行业排序菜单

struct IndustrySortMenu: View {
    @Environment(RadarStore.self) private var store
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    private func displayTitle(for option: IndustrySortOption) -> String {
        if prefs.workspaceMode == .watchPool {
            return option == .marketValue ? "按行业规模排序" : "按行业增量排序"
        }
        return option.title
    }

    var body: some View {
        Menu {
            ForEach(IndustrySortOption.allCases) { option in
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        store.industrySortOption = option
                    }
                } label: {
                    HStack {
                        Text(displayTitle(for: option))
                        if store.industrySortOption == option {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(displayTitle(for: store.industrySortOption))
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(MeowTheme.accentBg(scheme, style: themeStyle))
            )
            .contentShape(Capsule())
        }
    }
}

struct IndustryDeltaMetricToggle: View {
    @Environment(RadarStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IndustryDeltaMetric.allCases) { metric in
                let isActive = store.industryDeltaMetric == metric
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        store.industryDeltaMetric = metric
                    }
                } label: {
                    Text(metric.symbol)
                        .font(.system(size: isActive ? 12.5 : 12, weight: isActive ? .bold : .semibold, design: .rounded))
                        .foregroundStyle(isActive ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink3(scheme, style: themeStyle))
                        .frame(width: 26, height: 22)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isActive ? MeowTheme.bgSurface(scheme, style: themeStyle) : Color.clear)
                                .shadow(
                                    color: isActive ? Color(hex: 0x1A2B24, opacity: 0.08) : .clear,
                                    radius: 3,
                                    y: 1
                                )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(AiryPressButtonStyle())
                .accessibilityLabel(metric.label)
            }
        }
        .padding(2.5)
        .background(
            Capsule(style: .continuous)
                .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
        )
    }
}

// MARK: - 全部行业页（列表 / 热力图）

struct AllIndustriesView: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    private enum DisplayMode: String, CaseIterable, Identifiable {
        case list = "列表"
        case heatmap = "热力图"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .list: return "list.bullet"
            case .heatmap: return "square.grid.2x2"
            }
        }
    }

    @State private var displayMode: DisplayMode = .list

    var body: some View {
        let isWatch = prefs.workspaceMode == .watchPool
        let rows = isWatch
            ? watchStore.sortedIndustries(sort: store.industrySortOption, metric: store.industryDeltaMetric)
            : store.sortedFilteredIndustries
        let isFiltered = !isWatch && store.selectedInstitution != .all

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    displayModeSegmented
                    Spacer(minLength: 4)
                    IndustrySortMenu()
                    IndustryDeltaMetricToggle()
                }

                if displayMode == .list {
                    LazyVStack(spacing: 10) {
                        ForEach(rows) { row in
                            Button {
                                router.radarPath.append(RadarRoute.industry(row.item.industry))
                            } label: {
                                IndustryRowCard(
                                    row: row,
                                    isFiltered: isFiltered,
                                    deltaMetric: store.industryDeltaMetric
                                )
                            }
                            .buttonStyle(AiryPressButtonStyle())
                        }
                    }
                } else {
                    IndustryHeatmapGrid(
                        rows: rows,
                        isFiltered: isFiltered,
                        deltaMetric: store.industryDeltaMetric,
                        redUpGreenDown: prefs.redUpGreenDown,
                        scheme: scheme,
                        themeStyle: themeStyle
                    ) { industryName in
                        router.radarPath.append(RadarRoute.industry(industryName))
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationTitle("全部行业")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private var displayModeSegmented: some View {
        HStack(spacing: 0) {
            ForEach(DisplayMode.allCases) { mode in
                let isActive = displayMode == mode
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        displayMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11, weight: .semibold))
                        Text(mode.rawValue)
                            .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                    }
                    .foregroundStyle(isActive ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink2(scheme, style: themeStyle))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isActive ? MeowTheme.bgSurface(scheme, style: themeStyle) : Color.clear)
                            .shadow(color: isActive ? Color(hex: 0x1A2B24, opacity: 0.06) : .clear, radius: 4, y: 2)
                    )
                }
                .buttonStyle(AiryPressButtonStyle())
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
        )
    }
}

// MARK: - 行业热力图网格

private struct IndustryHeatmapGrid: View {
    let rows: [FilteredIndustryRow]
    let isFiltered: Bool
    let deltaMetric: IndustryDeltaMetric
    let redUpGreenDown: Bool
    let scheme: ColorScheme
    let themeStyle: RadarThemeStyle
    let onSelect: (String) -> Void

    private struct TileStyle {
        let fill: Color
        let primaryText: Color
        let secondaryText: Color
        let border: Color
        let isNeutral: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if rows.count >= 3 {
                if let first = rows.first {
                    featuredTile(first)
                }

                let tierTwo = Array(rows.dropFirst().prefix(4))
                if !tierTwo.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(tierTwo) { row in
                            mediumTile(row)
                        }
                    }
                }

                let tierThree = Array(rows.dropFirst(5))
                if !tierThree.isEmpty {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 7),
                            GridItem(.flexible(), spacing: 7),
                            GridItem(.flexible(), spacing: 7)
                        ],
                        spacing: 7
                    ) {
                        ForEach(tierThree) { row in
                            compactTile(row)
                        }
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(rows) { row in
                        mediumTile(row)
                    }
                }
            }

            legendStrip
                .padding(.top, 4)
        }
    }

    private func featuredTile(_ row: FilteredIndustryRow) -> some View {
        let style = tileStyle(for: row.item)
        return Button {
            onSelect(row.item.industry)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(row.item.industry)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(style.primaryText)
                    Text("\(row.filteredEtfCount) 只")
                        .meowNumeric(11.5, weight: .medium)
                        .foregroundStyle(style.secondaryText)
                    if row.item.isAnomaly {
                        Text("异动")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(style.primaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(style.isNeutral ? 0.14 : 0.22)))
                    }
                    Spacer()
                    Text("占比 \(CNFormatter.formatPercent(row.item.ntRatio, decimals: 1))")
                        .meowNumeric(11.5, weight: .medium)
                        .foregroundStyle(style.secondaryText)
                }

                Spacer(minLength: 0)

                HStack(alignment: .lastTextBaseline) {
                    Text(deltaText(for: row))
                        .meowNumeric(20, weight: .bold)
                        .foregroundStyle(style.primaryText)
                    Spacer()
                    Text("持仓 \(CNFormatter.formatYuan(row.filteredValue))")
                        .meowNumeric(13, weight: .semibold)
                        .foregroundStyle(style.secondaryText)
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112, alignment: .leading)
            .background(tileBackground(style: style, cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(AiryPressButtonStyle())
    }

    private func mediumTile(_ row: FilteredIndustryRow) -> some View {
        let style = tileStyle(for: row.item)
        return Button {
            onSelect(row.item.industry)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 4) {
                    Text(row.item.industry)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 2)
                    if row.item.isAnomaly {
                        Circle()
                            .fill(style.primaryText.opacity(0.9))
                            .frame(width: 5, height: 5)
                    }
                }

                Spacer(minLength: 0)

                Text(deltaText(for: row))
                    .meowNumeric(14.5, weight: .bold)
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(CNFormatter.formatYuan(row.filteredValue))
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 98, maxHeight: 98, alignment: .leading)
            .background(tileBackground(style: style, cornerRadius: 15))
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(AiryPressButtonStyle())
    }

    private func compactTile(_ row: FilteredIndustryRow) -> some View {
        let style = tileStyle(for: row.item)
        return Button {
            onSelect(row.item.industry)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.item.industry)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 0)

                Text(deltaText(for: row))
                    .meowNumeric(12, weight: .bold)
                    .foregroundStyle(style.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(CNFormatter.formatYuan(row.filteredValue))
                    .meowNumeric(10.5, weight: .medium)
                    .foregroundStyle(style.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 86, maxHeight: 86, alignment: .leading)
            .background(tileBackground(style: style, cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(AiryPressButtonStyle())
    }

    private func tileBackground(style: TileStyle, cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(style.fill)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(style.isNeutral ? 0.0 : 0.10), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(style.border, lineWidth: 0.7)
            )
    }

    private func deltaText(for row: FilteredIndustryRow) -> String {
        if !isFiltered {
            switch deltaMetric {
            case .capitalFlow:
                if let flow = row.item.estNetFlow1d {
                    return CNFormatter.formatYuan(flow, signed: true)
                }
                if let d1 = row.item.deltaShare1d {
                    return CNFormatter.formatShares(d1, signed: true)
                }
                return "--"
            case .percent:
                if let pct = RadarStore.effectiveDelta1dPct(for: row.item) {
                    return CNFormatter.formatPercent(pct, signed: true, decimals: 2)
                }
                return "--"
            }
        }
        return CNFormatter.formatShares(row.filteredAmount)
    }

    private func tileStyle(for item: IndustryItem) -> TileStyle {
        let metricVal: Double
        let absPct = abs(RadarStore.effectiveDelta1dPct(for: item) ?? 0)
        let absFlowYi = abs((item.estNetFlow1d ?? 0) / 1e8)
        let absShareYi = abs((item.deltaShare1d ?? 0) / 1e8)

        switch deltaMetric {
        case .capitalFlow:
            metricVal = item.estNetFlow1d ?? item.deltaShare1d ?? 0
        case .percent:
            metricVal = RadarStore.effectiveDelta1dPct(for: item) ?? 0
        }

        if abs(metricVal) < 1e-6 {
            return TileStyle(
                fill: MeowTheme.bgSurfaceSoft(scheme, style: themeStyle),
                primaryText: MeowTheme.ink1(scheme, style: themeStyle),
                secondaryText: MeowTheme.ink2(scheme, style: themeStyle),
                border: MeowTheme.hairline(scheme, style: themeStyle),
                isNeutral: true
            )
        }

        let isCoral = (metricVal > 0 && redUpGreenDown) || (metricVal < 0 && !redUpGreenDown)
        let isDark = scheme == .dark

        let fillColor: Color
        if absPct >= 2.0 || absFlowYi >= 10.0 || absShareYi >= 10.0 {
            fillColor = isCoral
                ? Color(hex: isDark ? 0xD4484C : 0xC93B3F)
                : Color(hex: isDark ? 0x1E966C : 0x187D5A)
        } else if absPct >= 0.5 || absFlowYi >= 1.0 || absShareYi >= 1.0 {
            fillColor = isCoral
                ? Color(hex: isDark ? 0xB14145 : 0xDF5B5E)
                : Color(hex: isDark ? 0x20785A : 0x289B73)
        } else {
            fillColor = isCoral
                ? Color(hex: isDark ? 0x8B3A3D : 0xE87C7F)
                : Color(hex: isDark ? 0x235C48 : 0x4EB08D)
        }

        return TileStyle(
            fill: fillColor,
            primaryText: .white,
            secondaryText: Color.white.opacity(0.86),
            border: Color.white.opacity(isDark ? 0.14 : 0.18),
            isNeutral: false
        )
    }

    private var legendStrip: some View {
        let isDark = scheme == .dark
        let outflowStrong = redUpGreenDown ? Color(hex: isDark ? 0x1E966C : 0x187D5A) : Color(hex: isDark ? 0xD4484C : 0xC93B3F)
        let outflowMild = redUpGreenDown ? Color(hex: isDark ? 0x235C48 : 0x4EB08D) : Color(hex: isDark ? 0x8B3A3D : 0xE87C7F)
        let inflowMild = redUpGreenDown ? Color(hex: isDark ? 0x8B3A3D : 0xE87C7F) : Color(hex: isDark ? 0x235C48 : 0x4EB08D)
        let inflowStrong = redUpGreenDown ? Color(hex: isDark ? 0xD4484C : 0xC93B3F) : Color(hex: isDark ? 0x1E966C : 0x187D5A)

        return HStack(spacing: 8) {
            Text("净流出")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

            HStack(spacing: 3) {
                ForEach([outflowStrong, outflowMild, MeowTheme.bgSurfaceSoft(scheme, style: themeStyle), inflowMild, inflowStrong], id: \.self) { color in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color)
                        .frame(width: 14, height: 10)
                }
            }

            Text("净流入")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MeowTheme.bgSurface(scheme, style: themeStyle))
        )
    }
}
