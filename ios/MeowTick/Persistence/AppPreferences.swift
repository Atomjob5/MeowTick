import Foundation
import Observation

@MainActor
@Observable
public final class AppPreferences {
    private enum Keys {
        static let appearanceMode = "meowtick.pref.appearanceMode"
        static let redUpGreenDown = "meowtick.pref.redUpGreenDown"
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
        let cfg = SupabaseConfig.current()
        self.supabaseURL = cfg.urlString
        self.supabaseAnonKey = cfg.anonKey
    }
}
