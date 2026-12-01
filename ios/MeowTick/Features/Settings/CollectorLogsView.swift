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
                Menu {
                    Button {
                        handleSyncTap(mode: "daily_sync")
                    } label: {
                        Label("每日增量同步", systemImage: "arrow.clockwise")
                    }
                    Button {
                        handleSyncTap(mode: "holder_sync")
                    } label: {
                        Label("股东信息同步", systemImage: "person.3.sequence")
                    }
                    Button {
                        handleSyncTap(mode: "watch_pool_sync")
                    } label: {
                        Label("关注池同步", systemImage: "scope")
                    }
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

    private func handleSyncTap(mode: String) {
        guard watchStore.hasAdminToken else {
            showTokenSheet = true
            return
        }
        Task { await triggerSyncNow(mode: mode) }
    }

    private func triggerSyncNow(mode: String) async {
        isSyncingAction = true
        defer { isSyncingAction = false }
        do {
            let resp = try await watchStore.triggerSync(mode: mode)
            runs = await store.loadCollectorRuns(force: true)
            syncFeedbackTitle = "已入队并触发同步"
            if let taskId = resp.taskId {
                syncFeedbackMessage = "任务 #\(taskId) 已写入队列并派发 GitHub Actions，下拉即可刷新执行进度。"
            } else {
                syncFeedbackMessage = "GitHub Actions 采集任务已派发，预计约 1 分钟完成，下拉即可刷新最新日志。"
            }
        } catch {
            syncFeedbackTitle = "触发同步失败"
            syncFeedbackMessage = error.localizedDescription
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "ok": return MeowTheme.pine(scheme)
        case "warning": return MeowTheme.malt(scheme)
        case "error": return MeowTheme.coral(scheme)
        case "running": return MeowTheme.accent(scheme, style: themeStyle)
        case "pending", "cancelled": return MeowTheme.ink3(scheme, style: themeStyle)
        default: return MeowTheme.ink3(scheme, style: themeStyle)
        }
    }

    private func runRow(_ run: CollectorRun) -> some View {
        let dotColor = statusColor(run.status)
        let attempt = run.attemptCount ?? 0
        let maxAttempts = run.maxAttempts ?? 3
        let showAttempt = attempt > 1 || run.status == "pending" || run.status == "running"

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(dotColor).frame(width: 7, height: 7)
                Text(run.displayTaskName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme))
                Text(run.statusDisplayTitle)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(dotColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(dotColor.opacity(0.14)))
                if showAttempt && maxAttempts > 0 {
                    Text("第 \(max(1, attempt))/\(maxAttempts) 次")
                        .meowNumeric(10.5, weight: .medium)
                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                }
                Spacer()
                Text(run.durationSec.map { String(format: "%.1fs", $0) } ?? "--")
                    .meowNumeric(11.5, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }

            HStack(spacing: 8) {
                Text(run.runAtCn)
                Text("·")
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
