import SwiftUI

enum WidgetPalette {
    static func ink1(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.925, green: 0.957, blue: 0.941) : Color(red: 0.102, green: 0.169, blue: 0.141)
    }
    static func ink2(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.561, green: 0.651, blue: 0.608) : Color(red: 0.353, green: 0.431, blue: 0.396)
    }
    static func ink3(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.361, green: 0.447, blue: 0.408) : Color(red: 0.525, green: 0.600, blue: 0.565)
    }
    static func sage(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.298, green: 0.765, blue: 0.596) : Color(red: 0.180, green: 0.545, blue: 0.416)
    }
    static func coral(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.949, green: 0.392, blue: 0.408) : Color(red: 0.875, green: 0.310, blue: 0.322)
    }
    static func pine(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.208, green: 0.788, blue: 0.588) : Color(red: 0.133, green: 0.600, blue: 0.439)
    }
    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color(red: 0.102, green: 0.169, blue: 0.141).opacity(0.08)
    }
    static func noteBackground(_ scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color(red: 0.106, green: 0.173, blue: 0.141), Color(red: 0.082, green: 0.129, blue: 0.106)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color.white.opacity(0.95), Color(red: 0.914, green: 0.957, blue: 0.933)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func flowColor(_ value: Double) -> Color {
        value >= 0 ? Color(red: 0.875, green: 0.310, blue: 0.322) : Color(red: 0.133, green: 0.600, blue: 0.439)
    }
}

struct WidgetCatEarMark: View {
    let size: CGFloat
    let color: Color

    var body: some View {
        ZStack {
            Path { p in
                let w = size
                let h = size
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: (x / 24.0) * w, y: (y / 24.0) * h)
                }
                p.move(to: pt(4.5, 10.2))
                p.addLine(to: pt(5.8, 4.2))
                p.addLine(to: pt(9.8, 7.5))
                p.addQuadCurve(to: pt(14.2, 7.5), control: pt(12.0, 6.9))
                p.addLine(to: pt(18.2, 4.2))
                p.addLine(to: pt(19.5, 10.2))
                p.addCurve(to: pt(20.3, 14.5), control1: pt(20.2, 11.6), control2: pt(20.5, 13.0))
                p.addCurve(to: pt(12.0, 20.2), control1: pt(19.8, 18.2), control2: pt(16.3, 20.2))
                p.addCurve(to: pt(3.7, 14.5), control1: pt(7.7, 20.2), control2: pt(4.2, 18.2))
                p.addCurve(to: pt(4.5, 10.2), control1: pt(3.5, 13.0), control2: pt(3.8, 11.6))
                p.closeSubpath()
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))

            Circle()
                .fill(color)
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(y: size * 0.10)
        }
        .frame(width: size, height: size)
    }
}
