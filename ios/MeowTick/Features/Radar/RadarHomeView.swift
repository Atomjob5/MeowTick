import SwiftUI

struct RadarHomeView: View {
    @Environment(RadarStore.self) private var store
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                topBar

                if case let .offlineCached(reason) = store.syncState,
                   SupabaseConfig.current().isConfigured {
                    offlineBanner(reason: reason)
                }

                MorningMistHeroCard()

                let anomalies = store.anomalyIndustries
                if !anomalies.isEmpty {
                    AnomalyStoryRail(industries: anomalies) { industryName in
                        router.radarPath.append(RadarRoute.industry(industryName))
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("全部行业")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink1(scheme))
                        Spacer()
                        Text("按持仓市值排序")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(MeowTheme.ink2(scheme))
                    }

                    ForEach(store.filteredIndustries) { row in
                        Button {
                            router.radarPath.append(RadarRoute.industry(row.item.industry))
                        } label: {
                            IndustryRowCard(
                                row: row,
                                isFiltered: store.selectedInstitution != .all
                            )
                        }
                        .buttonStyle(AiryPressButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
        .navigationBarHidden(true)
        .refreshable {
            await store.refresh(forceFull: true)
        }
        .sensoryFeedback(
            .impact(flexibility: .soft),
            trigger: store.snapshot.meta?.generatedAtIso ?? ""
        )
    }

    private var topBar: some View {
        HStack {
            HStack(spacing: 8) {
                CatEarRadarIcon(size: 24, color: MeowTheme.sage(scheme), lineWidth: 1.75)
                Text("喵票")
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .foregroundStyle(MeowTheme.ink1(scheme))
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6, height: 6)
                Text("\(CNFormatter.shortDate(store.snapshot.meta?.tradeDate)) \(store.syncState.pillLabel)")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(MeowTheme.bgSurface(scheme))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(scheme == .dark ? MeowTheme.hairline(scheme) : Color.clear, lineWidth: 0.5)
                    )
                    .shadow(color: Color(hex: 0x1A2B24, opacity: 0.05), radius: 8, x: 0, y: 2)
            )
        }
        .padding(.bottom, 2)
    }

    private var statusDotColor: Color {
        switch store.syncState {
        case .live: return MeowTheme.pine(scheme)
        case .syncing: return MeowTheme.sage(scheme)
        case .seedOnly, .offlineCached: return MeowTheme.malt(scheme)
        }
    }

    private func offlineBanner(reason: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MeowTheme.malt(scheme))
            Text("离线缓存模式（数据截至 \(CNFormatter.shortDate(store.snapshot.meta?.tradeDate))）· \(reason)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MeowTheme.ink2(scheme))
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MeowTheme.maltBg(scheme))
        )
    }
}
