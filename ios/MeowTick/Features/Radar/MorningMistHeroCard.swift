import SwiftUI

struct MorningMistHeroCard: View {
    @Environment(RadarStore.self) private var store
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var bindableStore = store
        let summary = store.heroSummary
        let parts = CNFormatter.splitYuanParts(summary.totalValue)
        let flowColor = MeowTheme.flowColor(
            value: summary.netFlow1d,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )
        let flowBg = MeowTheme.flowBgColor(
            value: summary.netFlow1d,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("国家队 ETF 持仓总市值")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme))

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(flowColor)
                        .frame(width: 6, height: 6)
                    Text("日净流 \(CNFormatter.formatYuan(summary.netFlow1d, signed: true))")
                        .meowNumeric(11.5, weight: .semibold)
                        .foregroundStyle(flowColor)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(flowBg)
                        .overlay(Capsule().stroke(flowColor.opacity(0.25), lineWidth: 0.5))
                )
            }
            .padding(.bottom, 5)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(parts.main)
                    .meowNumeric(36, weight: .bold)
                    .foregroundStyle(MeowTheme.ink1(scheme))
                    .contentTransition(.numericText(value: summary.totalValue))
                Text(parts.unit)
                    .meowNumeric(20, weight: .semibold)
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }
            .animation(.easeOut(duration: 0.18), value: summary.totalValue)
            .padding(.bottom, 8)

            HStack(spacing: 10) {
                Text("\(summary.etfCount) 只标的")
                    .contentTransition(.numericText(value: Double(summary.etfCount)))
                Rectangle()
                    .fill(MeowTheme.hairline(scheme))
                    .frame(width: 1, height: 10)
                Text("\(summary.industryCount) 个行业")
                    .contentTransition(.numericText(value: Double(summary.industryCount)))
                Rectangle()
                    .fill(MeowTheme.hairline(scheme))
                    .frame(width: 1, height: 10)
                Text("\(store.snapshot.meta?.reportDate ?? "--") 报")
            }
            .meowNumeric(11.5, weight: .medium)
            .foregroundStyle(MeowTheme.ink2(scheme))
            .padding(.bottom, 13)

            // Embedded single-row institution switcher
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(InstitutionFilter.allCases) { inst in
                        let isActive = store.selectedInstitution == inst
                        Button {
                            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)) {
                                bindableStore.selectedInstitution = inst
                            }
                        } label: {
                            Text(inst.displayName)
                                .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(
                                    isActive
                                        ? (scheme == .dark ? Color(hex: 0x09130F) : .white)
                                        : MeowTheme.ink2(scheme)
                                )
                                .padding(.horizontal, 12)
                                .frame(height: 29)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(
                                            isActive
                                                ? MeowTheme.sage(scheme)
                                                : (scheme == .dark
                                                   ? Color(hex: 0xECF4F0, opacity: 0.08)
                                                   : Color.white.opacity(0.82))
                                        )
                                )
                                .shadow(
                                    color: isActive
                                        ? MeowTheme.sage(scheme).opacity(0.24)
                                        : Color(hex: 0x1A2B24, opacity: 0.04),
                                    radius: isActive ? 8 : 4,
                                    x: 0,
                                    y: 2
                                )
                        }
                        .buttonStyle(AiryPressButtonStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
            .mask(
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(
                        colors: [.black, .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 24)
                }
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(MeowTheme.heroGradient(scheme))
                CatEarRadarIcon(
                    size: 108,
                    color: MeowTheme.sage(scheme).opacity(0.09),
                    lineWidth: 3.6
                )
                .offset(x: 12, y: -12)
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(MeowTheme.heroBorder(scheme), lineWidth: 0.5)
        )
        .shadow(
            color: MeowTheme.sage(scheme).opacity(scheme == .dark ? 0.12 : 0.07),
            radius: 18,
            x: 0,
            y: 8
        )
    }
}
