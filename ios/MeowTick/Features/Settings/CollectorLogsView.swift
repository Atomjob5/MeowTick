import SwiftUI

struct CollectorLogsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var runs: [CollectorRun] = []
    @State private var isLoading = true

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if isLoading && runs.isEmpty {
                    ProgressView()
                        .padding(.top, 40)
                } else {
                    ForEach(runs) { run in
                        runRow(run)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationTitle("采集日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task {
            runs = await store.loadCollectorRuns()
            isLoading = false
        }
    }

    private func runRow(_ run: CollectorRun) -> some View {
        let dotColor: Color = switch run.status {
        case "ok": MeowTheme.pine(scheme)
        case "warning": MeowTheme.malt(scheme)
        default: MeowTheme.coral(scheme)
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                    Text(run.runAtCn)
                        .meowNumeric(13.5, weight: .semibold)
                        .foregroundStyle(MeowTheme.ink1(scheme))
                }
                Spacer()
                Text("\(run.mode.uppercased()) · \(run.durationSec.map { String(format: "%.1fs", $0) } ?? "--")")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }

            HStack(spacing: 10) {
                Text("行情日 \(run.tradeDate ?? "--")")
                if let n = run.numNtEtfs {
                    Text("\(n) 只 ETF")
                }
                if run.isNewTradingDay {
                    TagPill("新交易日", kind: .newEntry)
                }
            }
            .meowNumeric(11.5, weight: .medium)
            .foregroundStyle(MeowTheme.ink2(scheme))

            ForEach(run.warningsJson, id: \.self) { w in
                Text("警告：\(w)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(MeowTheme.malt(scheme))
            }

            ForEach(run.errorsJson, id: \.self) { err in
                Text("错误：\(err)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(MeowTheme.coral(scheme))
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .airyCard(cornerRadius: 18)
    }
}
