import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct CollectorLogsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pageSize = 20

    @State private var runs: [CollectorRun] = []
    @State private var isInitialLoading = true
    @State private var isLoadingMore = false
    @State private var hasMore = true
    @State private var expandedIds: Set<Int> = []

    @State private var isSyncingAction = false
    @State private var showTokenSheet = false
    @State private var showFullBackfillSheet = false
    @State private var syncErrorMessage: String?

    private var activeMarketETFCount: Int {
        marketStore.snapshot.etfs.filter { $0.isActive && !$0.isExcluded }.count
    }

    @State private var toastTitle: String?
    @State private var toastSubtitle: String?
    @State private var toastDismissTask: Task<Void, Never>?

    private var hasActiveRuns: Bool {
        runs.contains(where: \.isActive)
    }

    private var groupedRuns: [TradeDateLogGroup] {
        var order: [String] = []
        var bucket: [String: [CollectorRun]] = [:]
        for run in runs {
            let key = (run.tradeDate?.isEmpty == false) ? run.tradeDate! : "__pending__"
            if bucket[key] == nil {
                order.append(key)
                bucket[key] = []
            }
            bucket[key]?.append(run)
        }
        return order.map { key in
            let items = bucket[key] ?? []
            let title: String
            if key == "__pending__" {
                title = "待定行情日"
            } else if let weekday = Self.weekdayLabel(for: key) {
                title = "行情日 \(key) · \(weekday)"
            } else {
                title = "行情日 \(key)"
            }
            return TradeDateLogGroup(id: key, title: title, runs: items)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if isInitialLoading && runs.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                                .padding(.top, 48)
                            Spacer()
                        }
                    } else if runs.isEmpty {
                        ContentUnavailableView(
                            "暂无采集日志",
                            systemImage: "tray",
                            description: Text("点击右上角「立即同步」触发采集，或下拉刷新检查最新状态。")
                        )
                        .padding(.top, 48)
                    } else {
                        ForEach(groupedRuns) { group in
                            sectionGroupView(group)
                        }
                        lazyFooterView
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())

            if let toastTitle {
                inPageToast(title: toastTitle, subtitle: toastSubtitle)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .opacity
                            )
                    )
                    .zIndex(10)
            }
        }
        .navigationTitle("采集日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        handleSyncTap(mode: "daily_sync", label: "每日增量")
                    } label: {
                        Label("每日增量同步", systemImage: "arrow.clockwise")
                    }
                    Button {
                        handleSyncTap(mode: "market_daily_sync", label: "全市场 ETF 同步")
                    } label: {
                        Label("全市场 ETF 同步", systemImage: "scope")
                    }
                    Button {
                        handleSyncTap(mode: "holder_sync", label: "股东信息")
                    } label: {
                        Label("股东信息同步", systemImage: "person.3.sequence")
                    }
                    Divider()
                    Button {
                        showFullBackfillSheet = true
                    } label: {
                        Label("历史数据回补", systemImage: "clock.arrow.circlepath")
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
            await reloadFirstPage(resetPaging: true)
        }
        .task {
            // 先用本地快照秒出首屏，再静默刷新第 1 页（符合 HIG Loading 规范）
            if runs.isEmpty && !store.snapshot.recentRuns16.isEmpty {
                runs = store.snapshot.recentRuns16
            }
            await reloadFirstPage(resetPaging: true)
            isInitialLoading = false
        }
        .task(id: hasActiveRuns) {
            guard hasActiveRuns else { return }
            while !Task.isCancelled && hasActiveRuns {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if Task.isCancelled { break }
                await pollLatestPageInPlace()
            }
        }
        .sheet(isPresented: $showTokenSheet) {
            AdminTokenSheet()
        }
        .sheet(isPresented: $showFullBackfillSheet) {
            MarketHistoryBackfillSheet(
                scope: "all",
                code: nil,
                industry: nil,
                displayTitle: activeMarketETFCount > 0 ? "全市场活跃 ETF（共 \(activeMarketETFCount) 只）" : "全市场活跃 ETF",
                earliestDate: "自动跳过已覆盖标的"
            ) { res in
                guard res.backfillTriggered == true else { return }
                showFullBackfillSheet = false
                Task { await handleBackfillSubmitted(res) }
            }
        }
        .alert(
            "触发同步失败",
            isPresented: Binding(
                get: { syncErrorMessage != nil },
                set: { if !$0 { syncErrorMessage = nil } }
            )
        ) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(syncErrorMessage ?? "")
        }
    }

    // MARK: - Section Group & Rows

    private func sectionGroupView(_ group: TradeDateLogGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(group.title)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                Spacer()
                Text("\(group.runs.count) 次记录")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle).opacity(0.85))
            }
            .padding(.horizontal, 6)

            VStack(spacing: 0) {
                ForEach(Array(group.runs.enumerated()), id: \.element.id) { idx, run in
                    if idx > 0 {
                        Divider()
                            .overlay(MeowTheme.hairline(scheme, style: themeStyle))
                            .padding(.horizontal, 15)
                    }
                    runRow(run)
                        .onAppear {
                            maybeLoadMore(currentRun: run)
                        }
                }
            }
            .airyCard(cornerRadius: 20)
        }
    }

    private func runRow(_ run: CollectorRun) -> some View {
        let isExpanded = expandedIds.contains(run.id)
        let attempt = run.attemptCount ?? 0
        let maxAttempts = run.maxAttempts ?? 3
        let showAttempt = attempt > 1 || run.status == "pending" || run.status == "running"
        let hasAlerts = !run.warningsJson.isEmpty || !run.errorsJson.isEmpty
        let totalAlerts = run.warningsJson.count + run.errorsJson.count
        let previewText = run.errorsJson.first ?? run.warningsJson.first ?? ""
        let previewPrefix = run.errorsJson.isEmpty ? "警告：" : "错误："
        let previewColor = run.errorsJson.isEmpty ? MeowTheme.malt(scheme) : MeowTheme.coral(scheme)
        let durationLabel: String = {
            if let sec = run.durationSec {
                return String(format: "%.1fs", sec)
            }
            if run.status == "running" { return "执行中" }
            if run.status == "pending" { return "排队中" }
            return "--"
        }()

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                toggleExpand(run.id)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    // 第 1 行：语义图标 + 任务名 + [定时] + [新交易日] + 耗时 + 展开箭头
                    HStack(spacing: 6) {
                        statusSymbolView(run.status)
                        Text(run.displayTaskName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                            .lineLimit(1)

                        if run.isScheduled {
                            Text("定时")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
                                )
                        }

                        if run.isNewTradingDay {
                            Text("新交易日")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(MeowTheme.accentBg(scheme, style: themeStyle))
                                )
                        }

                        Spacer(minLength: 8)

                        Text(durationLabel)
                            .meowNumeric(12, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(
                                reduceMotion ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.20),
                                value: isExpanded
                            )
                    }

                    // 第 2 行：时间 + 可选重试次数 / 执行中当前阶段
                    HStack(spacing: 6) {
                        Text(run.displayTimeOnly)
                        if showAttempt && maxAttempts > 0 {
                            Text("·").opacity(0.45)
                            Text("第 \(max(1, attempt))/\(maxAttempts) 次")
                        }
                        if !isExpanded, let activeTitle = run.activeStepTitle {
                            Text("·").opacity(0.45)
                            Text("正在\(activeTitle)...")
                                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                .lineLimit(1)
                        }
                    }
                    .meowNumeric(12, weight: .medium)
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    .padding(.leading, 21)

                    // 收起态单行告警/错误摘要
                    if !isExpanded && hasAlerts {
                        HStack(spacing: 6) {
                            Text("\(previewPrefix)\(previewText)")
                                .font(.system(size: 12))
                                .foregroundStyle(previewColor)
                                .lineLimit(1)
                            if totalAlerts > 1 {
                                Text("+\(totalAlerts - 1)")
                                    .meowNumeric(11, weight: .semibold)
                                    .foregroundStyle(previewColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(previewColor.opacity(0.14)))
                            }
                        }
                        .padding(.leading, 21)
                        .padding(.top, 1)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(AiryPressButtonStyle())
            .accessibilityLabel("\(run.displayTaskName)，\(run.statusDisplayTitle)\(run.isScheduled ? "，定时" : "")\(run.isNewTradingDay ? "，新交易日" : "")，时间 \(run.displayTimeOnly)，耗时 \(durationLabel)")
            .accessibilityHint(isExpanded ? "双击收起执行步骤" : "双击展开执行步骤详情")

            // 展开态：竖向步骤条 + 完整告警/错误 + 任务元信息
            if isExpanded {
                expandedStepPanel(run)
                    .padding(.leading, 36)
                    .padding(.trailing, 15)
                    .padding(.bottom, 13)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top))
                    )
            }
        }
    }

    private func expandedStepPanel(_ run: CollectorRun) -> some View {
        let steps = run.resolvedSteps
        let attempt = max(1, run.attemptCount ?? 1)
        let maxAttempts = run.maxAttempts ?? 3

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    verticalStepItem(step: step, isLast: index == steps.count - 1)
                }
            }

            if !run.warningsJson.isEmpty || !run.errorsJson.isEmpty {
                Divider().overlay(MeowTheme.hairline(scheme, style: themeStyle))
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(run.warningsJson.enumerated()), id: \.offset) { _, warning in
                        Text("警告：\(warning)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(MeowTheme.malt(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(run.errorsJson.enumerated()), id: \.offset) { _, err in
                        Text("错误：\(err)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(MeowTheme.coral(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider().overlay(MeowTheme.hairline(scheme, style: themeStyle))

            HStack {
                Text("任务 #\(run.id)")
                Spacer()
                Text("重试 \(attempt)/\(maxAttempts)")
            }
            .meowNumeric(11, weight: .medium)
            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
        )
    }

    private func verticalStepItem(step: CollectorStep, isLast: Bool) -> some View {
        let nodeColor: Color = {
            switch step.status {
            case "done": return MeowTheme.pine(scheme)
            case "running": return MeowTheme.accent(scheme, style: themeStyle)
            case "warning": return MeowTheme.malt(scheme)
            case "error": return MeowTheme.coral(scheme)
            default: return MeowTheme.ink3(scheme, style: themeStyle)
            }
        }()
        let titleColor: Color = {
            switch step.status {
            case "running": return MeowTheme.accent(scheme, style: themeStyle)
            case "warning": return MeowTheme.malt(scheme)
            case "error": return MeowTheme.coral(scheme)
            case "pending": return MeowTheme.ink2(scheme, style: themeStyle)
            default: return MeowTheme.ink1(scheme, style: themeStyle)
            }
        }()
        let lineColor: Color = (step.status == "done" || step.status == "warning")
            ? nodeColor.opacity(0.45)
            : MeowTheme.hairline(scheme, style: themeStyle)

        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 2) {
                stepNodeGlyph(status: step.status, color: nodeColor)
                    .frame(width: 14, height: 18)
                if !isLast {
                    Rectangle()
                        .fill(lineColor)
                        .frame(width: 1.5)
                        .frame(minHeight: 14, maxHeight: .infinity)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(step.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(titleColor)
                    Spacer(minLength: 4)
                    if let at = step.at, !at.isEmpty {
                        Text(at)
                            .meowNumeric(11, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    }
                }
                if let detail = step.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, isLast ? 0 : 10)
        }
    }

    @ViewBuilder
    private func stepNodeGlyph(status: String, color: Color) -> some View {
        switch status {
        case "done":
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
        case "running":
            ProgressView()
                .controlSize(.mini)
                .tint(color)
        case "warning":
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
        case "error":
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
        default:
            Circle()
                .stroke(color, lineWidth: 1.5)
                .frame(width: 9, height: 9)
        }
    }

    @ViewBuilder
    private func statusSymbolView(_ status: String) -> some View {
        switch status {
        case "ok":
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(MeowTheme.pine(scheme))
        case "warning":
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.malt(scheme))
        case "error":
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(MeowTheme.coral(scheme))
        case "running":
            ProgressView()
                .controlSize(.mini)
                .tint(MeowTheme.accent(scheme, style: themeStyle))
                .frame(width: 15, height: 15)
        default:
            Image(systemName: "clock.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
        }
    }

    // MARK: - Lazy Load Footer & In-Page Toast

    @ViewBuilder
    private var lazyFooterView: some View {
        if isLoadingMore {
            HStack(spacing: 8) {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                Text("正在懒加载更早日志...")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                Spacer()
            }
            .padding(.vertical, 8)
        } else if !hasMore && !runs.isEmpty {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(MeowTheme.hairline(scheme, style: themeStyle))
                    .frame(height: 0.7)
                Text("已加载全部 \(runs.count) 条日志")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle).opacity(0.75))
                    .fixedSize()
                Rectangle()
                    .fill(MeowTheme.hairline(scheme, style: themeStyle))
                    .frame(height: 0.7)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func inPageToast(title: String, subtitle: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MeowTheme.pine(scheme))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .airyCard(cornerRadius: 16)
        .onTapGesture {
            dismissToast()
        }
    }

    // MARK: - Actions & Data Loading

    private func toggleExpand(_ id: Int) {
        let anim: Animation = reduceMotion
            ? .easeOut(duration: 0.14)
            : .timingCurve(0.23, 1, 0.32, 1, duration: 0.22)
        withAnimation(anim) {
            if expandedIds.contains(id) {
                expandedIds.remove(id)
            } else {
                expandedIds.insert(id)
            }
        }
    }

    private func reloadFirstPage(resetPaging: Bool) async {
        let page = await store.loadCollectorRunsPage(limit: pageSize, beforeId: nil)
        if !page.runs.isEmpty || page.fromRemote {
            runs = page.runs
        }
        if resetPaging {
            hasMore = page.fromRemote && page.runs.count >= pageSize
        }
    }

    private func pollLatestPageInPlace() async {
        let page = await store.loadCollectorRunsPage(limit: pageSize, beforeId: nil)
        guard page.fromRemote, !page.runs.isEmpty else { return }
        let updatedById = Dictionary(uniqueKeysWithValues: page.runs.map { ($0.id, $0) })
        let existingIds = Set(runs.map(\.id))
        let newlyInserted = page.runs.filter { !existingIds.contains($0.id) }
        let mergedExisting = runs.map { updatedById[$0.id] ?? $0 }
        let combined = newlyInserted + mergedExisting
        runs = combined.sorted { $0.id > $1.id }
    }

    private func maybeLoadMore(currentRun: CollectorRun) {
        guard hasMore, !isLoadingMore, !runs.isEmpty else { return }
        let triggerIndex = max(0, runs.count - 4)
        guard let idx = runs.firstIndex(where: { $0.id == currentRun.id }), idx >= triggerIndex else {
            return
        }
        Task { await loadNextPage() }
    }

    private func loadNextPage() async {
        guard hasMore, !isLoadingMore, let lastId = runs.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let page = await store.loadCollectorRunsPage(limit: pageSize, beforeId: lastId)
        if !page.fromRemote || page.runs.isEmpty {
            hasMore = false
            return
        }
        let existingIds = Set(runs.map(\.id))
        let appended = page.runs.filter { !existingIds.contains($0.id) }
        runs.append(contentsOf: appended)
        hasMore = page.runs.count >= pageSize && !appended.isEmpty
    }

    private func handleSyncTap(mode: String, label: String) {
        guard marketStore.hasAdminToken else {
            showTokenSheet = true
            return
        }
        Task { await triggerSyncNow(mode: mode, label: label) }
    }

    private func triggerSyncNow(mode: String, label: String) async {
        isSyncingAction = true
        defer { isSyncingAction = false }
        do {
            let resp = try await marketStore.triggerSync(mode: mode)
            await pollLatestPageInPlace()
            if let taskId = resp.taskId {
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.22)) {
                    expandedIds.insert(taskId)
                }
                showToast(
                    title: "\(label)已入队",
                    subtitle: "任务 #\(taskId) 已自动展开，每 6 秒静默刷新进度"
                )
            } else {
                if let topId = runs.first?.id {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.22)) {
                        expandedIds.insert(topId)
                    }
                }
                showToast(
                    title: "\(label)已派发",
                    subtitle: "已自动展开，等待执行器更新进度"
                )
            }
            #if canImport(UIKit)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #endif
        } catch {
            syncErrorMessage = error.localizedDescription
            #if canImport(UIKit)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            #endif
        }
    }

    private func handleBackfillSubmitted(_ resp: MarketMutationResponse) async {
        await pollLatestPageInPlace()
        if let taskId = resp.taskId {
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.22)) {
                expandedIds.insert(taskId)
            }
        } else if let topId = runs.first?.id {
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.22)) {
                expandedIds.insert(topId)
            }
        }
        let taskPart = resp.taskId.map { "任务 #\($0)" } ?? "回补任务"
        let countText: String = {
            let cnt = resp.targetCount.map { "\($0) 只待补" }
            let batch = (resp.batchCount ?? 1) > 1 ? "分 \(resp.batchCount ?? 1) 批" : nil
            return [cnt, batch].compactMap { $0 }.joined(separator: " · ")
        }()
        let skippedText = (resp.skippedCount ?? 0) > 0 ? "，跳过 \(resp.skippedCount ?? 0) 只已覆盖" : ""
        let detail = [taskPart, countText].filter { !$0.isEmpty }.joined(separator: " · ") + skippedText
        showToast(
            title: "历史数据回补已入队",
            subtitle: detail.isEmpty ? "已自动展开，每 6 秒静默刷新进度" : "\(detail)，每 6 秒静默刷新进度"
        )
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    private func showToast(title: String, subtitle: String?) {
        toastDismissTask?.cancel()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.24)) {
            toastTitle = title
            toastSubtitle = subtitle
        }
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            dismissToast()
        }
    }

    private func dismissToast() {
        withAnimation(.easeOut(duration: 0.18)) {
            toastTitle = nil
            toastSubtitle = nil
        }
    }

    private static func weekdayLabel(for dateString: String) -> String? {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        fmt.dateFormat = "yyyy-MM-dd"
        guard let d = fmt.date(from: dateString) else { return nil }
        let wd = Calendar(identifier: .gregorian).component(.weekday, from: d)
        let labels = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return (1...7).contains(wd) ? labels[wd] : nil
    }
}

private struct TradeDateLogGroup: Identifiable {
    let id: String
    let title: String
    let runs: [CollectorRun]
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
