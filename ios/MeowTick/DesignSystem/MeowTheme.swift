import SwiftUI

public enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "晨雾浅色"
        case .dark: return "柔暗森系"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public enum RadarThemeStyle: String, Sendable, Equatable {
    case sageGreen
    case skyBlue
}

private struct RadarThemeStyleKey: EnvironmentKey {
    static let defaultValue: RadarThemeStyle = .sageGreen
}

public extension EnvironmentValues {
    var radarThemeStyle: RadarThemeStyle {
        get { self[RadarThemeStyleKey.self] }
        set { self[RadarThemeStyleKey.self] = newValue }
    }
}

public extension Color {
    init(hex: UInt, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

public enum MeowTheme {
    public static func bgCanvas(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x0E1512) : Color(hex: 0xF3F7F5)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x0D141C) : Color(hex: 0xF2F7FC)
        }
    }

    public static func bgSurface(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x16211C) : Color(hex: 0xFFFFFF)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x141F2B) : Color(hex: 0xFFFFFF)
        }
    }

    public static func bgSurfaceSoft(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x1D2B24) : Color(hex: 0xE9F0EC)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x1B2A3A) : Color(hex: 0xE7F0FA)
        }
    }

    public static func heroGradient(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> LinearGradient {
        let colors: [Color] = switch style {
        case .sageGreen:
            scheme == .dark
                ? [Color(hex: 0x1B2C24), Color(hex: 0x141F1A)]
                : [Color(hex: 0xE2EFE8), Color(hex: 0xF1F6F3)]
        case .skyBlue:
            scheme == .dark
                ? [Color(hex: 0x16283B), Color(hex: 0x101B27)]
                : [Color(hex: 0xDFEEFC), Color(hex: 0xF0F6FC)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    public static func heroBorder(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x4CC398, opacity: 0.22) : Color(hex: 0x2E8B6A, opacity: 0.16)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x58A6FF, opacity: 0.22) : Color(hex: 0x2B74D4, opacity: 0.18)
        }
    }

    public static func ink1(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0xECF4F0) : Color(hex: 0x1A2B24)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0xECF3FA) : Color(hex: 0x162638)
        }
    }

    public static func ink2(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x8FA69B) : Color(hex: 0x5A6E65)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x8DA4BC) : Color(hex: 0x546B82)
        }
    }

    public static func ink3(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x5C7268) : Color(hex: 0x869990)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x5B728A) : Color(hex: 0x8297AD)
        }
    }

    public static func hairline(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0xECF4F0, opacity: 0.09) : Color(hex: 0x1A2B24, opacity: 0.08)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0xECF3FA, opacity: 0.09) : Color(hex: 0x162638, opacity: 0.08)
        }
    }

    public static func accent(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x4CC398) : Color(hex: 0x2E8B6A)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x58A6FF) : Color(hex: 0x2B74D4)
        }
    }

    public static func accentBg(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x4CC398, opacity: 0.16) : Color(hex: 0xE5F3ED)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x58A6FF, opacity: 0.16) : Color(hex: 0xE6F1FC)
        }
    }

    public static func coral(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xF26468) : Color(hex: 0xDF4F52)
    }

    public static func coralBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xF26468, opacity: 0.14) : Color(hex: 0xFDEFEF)
    }

    public static func coralBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xF26468, opacity: 0.30) : Color(hex: 0xDF4F52, opacity: 0.24)
    }

    public static func pine(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x35C996) : Color(hex: 0x229970)
    }

    public static func pineBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x35C996, opacity: 0.14) : Color(hex: 0xEAF7F2)
    }

    public static func sage(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        accent(scheme, style: style)
    }

    public static func sageBg(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        accentBg(scheme, style: style)
    }

    public static func malt(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xE0AD56) : Color(hex: 0xC98E36)
    }

    public static func maltBg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xE0AD56, opacity: 0.15) : Color(hex: 0xFDF5E8)
    }

    public static func ntHighlight(_ scheme: ColorScheme, style: RadarThemeStyle = .sageGreen) -> Color {
        switch style {
        case .sageGreen:
            return scheme == .dark ? Color(hex: 0x4CC398, opacity: 0.09) : Color(hex: 0xF4FAF7)
        case .skyBlue:
            return scheme == .dark ? Color(hex: 0x58A6FF, opacity: 0.09) : Color(hex: 0xF2F7FD)
        }
    }

    public static func flowColor(value: Double, redUpGreenDown: Bool, scheme: ColorScheme) -> Color {
        if abs(value) < 1e-6 { return ink2(scheme) }
        let isPositive = value >= 0
        if redUpGreenDown {
            return isPositive ? coral(scheme) : pine(scheme)
        } else {
            return isPositive ? pine(scheme) : coral(scheme)
        }
    }

    public static func flowBgColor(value: Double, redUpGreenDown: Bool, scheme: ColorScheme) -> Color {
        if abs(value) < 1e-6 { return bgSurfaceSoft(scheme) }
        let isPositive = value >= 0
        if redUpGreenDown {
            return isPositive ? coralBg(scheme) : pineBg(scheme)
        } else {
            return isPositive ? pineBg(scheme) : coralBg(scheme)
        }
    }

    public static let chartPalette: [Color] = [
        Color(hex: 0x2E8B6A),
        Color(hex: 0xDF4F52),
        Color(hex: 0x3B76B8),
        Color(hex: 0xC98E36),
        Color(hex: 0x7A68C8),
        Color(hex: 0x3096A8),
    ]
}

public struct MeowNumericModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight

    public func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: weight, design: .rounded))
            .monospacedDigit()
    }
}

public extension View {
    func meowNumeric(_ size: CGFloat, weight: Font.Weight = .semibold) -> some View {
        modifier(MeowNumericModifier(size: size, weight: weight))
    }
}
