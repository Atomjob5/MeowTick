import SwiftUI
import Observation

public enum AppTab: Hashable, Sendable {
    case radar
    case trends
    case watchlist
    case settings
}

public enum RadarRoute: Hashable, Sendable {
    case allIndustries
    case industry(String)
    case etf(String)
    case collectorLogs
    case marketIndustriesManage
    case marketExcludedETFs
}

@MainActor
@Observable
public final class DeepLinkRouter {
    public var selectedTab: AppTab = .radar
    public var radarPath = NavigationPath()
    public var watchlistPath = NavigationPath()
    public var settingsPath = NavigationPath()

    public init() {}

    public func handle(_ url: URL) {
        guard let link = DeepLink.parse(url) else { return }
        switch link {
        case .radar:
            selectedTab = .radar
            radarPath = NavigationPath()
        case .trends:
            selectedTab = .trends
        case .watchlist:
            selectedTab = .watchlist
            watchlistPath = NavigationPath()
        case .settings:
            selectedTab = .settings
            settingsPath = NavigationPath()
        case let .industry(name):
            selectedTab = .radar
            radarPath = NavigationPath()
            radarPath.append(RadarRoute.industry(name))
        case let .etf(code):
            selectedTab = .radar
            radarPath = NavigationPath()
            radarPath.append(RadarRoute.etf(code))
        }
    }
}
