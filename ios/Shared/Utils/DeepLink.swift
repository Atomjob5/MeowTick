import Foundation

public enum DeepLink: Equatable, Sendable {
    case radar
    case trends
    case watchlist
    case settings
    case etf(code: String)
    case industry(name: String)

    public var url: URL {
        switch self {
        case .radar:
            return URL(string: "meowtick://radar")!
        case .trends:
            return URL(string: "meowtick://trends")!
        case .watchlist:
            return URL(string: "meowtick://watchlist")!
        case .settings:
            return URL(string: "meowtick://settings")!
        case let .etf(code):
            return URL(string: "meowtick://etf/\(code)")!
        case let .industry(name):
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            return URL(string: "meowtick://industry/\(encoded)")!
        }
    }

    public static func parse(_ url: URL) -> DeepLink? {
        guard url.scheme?.lowercased() == "meowtick" else { return nil }
        let host = url.host?.lowercased() ?? ""
        let pathParts = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "radar", "":
            return .radar
        case "trends":
            return .trends
        case "watchlist":
            return .watchlist
        case "settings":
            return .settings
        case "etf":
            guard let code = pathParts.first, !code.isEmpty else { return .radar }
            return .etf(code: code)
        case "industry":
            guard let rawName = pathParts.first, !rawName.isEmpty else { return .radar }
            return .industry(name: rawName.removingPercentEncoding ?? rawName)
        default:
            return .radar
        }
    }
}
