import SwiftUI
import SwiftData

struct WatchlistView: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @Query(sort: \WatchlistItem.addedAt, order: .forward) private var items: [WatchlistItem]
    @State private var showAddSheet = false

    private static let starterCodes = ["510300", "512010", "512660", "159995"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar

                if items.isEmpty {
                    emptyStateCard
                } else {
                    LazyVStack(spacing: 11) {
                        ForEach(items) { item in
                            let brief = store.etf(code: item.code) ?? watchStore.etf(code: item.code)
                            Button {
                                router.watchlistPath.append(RadarRoute.etf(item.code))
                            } label: {
                                watchlistCard(item: item, brief: brief)
                            }
                            .buttonStyle(AiryPressButtonStyle())
                            .contextMenu {
                                Button(role: .destructive) {
                                    deleteItem(item)
                                } label: {
                                    Label("移出自选", systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                catEarFooter
                    .padding(.top, 16)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationBarHidden(true)
        .sheet(isPresented: $showAddSheet) {
            AddWatchlistSheet()
        }
    }

    private var headerBar: some View {
        HStack {
            Text("自选")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            Spacer()
            Button {
                showAddSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text("添加")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))
            }
            .buttonStyle(AiryPressButtonStyle())
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            CatEarRadarIcon(size: 40, color: MeowTheme.accent(scheme, style: themeStyle), lineWidth: 1.8)
            Text("还没有自选 ETF")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            Text("免登录本地存储（SwiftData），可点击右上角搜索全部国家队与关注池标的，或一键导入热门代表。")
                .font(.system(size: 12.5))
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)

            HStack(spacing: 10) {
                Button {
                    importStarterWatchlist()
                } label: {
                    Text("导入热门 4 只")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(MeowTheme.accent(scheme, style: themeStyle)))
                }
                .buttonStyle(AiryPressButtonStyle())

                Button {
                    showAddSheet = true
                } label: {
                    Text("搜索标的")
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

    private func watchlistCard(item: WatchlistItem, brief: ETFBrief?) -> some View {
        let deltaVal = brief?.deltaShare1d ?? 0
        let deltaColor = MeowTheme.flowColor(
            value: deltaVal,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.code)
                    .meowNumeric(15, weight: .bold)
                    .foregroundStyle(MeowTheme.ink1(scheme))
                Text(brief?.name ?? item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme))
                    .lineLimit(1)
            }
            .frame(width: 102, alignment: .leading)

            SmoothSparklineView(
                values: brief?.sparkline10d ?? [],
                color: deltaColor,
                showFill: false,
                lineWidth: 1.8
            )
            .frame(width: 76, height: 28)

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 3) {
                Text(CNFormatter.formatShares(brief?.totalShare))
                    .meowNumeric(15, weight: .bold)
                    .foregroundStyle(MeowTheme.ink1(scheme))
                HStack(spacing: 5) {
                    if let d1 = brief?.deltaShare1d {
                        Text(CNFormatter.formatShares(d1, signed: true, compactUnit: true))
                            .meowNumeric(12, weight: .semibold)
                            .foregroundStyle(deltaColor)
                    } else {
                        Text("占比 \(CNFormatter.formatPercent(brief?.ntRatio))")
                            .meowNumeric(11.5, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme))
                    }
                    if brief?.isAnomaly == true {
                        TagPill("异动", kind: .anomaly)
                    }
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .airyCard(cornerRadius: 20)
    }

    private var catEarFooter: some View {
        VStack(spacing: 9) {
            HStack(spacing: 12) {
                Rectangle().fill(MeowTheme.hairline(scheme)).frame(height: 0.5)
                CatEarRadarIcon(size: 18, color: MeowTheme.ink3(scheme), lineWidth: 1.5)
                Rectangle().fill(MeowTheme.hairline(scheme)).frame(height: 0.5)
            }
            Text("免登录本地自选 · 桌面小组件可长按独立配置")
                .font(.system(size: 11.5))
                .foregroundStyle(MeowTheme.ink3(scheme))
        }
    }

    private func deleteItem(_ item: WatchlistItem) {
        modelContext.delete(item)
        try? modelContext.save()
    }

    private func importStarterWatchlist() {
        for (idx, code) in Self.starterCodes.enumerated() {
            guard !items.contains(where: { $0.code == code }) else { continue }
            let brief = store.etf(code: code)
            let w = WatchlistItem(
                code: code,
                name: brief?.name ?? code,
                industry: brief?.industry ?? "宽基",
                sortOrder: idx
            )
            modelContext.insert(w)
        }
        try? modelContext.save()
    }
}
