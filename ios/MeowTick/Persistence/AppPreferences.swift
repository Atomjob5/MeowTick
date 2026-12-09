import Foundation
import Observation
import Security

public enum AdminTokenStore {
    private static let service = "com.meowtick.app.admin"
    private static let account = "watch_pool_admin_token"

    public static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    @discardableResult
    public static func save(_ token: String) -> Bool {
        clear()
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return false
        }
        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    public static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
@Observable
public final class AppPreferences {
    private enum Keys {
        static let appearanceMode = "meowtick.pref.appearanceMode"
        static let redUpGreenDown = "meowtick.pref.redUpGreenDown"
        static let workspaceMode = "meowtick.pref.workspaceMode"
    }

    public var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Keys.appearanceMode)
        }
    }

    public var redUpGreenDown: Bool {
        didSet {
            UserDefaults.standard.set(redUpGreenDown, forKey: Keys.redUpGreenDown)
        }
    }

    public var workspaceMode: RadarWorkspaceMode {
        didSet {
            UserDefaults.standard.set(workspaceMode.rawValue, forKey: Keys.workspaceMode)
        }
    }

    public var themeStyle: RadarThemeStyle {
        workspaceMode == .etfMarket ? .skyBlue : .sageGreen
    }

    public var supabaseURL: String {
        didSet {
            SupabaseConfig.saveOverride(url: supabaseURL, anonKey: supabaseAnonKey)
        }
    }

    public var supabaseAnonKey: String {
        didSet {
            SupabaseConfig.saveOverride(url: supabaseURL, anonKey: supabaseAnonKey)
        }
    }

    public init() {
        let defaults = UserDefaults.standard
        let modeRaw = defaults.string(forKey: Keys.appearanceMode) ?? AppearanceMode.system.rawValue
        self.appearanceMode = AppearanceMode(rawValue: modeRaw) ?? .system
        self.redUpGreenDown = defaults.object(forKey: Keys.redUpGreenDown) as? Bool ?? true
        let wsRaw = defaults.string(forKey: Keys.workspaceMode) ?? RadarWorkspaceMode.nationalTeam.rawValue
        if wsRaw == "watchPool" {
            self.workspaceMode = .etfMarket
        } else {
            self.workspaceMode = RadarWorkspaceMode(rawValue: wsRaw) ?? .nationalTeam
        }
        let cfg = SupabaseConfig.current()
        self.supabaseURL = cfg.urlString
        self.supabaseAnonKey = cfg.anonKey
    }
}
