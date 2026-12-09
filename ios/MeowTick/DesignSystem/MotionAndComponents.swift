import SwiftUI
import Charts
#if canImport(UIKit)
import UIKit
#endif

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
    @Environment(\.radarThemeStyle) private var themeStyle
    let cornerRadius: CGFloat

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(MeowTheme.bgSurface(scheme, style: themeStyle))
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
                    : (themeStyle == .skyBlue ? Color(hex: 0x162A42, opacity: 0.06) : Color(hex: 0x1A2B24, opacity: 0.055)),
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

// MARK: - 折线图 7 周期滑动条 + 全部周期弹层（参考支付宝）

public struct ChartRangeBar: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle
    @Binding var selection: ChartRange
    @State private var showSheet = false

    public init(selection: Binding<ChartRange>) {
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ChartRange.allCases) { item in
                            let isActive = selection == item
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    selection = item
                                }
                            } label: {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(isActive ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink2(scheme, style: themeStyle))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isActive ? MeowTheme.accentBg(scheme, style: themeStyle) : Color.clear)
                                    )
                            }
                            .buttonStyle(AiryPressButtonStyle())
                            .id(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(
                            colors: [.black, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 22)
                    }
                )
                .onChange(of: selection) { _, newValue in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            Button {
                showSheet = true
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle).opacity(0.65))
                            .overlay(
                                Circle().stroke(MeowTheme.hairline(scheme, style: themeStyle), lineWidth: 0.8)
                            )
                    )
            }
            .buttonStyle(AiryPressButtonStyle())
            .accessibilityLabel("展开全部周期选择")
        }
        .sheet(isPresented: $showSheet) {
            rangePickerSheet
        }
    }

    private var rangePickerSheet: some View {
        let columns = [GridItem(.adaptive(minimum: 74), spacing: 10)]
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("周期选择")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                Spacer()
                Button {
                    showSheet = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(ChartRange.allCases) { item in
                    let isActive = selection == item
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            selection = item
                        }
                        showSheet = false
                    } label: {
                        Text(item.title)
                            .font(.system(size: 14, weight: isActive ? .semibold : .medium))
                            .foregroundStyle(isActive ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink1(scheme, style: themeStyle))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isActive ? MeowTheme.accentBg(scheme, style: themeStyle) : MeowTheme.bgSurface(scheme, style: themeStyle))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(
                                                isActive ? Color.clear : MeowTheme.hairline(scheme, style: themeStyle),
                                                lineWidth: 0.9
                                            )
                                    )
                            )
                    }
                    .buttonStyle(AiryPressButtonStyle())
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .presentationDetents([.height(240)])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 走势行业多选滑动条 + 全部行业弹层

public struct IndustrySelectionBar: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle
    let industries: [IndustryItem]
    let selectedIndustries: [String]
    let maxSelection: Int
    let onToggle: (String) -> Void

    @State private var showSheet = false

    public init(
        industries: [IndustryItem],
        selectedIndustries: [String],
        maxSelection: Int = 5,
        onToggle: @escaping (String) -> Void
    ) {
        self.industries = industries
        self.selectedIndustries = selectedIndustries
        self.maxSelection = maxSelection
        self.onToggle = onToggle
    }

    public var body: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(industries) { ind in
                            let selectedIdx = selectedIndustries.firstIndex(of: ind.industry)
                            let isSelected = selectedIdx != nil
                            Button {
                                onToggle(ind.industry)
                            } label: {
                                HStack(spacing: 5) {
                                    if let idx = selectedIdx {
                                        Circle()
                                            .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                                            .frame(width: 6, height: 6)
                                    }
                                    Text(ind.industry)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                }
                                .foregroundStyle(isSelected ? MeowTheme.ink1(scheme, style: themeStyle) : MeowTheme.ink2(scheme, style: themeStyle))
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isSelected ? MeowTheme.bgSurface(scheme, style: themeStyle) : MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
                                        .overlay(
                                            Capsule(style: .continuous).stroke(
                                                isSelected ? MeowTheme.accent(scheme, style: themeStyle).opacity(0.45) : Color.clear,
                                                lineWidth: 1
                                            )
                                        )
                                )
                            }
                            .buttonStyle(AiryPressButtonStyle())
                            .id(ind.industry)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(
                            colors: [.black, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 22)
                    }
                )
                .onChange(of: selectedIndustries.last) { _, newValue in
                    if let last = newValue {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last, anchor: .center)
                        }
                    }
                }
            }

            Button {
                showSheet = true
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle).opacity(0.65))
                            .overlay(
                                Circle().stroke(MeowTheme.hairline(scheme, style: themeStyle), lineWidth: 0.8)
                            )
                    )
            }
            .buttonStyle(AiryPressButtonStyle())
            .accessibilityLabel("展开全部行业选择")
        }
        .sheet(isPresented: $showSheet) {
            industryPickerSheet
        }
    }

    private var industryPickerSheet: some View {
        let columns = [GridItem(.adaptive(minimum: 94), spacing: 10)]
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("行业选择")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                    Text("最多同时对比 \(maxSelection) 个行业，已选 \(selectedIndustries.count)/\(maxSelection)")
                        .font(.system(size: 12))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                }
                Spacer()
                Button {
                    showSheet = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())
            }

            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                    ForEach(industries) { ind in
                        let selectedIdx = selectedIndustries.firstIndex(of: ind.industry)
                        let isSelected = selectedIdx != nil
                        Button {
                            onToggle(ind.industry)
                        } label: {
                            HStack(spacing: 5) {
                                if let idx = selectedIdx {
                                    Circle()
                                        .fill(MeowTheme.chartPalette[idx % MeowTheme.chartPalette.count])
                                        .frame(width: 6, height: 6)
                                }
                                Text(ind.industry)
                                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(isSelected ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink1(scheme, style: themeStyle))
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? MeowTheme.accentBg(scheme, style: themeStyle) : MeowTheme.bgSurface(scheme, style: themeStyle))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(
                                                isSelected ? MeowTheme.accent(scheme, style: themeStyle).opacity(0.42) : MeowTheme.hairline(scheme, style: themeStyle),
                                                lineWidth: 0.9
                                            )
                                    )
                            )
                        }
                        .buttonStyle(AiryPressButtonStyle())
                        .animation(.easeOut(duration: 0.16), value: isSelected)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 折线图横坐标 3 刻度 & 十字准星浮标

public enum ChartAxisHelper {
    public static func alipayTicks(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count == 1 { return [0] }
        if count == 2 { return [0, 1] }
        return [0, count / 2, count - 1]
    }

    public static func axisDateLabel(_ isoDate: String) -> String {
        String(isoDate.prefix(10))
    }
}

public struct ChartCoordPill: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    let accent: Color

    public init(text: String, accent: Color) {
        self.text = text
        self.accent = accent
    }

    public var body: some View {
        Text(text)
            .meowNumeric(10.5, weight: .semibold)
            .foregroundStyle(accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(scheme == .dark ? MeowTheme.bgSurfaceSoft(scheme) : MeowTheme.bgSurface(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(accent.opacity(scheme == .dark ? 0.16 : 0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(accent.opacity(0.28), lineWidth: 0.6)
                    )
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.06), radius: 3, y: 1)
            )
    }
}

@MainActor
@Observable
public final class ChartScrubState {
    public var selectedIndex: Int?
    public var focusedSeries: String?
    public var isScrubbing: Bool = false

    public init() {}

    public func clear() {
        selectedIndex = nil
        focusedSeries = nil
        isScrubbing = false
    }
}

public struct ChartCrosshairPoint {
    public let dateText: String
    public let yValue: Double
    public let yText: String
    public let accentColor: Color

    public init(dateText: String, yValue: Double, yText: String, accentColor: Color) {
        self.dateText = dateText
        self.yValue = yValue
        self.yText = yText
        self.accentColor = accentColor
    }
}

public struct ChartCrosshairOverlay: View {
    let proxy: ChartProxy
    let scrub: ChartScrubState
    let datesCount: Int
    let pointProvider: (Int, String?) -> ChartCrosshairPoint?
    var onTouchLocation: ((CGPoint, CGRect, ChartProxy, Int) -> Void)? = nil

    public init(
        proxy: ChartProxy,
        scrub: ChartScrubState,
        datesCount: Int,
        pointProvider: @escaping (Int, String?) -> ChartCrosshairPoint?,
        onTouchLocation: ((CGPoint, CGRect, ChartProxy, Int) -> Void)? = nil
    ) {
        self.proxy = proxy
        self.scrub = scrub
        self.datesCount = datesCount
        self.pointProvider = pointProvider
        self.onTouchLocation = onTouchLocation
    }

    public var body: some View {
        GeometryReader { geo in
            let plotRect: CGRect? = proxy.plotFrame.map { geo[$0] }
            let activeIdx: Int? = scrub.selectedIndex.flatMap { idx in
                guard datesCount > 0 else { return nil }
                return min(max(idx, 0), datesCount - 1)
            }
            let activePoint: ChartCrosshairPoint? = activeIdx.flatMap { idx in
                pointProvider(idx, scrub.focusedSeries)
            }

            ZStack(alignment: .topLeading) {
                touchCaptureLayer(plotRect: plotRect)

                if let rect = plotRect,
                   datesCount > 0,
                   let idx = activeIdx,
                   let pt = activePoint,
                   let px = proxy.position(forX: idx),
                   let py = proxy.position(forY: pt.yValue) {
                    let clampedX = min(max(rect.minX + px, rect.minX), rect.maxX)
                    let clampedY = min(max(rect.minY + py, rect.minY), rect.maxY)

                    Path { p in
                        p.move(to: CGPoint(x: clampedX, y: rect.minY))
                        p.addLine(to: CGPoint(x: clampedX, y: rect.maxY))
                    }
                    .stroke(pt.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)

                    Path { p in
                        p.move(to: CGPoint(x: rect.minX, y: clampedY))
                        p.addLine(to: CGPoint(x: rect.maxX, y: clampedY))
                    }
                    .stroke(pt.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)

                    Circle()
                        .fill(pt.accentColor)
                        .frame(width: 9, height: 9)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.92), lineWidth: 1.5)
                        )
                        .position(x: clampedX, y: clampedY)
                        .allowsHitTesting(false)

                    let pillY = min(max(clampedY, rect.minY + 12), rect.maxY - 12)
                    let pillX = min(max(clampedX, rect.minX + 40), rect.maxX - 40)
                    let yBadgeX = max(24, rect.minX * 0.48)

                    ChartCoordPill(text: pt.yText, accent: pt.accentColor)
                        .position(x: yBadgeX, y: pillY)
                        .allowsHitTesting(false)

                    ChartCoordPill(text: pt.dateText, accent: pt.accentColor)
                        .position(x: pillX, y: rect.maxY + 11)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder
    private func touchCaptureLayer(plotRect: CGRect?) -> some View {
        #if canImport(UIKit)
        ChartTouchCaptureView(
            plotRect: plotRect,
            datesCount: datesCount,
            hasSelection: scrub.selectedIndex != nil,
            onTap: { location in
                guard let rect = plotRect else { return nil }
                return handleTap(at: location, in: rect)
            },
            onScrubChanged: { location in
                guard let rect = plotRect else { return nil }
                scrub.isScrubbing = true
                return updateIndex(at: location, in: rect)
            },
            onScrubEnded: {
                scrub.isScrubbing = false
            }
        )
        #else
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let rect = plotRect, datesCount > 0 else { return }
                        _ = handleTap(at: value.location, in: rect)
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        guard let rect = plotRect, datesCount > 0 else { return }
                        let bias = scrub.selectedIndex != nil ? 0.55 : 0.9
                        guard abs(value.translation.width) >= abs(value.translation.height) * bias else { return }
                        scrub.isScrubbing = true
                        _ = updateIndex(at: value.location, in: rect)
                    }
                    .onEnded { _ in
                        scrub.isScrubbing = false
                    }
            )
        #endif
    }

    private static func clampIndex(for location: CGPoint, in rect: CGRect, datesCount: Int) -> Int {
        guard datesCount > 1, rect.width > 0 else { return 0 }
        let localX = min(max(location.x - rect.minX, 0), rect.width)
        let ratio = localX / rect.width
        let idx = Int((ratio * CGFloat(datesCount - 1)).rounded())
        return min(max(idx, 0), datesCount - 1)
    }

    @discardableResult
    private func handleTap(at location: CGPoint, in rect: CGRect) -> Int? {
        guard datesCount > 0, rect.insetBy(dx: -8, dy: -6).contains(location) else {
            scrub.clear()
            return nil
        }
        let idx = Self.clampIndex(for: location, in: rect, datesCount: datesCount)
        if let curr = scrub.selectedIndex,
           onTouchLocation == nil,
           let currX = proxy.position(forX: curr) {
            let currScreenX = rect.minX + currX
            if abs(currScreenX - location.x) <= 12 {
                scrub.clear()
                return nil
            }
        }
        scrub.selectedIndex = idx
        onTouchLocation?(location, rect, proxy, idx)
        return idx
    }

    @discardableResult
    private func updateIndex(at location: CGPoint, in rect: CGRect) -> Int? {
        guard datesCount > 0 else { return nil }
        let idx = Self.clampIndex(for: location, in: rect, datesCount: datesCount)
        if scrub.selectedIndex != idx {
            scrub.selectedIndex = idx
        }
        onTouchLocation?(location, rect, proxy, idx)
        return idx
    }
}

#if canImport(UIKit)
private struct ChartTouchCaptureView: UIViewRepresentable {
    let plotRect: CGRect?
    let datesCount: Int
    let hasSelection: Bool
    let onTap: (CGPoint) -> Int?
    let onScrubChanged: (CGPoint) -> Int?
    let onScrubEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = false

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator

        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.14
        longPress.allowableMovement = 14
        longPress.cancelsTouchesInView = true
        longPress.delegate = context.coordinator

        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(longPress)

        context.coordinator.tapRecognizer = tap
        context.coordinator.panRecognizer = pan
        context.coordinator.longPressRecognizer = longPress
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChartTouchCaptureView
        weak var tapRecognizer: UITapGestureRecognizer?
        weak var panRecognizer: UIPanGestureRecognizer?
        weak var longPressRecognizer: UILongPressGestureRecognizer?

        private let feedbackGenerator = UISelectionFeedbackGenerator()
        private var lastFeedbackAt: CFTimeInterval = 0
        private var lastFeedbackIndex: Int?

        init(parent: ChartTouchCaptureView) {
            self.parent = parent
        }

        private func triggerFeedbackIfChanged(index: Int?) {
            guard let idx = index, lastFeedbackIndex != idx else { return }
            lastFeedbackIndex = idx
            let now = CACurrentMediaTime()
            guard now - lastFeedbackAt >= 0.045 else { return }
            lastFeedbackAt = now
            feedbackGenerator.selectionChanged()
            feedbackGenerator.prepare()
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let view = recognizer.view else { return }
            let loc = recognizer.location(in: view)
            feedbackGenerator.prepare()
            let idx = parent.onTap(loc)
            if idx != nil {
                triggerFeedbackIfChanged(index: idx)
            } else {
                lastFeedbackIndex = nil
            }
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let loc = recognizer.location(in: view)
            switch recognizer.state {
            case .began:
                feedbackGenerator.prepare()
                let idx = parent.onScrubChanged(loc)
                triggerFeedbackIfChanged(index: idx)
            case .changed:
                let idx = parent.onScrubChanged(loc)
                triggerFeedbackIfChanged(index: idx)
            case .ended, .cancelled, .failed:
                parent.onScrubEnded()
            default:
                break
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let loc = recognizer.location(in: view)
            switch recognizer.state {
            case .began:
                feedbackGenerator.prepare()
                let idx = parent.onScrubChanged(loc)
                triggerFeedbackIfChanged(index: idx)
            case .changed:
                let idx = parent.onScrubChanged(loc)
                triggerFeedbackIfChanged(index: idx)
            case .ended, .cancelled, .failed:
                parent.onScrubEnded()
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.datesCount > 0, let view = gestureRecognizer.view else { return false }
            let loc = gestureRecognizer.location(in: view)

            if gestureRecognizer === panRecognizer, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                if longPressRecognizer?.state == .began || longPressRecognizer?.state == .changed {
                    return false
                }
                if loc.x < 16 {
                    return false
                }
                if let rect = parent.plotRect, !rect.insetBy(dx: -12, dy: -8).contains(loc) {
                    return false
                }
                let vel = pan.velocity(in: view)
                let tr = pan.translation(in: view)
                let dx = (abs(vel.x) > 1 || abs(vel.y) > 1) ? abs(vel.x) : abs(tr.x)
                let dy = (abs(vel.x) > 1 || abs(vel.y) > 1) ? abs(vel.y) : abs(tr.y)
                let ratio = parent.hasSelection ? 0.55 : 0.9
                return dx >= dy * ratio
            }

            if gestureRecognizer === longPressRecognizer {
                if loc.x < 16 {
                    return false
                }
                if let rect = parent.plotRect, !rect.insetBy(dx: -8, dy: -4).contains(loc) {
                    return false
                }
                return true
            }

            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === panRecognizer {
                if otherGestureRecognizer is UIScreenEdgePanGestureRecognizer {
                    return false
                }
                if otherGestureRecognizer.view is UIScrollView {
                    return true
                }
            }
            return false
        }
    }
}
#endif

/// 详情页右上角「...」液态玻璃圆形触发器（iOS 26 原生 Liquid Glass，旧版降级为高光磨砂玻璃）
public struct LiquidGlassMoreButtonLabel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    public init() {}

    public var body: some View {
        let icon = Image(systemName: "ellipsis")
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
            .frame(width: 32, height: 32)

        if #available(iOS 26.0, *) {
            icon
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            icon
                .background(
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Circle()
                                .stroke(
                                    Color.white.opacity(scheme == .dark ? 0.18 : 0.65),
                                    lineWidth: 0.75
                                )
                        )
                        .shadow(
                            color: Color.black.opacity(scheme == .dark ? 0.25 : 0.08),
                            radius: 6,
                            y: 2
                        )
                )
        }
    }
}
