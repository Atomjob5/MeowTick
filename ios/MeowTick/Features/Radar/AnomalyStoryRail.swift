import SwiftUI

struct AnomalyStoryRail: View {
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let industries: [IndustryItem]
    var isMarketMode: Bool = false
    let onSelectIndustry: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("今日资金异动")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                Spacer()
                Text("\(industries.count) 个行业")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 11) {
                    ForEach(industries) { item in
                        Button {
                            onSelectIndustry(item.industry)
                        } label: {
                            storyCard(item)
                        }
                        .buttonStyle(AiryPressButtonStyle())
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
            }
            .scrollTargetBehavior(.viewAligned)
            .padding(.horizontal, -18)
            .padding(.vertical, -6)
        }
    }

    private func storyCard(_ item: IndustryItem) -> some View {
        let deltaVal = item.deltaShare1d ?? 0
        let deltaColor = MeowTheme.flowColor(
            value: deltaVal,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )
        let headlineText: String = {
            if isMarketMode, let flow = item.estNetFlow1d {
                return CNFormatter.formatYuan(flow, signed: true)
            }
            if let d1 = item.deltaShare1d {
                return CNFormatter.formatShares(d1, signed: true)
            }
            if item.newEntries > 0 {
                return "新进 \(item.newEntries) 只"
            }
            return CNFormatter.formatYuan(item.ntValue)
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(deltaColor)
                    .frame(width: 6, height: 6)
                Text("\(item.industry) · \(item.numEtfs)只")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                    .lineLimit(1)
                Spacer(minLength: 4)
                TagPill(item.newEntries > 0 && item.deltaShare1d == nil ? "新进" : "异动",
                        kind: item.newEntries > 0 && item.deltaShare1d == nil ? .newEntry : .anomaly)
            }

            Text(headlineText)
                .meowNumeric(20, weight: .bold)
                .foregroundStyle(deltaColor)
                .lineLimit(1)

            Text("\(isMarketMode ? "规模占比" : "占比") \(CNFormatter.formatPercent(item.ntRatio, decimals: 1)) · \(CNFormatter.formatYuan(item.ntValue))")
                .meowNumeric(11, weight: .medium)
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                .lineLimit(1)

            SmoothSparklineView(
                values: item.sparkline10d,
                color: deltaColor,
                showFill: true,
                lineWidth: 1.8
            )
            .frame(height: 34)
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .frame(width: 214)
        .airyCard(cornerRadius: 20)
    }
}
