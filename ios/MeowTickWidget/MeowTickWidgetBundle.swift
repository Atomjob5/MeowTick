import WidgetKit
import SwiftUI

@main
struct MeowTickWidgetBundle: WidgetBundle {
    var body: some Widget {
        MeowTickHomeWidget()
        MeowTickLockWidget()
    }
}

struct MeowTickHomeWidget: Widget {
    let kind: String = "MeowTickHomeWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: SelectRadarTargetIntent.self,
            provider: RadarTimelineProvider()
        ) { entry in
            switch entry.family {
            case .systemMedium:
                MediumWidgetView(entry: entry)
            default:
                SmallWidgetView(entry: entry)
            }
        }
        .configurationDisplayName("喵票资金雷达")
        .description("实时追踪国家队 ETF 异动与行业资金动向（长按可自定义盯盘目标）。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct MeowTickLockWidget: Widget {
    let kind: String = "MeowTickLockWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: SelectRadarTargetIntent.self,
            provider: RadarTimelineProvider()
        ) { entry in
            LockScreenWidgetView(entry: entry)
        }
        .configurationDisplayName("喵票锁屏雷达")
        .description("锁屏一目了然查看今日国家队异动榜首与活跃行业。")
        .supportedFamilies([.accessoryRectangular])
    }
}
