import SwiftUI

struct IndustryRowCard: View {
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let row: FilteredIndustryRow
    let isFiltered: Bool
    var deltaMetric: IndustryDeltaMetric = .capitalFlow

    var body: some View {
        let item = row.item
        let deltaVal: Double = {
            switch deltaMetric {
            case .capitalFlow:
                return item.estNetFlow1d ?? item.deltaShare1d ?? 0
            case .percent:
                return RadarStore.effectiveDelta1dPct(for: item) ?? 0
            }
        }()
        let deltaText: String? = {
            switch deltaMetric {
            case .capitalFlow:
                if let flow = item.estNetFlow1d {
                    return CNFormatter.formatYuan(flow, signed: true)
                }
                if let d1 = item.deltaShare1d {
                    return CNFormatter.formatShares(d1, signed: true)
                }
                return nil
            case .percent:
                if let pct = RadarStore.effectiveDelta1dPct(for: item) {
                    return CNFormatter.formatPercent(pct, signed: true, decimals: 2)
                }
                return nil
            }
        }()
        let deltaColor = MeowTheme.flowColor(
            value: deltaVal,
            redUpGreenDown: prefs.redUpGreenDown,
            scheme: scheme
        )
        let progress = min(max(item.ntRatio / 100.0, 0.04), 1.0)

        HStack(spacing: 12) {
            IndustryIconBadge(industry: item.industry, size: 38)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.industry)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        .lineLimit(1)
                    Text("\(row.filteredEtfCount) 只")
                        .meowNumeric(11.5, weight: .medium)
                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                }

                HStack(spacing: 7) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
                            Capsule()
                                .fill(MeowTheme.accent(scheme, style: themeStyle))
                                .frame(width: max(4, geo.size.width * progress))
                        }
                    }
                    .frame(width: 68, height: 4)

                    Text("占比 \(CNFormatter.formatPercent(item.ntRatio, decimals: 1))")
                        .meowNumeric(11, weight: .medium)
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Text(CNFormatter.formatYuan(row.filteredValue))
                    .meowNumeric(15.5, weight: .bold)
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))

                HStack(spacing: 5) {
                    if !isFiltered, let deltaText {
                        Text(deltaText)
                            .meowNumeric(12, weight: .semibold)
                            .foregroundStyle(deltaColor)
                    } else {
                        Text(CNFormatter.formatShares(row.filteredAmount))
                            .meowNumeric(12, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    }

                    if item.isAnomaly {
                        TagPill("异动", kind: .anomaly)
                    } else if item.newEntries > 0 {
                        TagPill("新进", kind: .newEntry)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .airyCard(cornerRadius: 20)
    }
}
