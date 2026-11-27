import SwiftUI
import WidgetKit

struct MediumWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    let entry: RadarWidgetEntry

    var body: some View {
        let rows = resolveRows()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    WidgetCatEarMark(size: 15, color: WidgetPalette.sage(scheme))
                    Text(headerTitle())
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(WidgetPalette.ink1(scheme))
                }
                Spacer()
                Text(CNFormatter.shortDate(entry.signals.tradeDate))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.ink3(scheme))
            }
            .padding(.bottom, 8)

            VStack(spacing: 0) {
                ForEach(Array(rows.prefix(3).enumerated()), id: \.element.code) { idx, etf in
                    if idx > 0 {
                        Rectangle()
                            .fill(WidgetPalette.hairline(scheme))
                            .frame(height: 0.5)
                    }
                    Link(destination: DeepLink.etf(code: etf.code).url) {
                        let d1 = etf.deltaShare1d ?? 0
                        let barColor = d1 >= 0 ? WidgetPalette.coral(scheme) : WidgetPalette.pine(scheme)
                        HStack {
                            HStack(spacing: 9) {
                                Capsule()
                                    .fill(barColor)
                                    .frame(width: 3.5, height: 18)
                                Text(etf.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(WidgetPalette.ink1(scheme))
                                    .lineLimit(1)
                                Text("\(etf.code) · \(etf.industry)")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetPalette.ink2(scheme))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text(
                                etf.deltaShare1d != nil
                                    ? CNFormatter.formatShares(d1, signed: true)
                                    : CNFormatter.formatYuan(etf.ntValue)
                            )
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(etf.deltaShare1d != nil ? barColor : WidgetPalette.ink1(scheme))
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .containerBackground(for: .widget) {
            WidgetPalette.noteBackground(scheme)
        }
    }

    private func headerTitle() -> String {
        switch entry.configuration.mode {
        case .industry:
            if let ind = entry.configuration.industry?.id {
                return "\(ind) · 国家队重仓"
            }
            return "行业国家队重仓 Top 3"
        case .etf, .topAnomalies:
            return "今日国家队异动 Top 3"
        }
    }

    private func resolveRows() -> [WidgetETFSignal] {
        if entry.configuration.mode == .industry, let ind = entry.configuration.industry?.id {
            let matching = entry.signals.etfSignals.filter { $0.industry == ind }
            if !matching.isEmpty { return Array(matching.prefix(3)) }
        }
        if !entry.signals.topAnomalies.isEmpty {
            return Array(entry.signals.topAnomalies.prefix(3))
        }
        return Array(entry.signals.etfSignals.prefix(3))
    }
}
