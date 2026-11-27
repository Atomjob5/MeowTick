import SwiftUI
import WidgetKit

struct SmallWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    let entry: RadarWidgetEntry

    var body: some View {
        let model = resolveDisplay()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                HStack(spacing: 5) {
                    WidgetCatEarMark(size: 14, color: WidgetPalette.sage(scheme))
                    Text(model.badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(WidgetPalette.sage(scheme))
                }
                Spacer()
                Text(CNFormatter.shortDate(entry.signals.tradeDate))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.ink3(scheme))
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(WidgetPalette.ink1(scheme))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(model.subtitle)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.ink2(scheme))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.primaryValue)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(model.primaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Rectangle()
                    .fill(WidgetPalette.hairline(scheme))
                    .frame(height: 0.5)

                Text(model.footer)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.ink2(scheme))
                    .lineLimit(1)
            }
        }
        .padding(14)
        .widgetURL(model.deepLink.url)
        .containerBackground(for: .widget) {
            WidgetPalette.noteBackground(scheme)
        }
    }

    private struct DisplayModel {
        let badge: String
        let title: String
        let subtitle: String
        let primaryValue: String
        let primaryColor: Color
        let footer: String
        let deepLink: DeepLink
    }

    private func resolveDisplay() -> DisplayModel {
        switch entry.configuration.mode {
        case .industry:
            let indName = entry.configuration.industry?.id
            let target = entry.signals.industryBriefs.first { $0.industry == indName }
                ?? entry.signals.industryBriefs.first
            if let ind = target {
                let delta = ind.deltaShare1d ?? 0
                let flow = ind.estNetFlow1d
                return DisplayModel(
                    badge: ind.isAnomaly ? "行业异动" : "行业雷达",
                    title: ind.industry,
                    subtitle: "\(ind.numEtfs)只 · 占比 \(CNFormatter.formatPercent(ind.ntRatio, decimals: 1))",
                    primaryValue: ind.deltaShare1d != nil
                        ? CNFormatter.formatShares(delta, signed: true)
                        : CNFormatter.formatYuan(ind.ntValue),
                    primaryColor: ind.deltaShare1d != nil
                        ? (delta >= 0 ? WidgetPalette.coral(scheme) : WidgetPalette.pine(scheme))
                        : WidgetPalette.ink1(scheme),
                    footer: flow != nil
                        ? "估算净流 \(CNFormatter.formatYuan(flow, signed: true))"
                        : "市值 \(CNFormatter.formatYuan(ind.ntValue))",
                    deepLink: .industry(name: ind.industry)
                )
            }
        case .etf, .topAnomalies:
            let target: WidgetETFSignal? = {
                if entry.configuration.mode == .etf, let code = entry.configuration.etf?.id {
                    return entry.signals.etfSignals.first { $0.code == code }
                }
                return entry.signals.topAnomalies.first ?? entry.signals.etfSignals.first
            }()
            if let etf = target {
                let delta = etf.deltaShare1d ?? 0
                return DisplayModel(
                    badge: etf.isAnomaly ? "喵票异动" : "国家队持仓",
                    title: etf.name,
                    subtitle: "\(etf.code) · \(etf.industry)",
                    primaryValue: etf.deltaShare1d != nil
                        ? CNFormatter.formatShares(delta, signed: true)
                        : CNFormatter.formatYuan(etf.ntValue),
                    primaryColor: etf.deltaShare1d != nil
                        ? (delta >= 0 ? WidgetPalette.coral(scheme) : WidgetPalette.pine(scheme))
                        : WidgetPalette.ink1(scheme),
                    footer: etf.estNetFlow1d != nil
                        ? "估算净流 \(CNFormatter.formatYuan(etf.estNetFlow1d, signed: true))"
                        : "国家队占比 \(CNFormatter.formatPercent(etf.ntRatio))",
                    deepLink: .etf(code: etf.code)
                )
            }
        }
        return DisplayModel(
            badge: "喵票雷达",
            title: "国家队 ETF",
            subtitle: "暂无数据",
            primaryValue: "--",
            primaryColor: WidgetPalette.ink2(scheme),
            footer: "打开 App 同步",
            deepLink: .radar
        )
    }
}
