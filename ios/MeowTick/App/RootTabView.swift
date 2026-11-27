import SwiftUI

struct RootTabView: View {
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var bindableRouter = router

        ZStack(alignment: .bottom) {
            Group {
                switch router.selectedTab {
                case .radar:
                    NavigationStack(path: $bindableRouter.radarPath) {
                        RadarHomeView()
                            .navigationDestination(for: RadarRoute.self) { route in
                                destinationView(for: route)
                            }
                    }
                case .trends:
                    NavigationStack {
                        TrendsView()
                    }
                case .watchlist:
                    NavigationStack(path: $bindableRouter.watchlistPath) {
                        WatchlistView()
                            .navigationDestination(for: RadarRoute.self) { route in
                                destinationView(for: route)
                            }
                    }
                case .settings:
                    NavigationStack(path: $bindableRouter.settingsPath) {
                        SettingsView()
                            .navigationDestination(for: RadarRoute.self) { route in
                                destinationView(for: route)
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if shouldShowTabBar {
                floatingTabBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
    }

    private var shouldShowTabBar: Bool {
        switch router.selectedTab {
        case .radar: return router.radarPath.isEmpty
        case .trends: return true
        case .watchlist: return router.watchlistPath.isEmpty
        case .settings: return router.settingsPath.isEmpty
        }
    }

    @ViewBuilder
    private func destinationView(for route: RadarRoute) -> some View {
        switch route {
        case let .industry(name):
            IndustryDetailView(industryName: name)
        case let .etf(code):
            ETFDetailView(code: code)
        case .collectorLogs:
            CollectorLogsView()
        }
    }

    private var floatingTabBar: some View {
        HStack(spacing: 4) {
            tabButton(tab: .radar, title: "雷达", symbol: "scope")
            tabButton(tab: .trends, title: "走势", symbol: "chart.xyaxis.line")
            tabButton(tab: .watchlist, title: "自选", symbol: "star")
            tabButton(tab: .settings, title: "设置", symbol: "gearshape")
        }
        .padding(5)
        .frame(height: 60)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(scheme == .dark ? Color(hex: 0x16211C, opacity: 0.72) : Color.white.opacity(0.75))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(
                            scheme == .dark ? Color(hex: 0xECF4F0, opacity: 0.14) : Color.white.opacity(0.9),
                            lineWidth: 0.5
                        )
                )
                .shadow(
                    color: scheme == .dark ? Color.black.opacity(0.45) : Color(hex: 0x1A2B24, opacity: 0.09),
                    radius: 20,
                    x: 0,
                    y: 10
                )
        )
    }

    private func tabButton(tab: AppTab, title: String, symbol: String) -> some View {
        let isActive = router.selectedTab == tab
        return Button {
            withAnimation(.spring(duration: 0.24, bounce: 0.14)) {
                router.selectedTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: isActive ? "\(symbol).fill" : symbol)
                    .font(.system(size: 18, weight: isActive ? .semibold : .medium))
                    .symbolVariant(isActive ? .fill : .none)
                Text(title)
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(isActive ? MeowTheme.sage(scheme) : MeowTheme.ink2(scheme))
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? MeowTheme.sageBg(scheme) : Color.clear)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(AiryPressButtonStyle())
        .accessibilityLabel(title)
    }
}
