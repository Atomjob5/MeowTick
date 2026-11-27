import SwiftUI

// MARK: - Emil Kowalski 气囊按压反馈

public struct AiryPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.972 : 1.0)
            .opacity(configuration.isPressed && reduceMotion ? 0.78 : 1.0)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.14)
                    : .timingCurve(0.23, 1, 0.32, 1, duration: 0.145),
                value: configuration.isPressed
            )
    }
}

// MARK: - 空气悬浮白卡修饰器

public struct AiryCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(MeowTheme.bgSurface(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        scheme == .dark ? Color(hex: 0xECF4F0, opacity: 0.08) : Color.clear,
                        lineWidth: 0.5
                    )
            )
            .shadow(
                color: scheme == .dark
                    ? Color.black.opacity(0.28)
                    : Color(hex: 0x1A2B24, opacity: 0.055),
                radius: scheme == .dark ? 14 : 16,
                x: 0,
                y: 6
            )
    }
}

public extension View {
    func airyCard(cornerRadius: CGFloat = 20) -> some View {
        modifier(AiryCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 猫耳雷达线性徽标

public struct CatEarHeadShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x / 24.0) * w, y: rect.minY + (y / 24.0) * h)
        }
        var p = Path()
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
        return p
    }
}

public struct CatEarRadarIcon: View {
    let size: CGFloat
    let color: Color
    let lineWidth: CGFloat

    public init(size: CGFloat = 24, color: Color, lineWidth: CGFloat = 1.7) {
        self.size = size
        self.color = color
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            CatEarHeadShape()
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

            Path { p in
                let center = CGPoint(x: size * 0.5, y: size * 0.62)
                p.addArc(
                    center: center,
                    radius: size * 0.19,
                    startAngle: .degrees(205),
                    endAngle: .degrees(335),
                    clockwise: false
                )
            }
            .stroke(color, style: StrokeStyle(lineWidth: max(1.1, lineWidth * 0.8), lineCap: .round))

            Circle()
                .fill(color)
                .frame(width: size * 0.13, height: size * 0.13)
                .offset(y: size * 0.10)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 平滑 Sparkline

public struct SmoothSparklineView: View {
    let values: [Double]
    let color: Color
    let showFill: Bool
    let lineWidth: CGFloat

    public init(values: [Double], color: Color, showFill: Bool = true, lineWidth: CGFloat = 1.8) {
        self.values = values
        self.color = color
        self.showFill = showFill
        self.lineWidth = lineWidth
    }

    public var body: some View {
        GeometryReader { geo in
            let pts = normalizedPoints(in: geo.size)
            if pts.count >= 2 {
                ZStack {
                    if showFill {
                        areaPath(pts: pts, height: geo.size.height)
                            .fill(
                                LinearGradient(
                                    colors: [color.opacity(0.18), color.opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    }
                    smoothLinePath(pts: pts)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            } else {
                Path { p in
                    let y = geo.size.height * 0.5
                    p.move(to: CGPoint(x: 2, y: y))
                    p.addLine(to: CGPoint(x: max(4, geo.size.width - 2), y: y))
                }
                .stroke(color.opacity(0.45), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 3]))
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let minV = values.min() ?? 0
        let maxV = values.max() ?? 1
        let span = max(maxV - minV, max(abs(maxV) * 0.005, 1e-6))
        let padY: CGFloat = 3
        let usableH = max(4, size.height - padY * 2)
        let padX: CGFloat = 2
        let usableW = max(4, size.width - padX * 2)

        return values.enumerated().map { idx, val in
            let x = padX + usableW * CGFloat(idx) / CGFloat(values.count - 1)
            let norm = (val - minV) / span
            let y = padY + usableH * (1.0 - CGFloat(norm))
            return CGPoint(x: x, y: y)
        }
    }

    private func smoothLinePath(pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        for i in 1..<pts.count {
            let prev = pts[i - 1]
            let curr = pts[i]
            let midX = (prev.x + curr.x) * 0.5
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }
        return path
    }

    private func areaPath(pts: [CGPoint], height: CGFloat) -> Path {
        var path = smoothLinePath(pts: pts)
        if let last = pts.last, let first = pts.first {
            path.addLine(to: CGPoint(x: last.x, y: height))
            path.addLine(to: CGPoint(x: first.x, y: height))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - 粉彩圆底行业矢量图标（零 Emoji）

public struct IndustryIconBadge: View {
    @Environment(\.colorScheme) private var scheme
    let industry: String
    let size: CGFloat

    public init(industry: String, size: CGFloat = 38) {
        self.industry = industry
        self.size = size
    }

    public var body: some View {
        let style = iconStyle(for: industry, scheme: scheme)
        RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
            .fill(style.bg)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: style.symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(style.fg)
            )
    }

    private func iconStyle(for ind: String, scheme: ColorScheme) -> (symbol: String, fg: Color, bg: Color) {
        let dark = scheme == .dark
        func tone(_ lightFg: UInt, _ lightBg: UInt, _ darkFg: UInt) -> (Color, Color) {
            dark
                ? (Color(hex: darkFg), Color(hex: darkFg, opacity: 0.16))
                : (Color(hex: lightFg), Color(hex: lightBg))
        }

        switch ind {
        case "宽基":
            let (fg, bg) = tone(0x2E8B6A, 0xE5F3ED, 0x4CC398)
            return ("chart.bar.xaxis", fg, bg)
        case "证券保险", "大金融", "银行":
            let (fg, bg) = tone(0x3B76B8, 0xEAF2FB, 0x60A5FA)
            return ("building.columns", fg, bg)
        case "房地产", "建筑建材":
            let (fg, bg) = tone(0x8C6B4F, 0xF6F0EA, 0xD6B18A)
            return ("building.2", fg, bg)
        case "债券货币":
            let (fg, bg) = tone(0x2E8B6A, 0xE8F4EE, 0x4CC398)
            return ("shield.lefthalf.filled", fg, bg)
        case "医药生物":
            let (fg, bg) = tone(0xD45A6A, 0xFCEEF0, 0xF47284)
            return ("cross.case", fg, bg)
        case "食品饮料", "消费":
            let (fg, bg) = tone(0xC98E36, 0xFDF4E7, 0xE0AD56)
            return ("bag", fg, bg)
        case "农业":
            let (fg, bg) = tone(0x4E8E5A, 0xEBF5EC, 0x6FCF85)
            return ("leaf", fg, bg)
        case "半导体电子", "计算机软件", "人工智能", "通信":
            let (fg, bg) = tone(0x5E6AD2, 0xEEF0FC, 0x8C97F5)
            return ("cpu", fg, bg)
        case "传媒":
            let (fg, bg) = tone(0x9A5BB8, 0xF5EEFA, 0xC48BE0)
            return ("sparkles.tv", fg, bg)
        case "新能源电力", "电力设备", "公用环保":
            let (fg, bg) = tone(0x2A9D8F, 0xE7F6F4, 0x4FD1C5)
            return ("bolt", fg, bg)
        case "汽车", "交通运输":
            let (fg, bg) = tone(0x4678A8, 0xEAF1F8, 0x74ACE0)
            return ("car", fg, bg)
        case "军工国防":
            let (fg, bg) = tone(0x5A6F82, 0xEDF1F5, 0x8BA3BA)
            return ("airplane", fg, bg)
        case "有色金属", "钢铁", "煤炭", "石油石化", "材料化工", "商品":
            let (fg, bg) = tone(0xC98E36, 0xFDF4E7, 0xE0AD56)
            return ("diamond", fg, bg)
        case "机械制造":
            let (fg, bg) = tone(0x5C6B73, 0xEEF2F4, 0x94A7B3)
            return ("gearshape.2", fg, bg)
        case "红利策略", "央国企", "区域主题":
            let (fg, bg) = tone(0xC97A36, 0xFDF2E8, 0xE59B58)
            return ("crown", fg, bg)
        case "海外QDII":
            let (fg, bg) = tone(0x3B76B8, 0xEAF2FB, 0x60A5FA)
            return ("globe.asia.australia", fg, bg)
        default:
            let (fg, bg) = tone(0x2E8B6A, 0xE5F3ED, 0x4CC398)
            return ("square.grid.2x2", fg, bg)
        }
    }
}

// MARK: - 语义胶囊标签

public struct TagPill: View {
    @Environment(\.colorScheme) private var scheme

    public enum Kind {
        case anomaly
        case newEntry
        case nationalTeam
    }

    let text: String
    let kind: Kind

    public init(_ text: String, kind: Kind) {
        self.text = text
        self.kind = kind
    }

    public var body: some View {
        let fg: Color = switch kind {
        case .anomaly: MeowTheme.coral(scheme)
        case .newEntry, .nationalTeam: MeowTheme.malt(scheme)
        }
        let bg: Color = switch kind {
        case .anomaly: MeowTheme.coralBg(scheme)
        case .newEntry, .nationalTeam: MeowTheme.maltBg(scheme)
        }
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(bg))
    }
}
