import SwiftUI
import WidgetKit

struct LockScreenWidgetView: View {
    let entry: RadarWidgetEntry

    var body: some View {
        let top = entry.signals.topAnomalies.first ?? entry.signals.etfSignals.first
        let activeIndustries = entry.signals.industryBriefs
            .filter { $0.deltaShare1d != nil }
            .prefix(2)

        VStack(alignment: .leading, spacing: 2) {
            HStack {
                HStack(spacing: 4) {
                    WidgetCatEarMark(size: 12, color: .primary)
                    Text("喵票雷达")
                        .font(.system(size: 11, weight: .semibold))
                }
                Spacer()
                Text("\(CNFormatter.slashDate(entry.signals.tradeDate)) T+1")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if let top {
                let d1Str = top.deltaShare1d.map { CNFormatter.formatShares($0, signed: true) }
                    ?? CNFormatter.formatYuan(top.ntValue)
                Text("异动 · \(top.name) \(d1Str)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text("国家队持仓 \(CNFormatter.formatYuan(entry.signals.totalNtValue))")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }

            if !activeIndustries.isEmpty {
                let summary = activeIndustries.map { ind in
                    let d = CNFormatter.formatShares(ind.deltaShare1d, signed: true, compactUnit: true)
                    return "\(ind.industry) \(d)"
                }.joined(separator: " · ")
                Text(summary)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .widgetURL(DeepLink.radar.url)
        .containerBackground(for: .widget) {
            Color.clear
        }
    }
}
