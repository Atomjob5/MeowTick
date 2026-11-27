import Foundation

public struct SupabaseConfig: Sendable, Equatable {
    public static let urlOverrideKey = "meowtick.supabase.url"
    public static let anonKeyOverrideKey = "meowtick.supabase.anonKey"

    public let urlString: String
    public let anonKey: String

    public init(urlString: String, anonKey: String) {
        self.urlString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.anonKey = anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool {
        guard !urlString.isEmpty, !anonKey.isEmpty else { return false }
        if urlString.contains("YOUR_PROJECT") || anonKey.contains("YOUR_ANON") {
            return false
        }
        return URL(string: urlString)?.scheme?.hasPrefix("http") == true
    }

    public var baseURL: URL? {
        guard isConfigured else { return nil }
        return URL(string: urlString)
    }

    public static func current() -> SupabaseConfig {
        let defaults = UserDefaults.standard
        let overrideURL = defaults.string(forKey: urlOverrideKey) ?? ""
        let overrideKey = defaults.string(forKey: anonKeyOverrideKey) ?? ""

        let infoURL = (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String) ?? ""
        let infoKey = (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String) ?? ""

        let finalURL = overrideURL.isEmpty ? infoURL : overrideURL
        let finalKey = overrideKey.isEmpty ? infoKey : overrideKey
        return SupabaseConfig(urlString: finalURL, anonKey: finalKey)
    }

    public static func saveOverride(url: String, anonKey: String) {
        let defaults = UserDefaults.standard
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanKey = anonKey.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(cleanURL, forKey: urlOverrideKey)
        defaults.set(cleanKey, forKey: anonKeyOverrideKey)
    }
}
