import SwiftUI

struct RootTabView: View {
    @Environment(DeepLinkRouter.self) private var router
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var bindableRouter = router
        let themeStyle = prefs.themeStyle

        TabView(selection: $bindableRouter.selectedTab) {
            Tab("雷达", systemImage: "scope", value: AppTab.radar) {
                NavigationStack(path: $bindableRouter.radarPath) {
                    RadarHomeView()
                        .navigationDestination(for: RadarRoute.self) { route in
                            destinationView(for: route)
                        }
                }
            }

            Tab("走势", systemImage: "chart.xyaxis.line", value: AppTab.trends) {
                NavigationStack {
                    TrendsView()
                }
            }

            Tab("自选", systemImage: "star", value: AppTab.watchlist) {
                NavigationStack(path: $bindableRouter.watchlistPath) {
                    WatchlistView()
                        .navigationDestination(for: RadarRoute.self) { route in
                            destinationView(for: route)
                        }
                }
            }

            Tab("设置", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack(path: $bindableRouter.settingsPath) {
                    SettingsView()
                        .navigationDestination(for: RadarRoute.self) { route in
                            destinationView(for: route)
                        }
                }
            }
        }
        .tint(MeowTheme.accent(scheme, style: themeStyle))
        .environment(\.radarThemeStyle, themeStyle)
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
    }

    @ViewBuilder
    private func destinationView(for route: RadarRoute) -> some View {
        switch route {
        case .allIndustries:
            AllIndustriesView()
        case let .industry(name):
            IndustryDetailView(industryName: name)
        case let .etf(code):
            ETFDetailView(code: code)
        case .collectorLogs:
            CollectorLogsView()
        case .marketIndustriesManage:
            MarketIndustryManageView()
        case .marketExcludedETFs:
            MarketExcludedETFsView()
        }
    }
}
