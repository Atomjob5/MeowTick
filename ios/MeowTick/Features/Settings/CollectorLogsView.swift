import SwiftUI

struct CollectorLogsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var runs: [CollectorRun] = []
    @State private var isLoading = true
    @State private var isSyncingAction = false
    @State private var showTokenSheet = false
    @State private var syncFeedbackTitle: String?
    @State private var syncFeedbackMessage: String?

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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    handleSyncTap()
                } label: {
                    HStack(spacing: 4) {
                        if isSyncingAction {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Text(isSyncingAction ? "同步中" : "立即同步")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                    .modifier(CollectorSyncGlassModifier(scheme: scheme, style: themeStyle))
                }
                .disabled(isSyncingAction)
                .accessibilityLabel("立即同步")
            }
        }
        .refreshable {
            runs = await store.loadCollectorRuns(force: true)
        }
        .task {
            runs = await store.loadCollectorRuns(force: true)
            isLoading = false
        }
        .sheet(isPresented: $showTokenSheet) {
            AdminTokenSheet()
        }
        .alert(
            syncFeedbackTitle ?? "",
            isPresented: Binding(
                get: { syncFeedbackTitle != nil },
                set: { if !$0 { syncFeedbackTitle = nil; syncFeedbackMessage = nil } }
            )
        ) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(syncFeedbackMessage ?? "")
        }
    }

    private func handleSyncTap() {
        guard watchStore.hasAdminToken else {
            showTokenSheet = true
            return
        }
        Task { await triggerSyncNow() }
    }

    private func triggerSyncNow() async {
        isSyncingAction = true
        defer { isSyncingAction = false }
        do {
            _ = try await watchStore.triggerSync(mode: "daily")
            syncFeedbackTitle = "已触发同步"
            syncFeedbackMessage = "GitHub Actions 采集任务已派发，预计约 1 分钟完成，下拉即可刷新最新日志。"
        } catch {
            syncFeedbackTitle = "触发同步失败"
            syncFeedbackMessage = error.localizedDescription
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

private struct CollectorSyncGlassModifier: ViewModifier {
    let scheme: ColorScheme
    let style: RadarThemeStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(MeowTheme.hairline(scheme, style: style), lineWidth: 0.7)
                        )
                )
        }
    }
}
