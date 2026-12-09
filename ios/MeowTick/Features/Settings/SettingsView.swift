import SwiftUI

struct SettingsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var showSupabaseSheet = false
    @State private var showAdminTokenSheet = false
    @State private var showClearAlert = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("设置")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))

                syncHealthSection
                watchPoolMaintenanceSection
                dataServiceSection
                appearanceSection
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationBarHidden(true)
        .refreshable {
            await store.resetConnection()
            await watchStore.resetConnection()
            async let r: Void = store.refresh(forceFull: true)
            async let w: Void = watchStore.refresh()
            _ = await (r, w)
        }
        .sheet(isPresented: $showSupabaseSheet) {
            SupabaseConfigSheet()
        }
        .sheet(isPresented: $showAdminTokenSheet) {
            AdminTokenSheet()
        }
        .alert("清理离线磁盘缓存", isPresented: $showClearAlert) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) {
                Task { await store.clearDiskCache() }
            }
        } message: {
            Text("将清空已缓存的快照与历史 K 线数据（不影响本地自选），下次联网自动重新同步。")
        }
    }

    private var syncHealthSection: some View {
        let runs = Array(store.snapshot.recentRuns16.prefix(16))
        let latest = runs.first
        let statusTitle: String = {
            switch latest?.status {
            case "ok": return "数据已是最新"
            case "warning": return "最近采集含警告"
            case "error": return "最近采集异常"
            case "running": return "数据同步中"
            case "pending": return "任务等待执行"
            case "cancelled": return "最近任务已取消"
            default: return "就绪"
            }
        }()

        return VStack(alignment: .leading, spacing: 9) {
            Text("采集与同步")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme))

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(statusColor(latest?.status))
                                .frame(width: 7, height: 7)
                            Text(statusTitle)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(MeowTheme.ink1(scheme))
                        }
                        Spacer()
                        Text("\(store.snapshot.meta?.tradeDate ?? "--") T+1")
                            .meowNumeric(12, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme))
                    }

                    // 16 格采集心跳条（最新在右）
                    HStack(spacing: 4) {
                        let padded = Array(repeating: CollectorRun?.none, count: max(0, 16 - runs.count))
                            + runs.reversed().map(Optional.some)
                        ForEach(Array(padded.enumerated()), id: \.offset) { _, run in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(run.map { statusColor($0.status) } ?? MeowTheme.bgSurfaceSoft(scheme))
                                .frame(maxWidth: .infinity)
                                .frame(height: 14)
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 14)

                Divider().overlay(MeowTheme.hairline(scheme)).padding(.horizontal, 15)

                Button {
                    router.settingsPath.append(RadarRoute.collectorLogs)
                } label: {
                    HStack {
                        Text("查看采集日志")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())
            }
            .airyCard(cornerRadius: 22)
        }
    }

    private var watchPoolMaintenanceSection: some View {
        let unlocked = watchStore.hasAdminToken
        let tokenDot = unlocked ? MeowTheme.pine(scheme) : MeowTheme.malt(scheme)
        let tokenText = unlocked ? "已解锁 · Keychain" : "未解锁 · 点击验证"

        return VStack(alignment: .leading, spacing: 9) {
            Text("ETF 关注维护")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))

            VStack(spacing: 0) {
                Button {
                    showAdminTokenSheet = true
                } label: {
                    HStack {
                        Text("维护口令")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        Spacer()
                        HStack(spacing: 6) {
                            Circle().fill(tokenDot).frame(width: 6, height: 6)
                            Text(tokenText)
                                .meowNumeric(12.5, weight: .semibold)
                                .foregroundStyle(tokenDot)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())

                Divider().overlay(MeowTheme.hairline(scheme, style: themeStyle)).padding(.horizontal, 15)

                Button {
                    router.settingsPath.append(RadarRoute.watchIndustriesManage)
                } label: {
                    HStack {
                        Text("行业维护")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        Spacer()
                        Text("\(watchStore.snapshot.industries.count) 个行业")
                            .meowNumeric(12.5, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())

                Divider().overlay(MeowTheme.hairline(scheme, style: themeStyle)).padding(.horizontal, 15)

                Button {
                    router.settingsPath.append(RadarRoute.watchETFsManage)
                } label: {
                    HStack {
                        Text("ETF 维护")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        Spacer()
                        Text("\(watchStore.snapshot.etfs.count) 只标的")
                            .meowNumeric(12.5, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())
            }
            .airyCard(cornerRadius: 22)
        }
    }

    private var dataServiceSection: some View {
        let configured = SupabaseConfig.current().isConfigured
        let statusText: String = {
            if !configured { return "未配置 · 点击填入" }
            if store.isRefreshing { return "连接测试中..." }
            switch store.syncState {
            case let .live(ms): return "\(ms)ms · 代理直连"
            case .syncing: return "连接测试中..."
            case .offlineCached: return "离线缓存"
            case .seedOnly: return "内置快照"
            }
        }()
        let dotColor: Color = {
            if !configured { return MeowTheme.malt(scheme) }
            return store.syncState.isHealthyLive ? MeowTheme.pine(scheme) : MeowTheme.malt(scheme)
        }()

        return VStack(alignment: .leading, spacing: 9) {
            Text("数据服务")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme))

            VStack(spacing: 0) {
                Button {
                    showSupabaseSheet = true
                } label: {
                    HStack {
                        Text("Supabase Postgres")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme))
                        Spacer()
                        HStack(spacing: 6) {
                            Circle().fill(dotColor).frame(width: 6, height: 6)
                            Text(statusText)
                                .meowNumeric(12.5, weight: .semibold)
                                .foregroundStyle(dotColor)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())

                Divider().overlay(MeowTheme.hairline(scheme)).padding(.horizontal, 15)

                Button {
                    showClearAlert = true
                } label: {
                    HStack {
                        Text("离线磁盘缓存")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme))
                        Spacer()
                        Text(CNFormatter.formatBytes(store.cacheBytes))
                            .meowNumeric(13, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AiryPressButtonStyle())
            }
            .airyCard(cornerRadius: 22)
        }
    }

    private var appearanceSection: some View {
        @Bindable var bindablePrefs = prefs

        return VStack(alignment: .leading, spacing: 9) {
            Text("外观与偏好")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme))

            VStack(spacing: 0) {
                HStack {
                    Text("外观主题")
                        .font(.system(size: 14.5))
                        .foregroundStyle(MeowTheme.ink1(scheme))
                    Spacer()
                    Picker("外观主题", selection: $bindablePrefs.appearanceMode) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(MeowTheme.accent(scheme, style: themeStyle))
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 8)

                Divider().overlay(MeowTheme.hairline(scheme)).padding(.horizontal, 15)

                Toggle(isOn: $bindablePrefs.redUpGreenDown) {
                    Text("A 股红涨绿跌")
                        .font(.system(size: 14.5))
                        .foregroundStyle(MeowTheme.ink1(scheme))
                }
                .tint(MeowTheme.coral(scheme))
                .padding(.horizontal, 15)
                .padding(.vertical, 10)

                Divider().overlay(MeowTheme.hairline(scheme)).padding(.horizontal, 15)

                HStack {
                    Text("异动判定阈值")
                        .font(.system(size: 14.5))
                        .foregroundStyle(MeowTheme.ink1(scheme))
                    Spacer()
                    Text("≥3% / ≥1亿 / 5日≥8%")
                        .meowNumeric(12.5, weight: .medium)
                        .foregroundStyle(MeowTheme.ink2(scheme))
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 13)
            }
            .airyCard(cornerRadius: 22)

            Text("公开数据口径：时间均以北京时间（UTC+8）为准；ETF 份额采用 T+1 披露；十大持有人源自半年报与年报。")
                .font(.system(size: 11))
                .foregroundStyle(MeowTheme.ink3(scheme))
                .padding(.horizontal, 4)
                .padding(.top, 2)
        }
    }

    private func statusColor(_ status: String?) -> Color {
        switch status {
        case "ok": return MeowTheme.pine(scheme)
        case "warning": return MeowTheme.malt(scheme)
        case "error": return MeowTheme.coral(scheme)
        case "running": return MeowTheme.accent(scheme, style: themeStyle)
        case "pending", "cancelled": return MeowTheme.ink3(scheme, style: themeStyle)
        default: return MeowTheme.ink3(scheme)
        }
    }
}

// MARK: - 维护口令验证弹层

struct AdminTokenSheet: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var tokenInput = ""
    @State private var isVerifying = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("输入 MEOWTICK_ADMIN_TOKEN", text: $tokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("管理口令")
                } footer: {
                    Text("口令仅保存于本机 iOS Keychain，用于鉴权写入 Supabase `watch-pool` Edge Function。")
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    }
                }

                Section {
                    Button {
                        Task { await verifyToken() }
                    } label: {
                        HStack {
                            Spacer()
                            if isVerifying {
                                ProgressView()
                            } else {
                                Text("验证并解锁")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isVerifying)
                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                }

                if watchStore.hasAdminToken {
                    Section {
                        Button(role: .destructive) {
                            watchStore.clearAdminToken()
                            dismiss()
                        } label: {
                            HStack {
                                Spacer()
                                Text("清除本机已存口令")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .navigationTitle("维护口令")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func verifyToken() async {
        isVerifying = true
        errorText = nil
        defer { isVerifying = false }
        do {
            try await watchStore.verifyAndSaveToken(tokenInput)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 行业维护页（单笔增删改 + 拖拽排序 + 国家队批量导入）

struct WatchIndustryManageView: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(RadarStore.self) private var radarStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var showCreateSheet = false
    @State private var showImportSheet = false
    @State private var showTokenSheet = false
    @State private var renameTarget: WatchIndustryItem?
    @State private var migrateTarget: WatchIndustryItem?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if !watchStore.hasAdminToken {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(MeowTheme.malt(scheme))
                        Text("需先解锁维护口令才能提交修改")
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Button("解锁") {
                            showTokenSheet = true
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                    }
                }
                .listRowBackground(MeowTheme.maltBg(scheme))
            }

            Section {
                if watchStore.snapshot.industries.isEmpty {
                    Text("暂无关注行业，请点击右上角「+」新增或从国家队导入。")
                        .font(.system(size: 13))
                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                        .listRowBackground(MeowTheme.bgSurface(scheme, style: themeStyle))
                } else {
                    ForEach(watchStore.snapshot.industries) { ind in
                        Button {
                            renameTarget = ind
                        } label: {
                            HStack {
                                IndustryIconBadge(industry: ind.industry, size: 32)
                                Text(ind.industry)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Spacer()
                                Text("\(ind.numEtfs) 只标的")
                                    .meowNumeric(12.5, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            }
                        }
                        .listRowBackground(MeowTheme.bgSurface(scheme, style: themeStyle))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                handleDeleteTap(ind)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                    .onMove(perform: handleMove)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .navigationTitle("行业维护")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Label("新增行业", systemImage: "plus.circle")
                    }
                    Button {
                        showImportSheet = true
                    } label: {
                        Label("从国家队导入", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                }
                .accessibilityLabel("新增或导入行业")
            }
        }
        .refreshable {
            await watchStore.refresh()
        }
        .sheet(isPresented: $showTokenSheet) {
            AdminTokenSheet()
        }
        .sheet(isPresented: $showCreateSheet) {
            EditWatchIndustrySheet(existing: nil)
        }
        .sheet(item: $renameTarget) { target in
            EditWatchIndustrySheet(existing: target)
        }
        .sheet(isPresented: $showImportSheet) {
            ImportNTIndustriesSheet()
        }
        .sheet(item: $migrateTarget) { source in
            MigrateDeleteIndustrySheet(sourceIndustry: source)
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func handleDeleteTap(_ ind: WatchIndustryItem) {
        if ind.numEtfs > 0 {
            migrateTarget = ind
        } else {
            Task {
                do {
                    try await watchStore.deleteIndustry(ind.industry)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func handleMove(from source: IndexSet, to destination: Int) {
        var names = watchStore.snapshot.industries.map(\.industry)
        names.move(fromOffsets: source, toOffset: destination)
        Task {
            do {
                try await watchStore.reorderIndustries(names)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct EditWatchIndustrySheet: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(RadarStore.self) private var radarStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let existing: WatchIndustryItem?
    @State private var name = ""
    @State private var isSaving = false
    @State private var errorText: String?

    private var existingNames: Set<String> {
        Set(watchStore.snapshot.industries.map(\.industry))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchResults: [ETFIndustryCatalog.Entry] {
        ETFIndustryCatalog.search(
            query: name,
            extraIndustries: radarStore.snapshot.industries.map(\.industry)
        )
    }

    private var canQuickCreateCustom: Bool {
        !trimmedName.isEmpty
            && !existingNames.contains(trimmedName)
            && !searchResults.contains { $0.name == trimmedName }
    }

    var body: some View {
        NavigationStack {
            Form {
                if existing == nil {
                    Section("搜索或输入行业名称") {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                            TextField("搜索如：半导体、红利、人工智能", text: $name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !name.isEmpty {
                                Button {
                                    name = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 15))
                                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let errorText {
                        Section {
                            Text(errorText)
                                .font(.system(size: 13))
                                .foregroundStyle(MeowTheme.coral(scheme))
                        }
                    }

                    if canQuickCreateCustom {
                        Section {
                            Button {
                                Task { await save(industryName: trimmedName) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                    Text("新建自定义行业「\(trimmedName)」")
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                    Spacer()
                                }
                            }
                            .disabled(isSaving)
                        }
                    }

                    Section("常用 ETF 行业（点击快速添加）") {
                        if searchResults.isEmpty {
                            Text("未匹配到预设行业，可点击上方或右上角直接新建「\(trimmedName)」。")
                                .font(.system(size: 13))
                                .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                        } else {
                            ForEach(searchResults) { entry in
                                let alreadyAdded = existingNames.contains(entry.name)
                                Button {
                                    guard !alreadyAdded else { return }
                                    Task { await save(industryName: entry.name) }
                                } label: {
                                    HStack(spacing: 10) {
                                        IndustryIconBadge(industry: entry.name, size: 28)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(entry.name)
                                                .font(.system(size: 14.5, weight: .medium))
                                                .foregroundStyle(alreadyAdded ? MeowTheme.ink3(scheme, style: themeStyle) : MeowTheme.ink1(scheme, style: themeStyle))
                                            if !entry.keywords.isEmpty {
                                                Text(entry.keywords.prefix(3).joined(separator: " · "))
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        if alreadyAdded {
                                            Text("已添加")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                                        } else {
                                            Text("添加")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4)
                                                .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))
                                        }
                                    }
                                }
                                .disabled(alreadyAdded || isSaving)
                            }
                        }
                    }
                } else {
                    Section("行业名称") {
                        TextField("例如：半导体芯片、红利低波", text: $name)
                    }

                    if let errorText {
                        Section {
                            Text(errorText)
                                .font(.system(size: 13))
                                .foregroundStyle(MeowTheme.coral(scheme))
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "新建行业" : "重命名行业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task { await save(industryName: trimmedName) }
                    }
                    .disabled(trimmedName.isEmpty || isSaving || (existing == nil && existingNames.contains(trimmedName)))
                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                }
            }
            .onAppear {
                if let existing {
                    name = existing.industry
                }
            }
        }
    }

    private func save(industryName: String) async {
        let trimmed = industryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSaving = true
        errorText = nil
        defer { isSaving = false }
        do {
            try await watchStore.upsertIndustry(oldIndustry: existing?.industry, industry: trimmed)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct MigrateDeleteIndustrySheet: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let sourceIndustry: WatchIndustryItem
    @State private var targetIndustry = ""
    @State private var isDeleting = false
    @State private var errorText: String?

    private var candidateTargets: [WatchIndustryItem] {
        watchStore.snapshot.industries.filter { $0.industry != sourceIndustry.industry }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("「\(sourceIndustry.industry)」下仍有 \(sourceIndustry.numEtfs) 只关注 ETF，请先选择迁移目标行业后再删除。")
                        .font(.system(size: 13))
                        .foregroundStyle(MeowTheme.ink2(scheme))
                }

                if candidateTargets.isEmpty {
                    Section {
                        Text("当前没有其他行业可供迁移，请先新建一个目标行业或先清空该行业下的 ETF。")
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    }
                } else {
                    Section("迁移至目标行业") {
                        Picker("目标行业", selection: $targetIndustry) {
                            ForEach(candidateTargets) { ind in
                                Text(ind.industry).tag(ind.industry)
                            }
                        }
                    }

                    if let errorText {
                        Section {
                            Text(errorText)
                                .font(.system(size: 13))
                                .foregroundStyle(MeowTheme.coral(scheme))
                        }
                    }

                    Section {
                        Button(role: .destructive) {
                            Task { await performDelete() }
                        } label: {
                            HStack {
                                Spacer()
                                if isDeleting {
                                    ProgressView()
                                } else {
                                    Text("迁移并删除「\(sourceIndustry.industry)」")
                                        .fontWeight(.semibold)
                                }
                                Spacer()
                            }
                        }
                        .disabled(targetIndustry.isEmpty || isDeleting)
                    }
                }
            }
            .navigationTitle("迁移并删除行业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                if targetIndustry.isEmpty {
                    targetIndustry = candidateTargets.first?.industry ?? ""
                }
            }
        }
    }

    private func performDelete() async {
        isDeleting = true
        errorText = nil
        defer { isDeleting = false }
        do {
            try await watchStore.deleteIndustry(sourceIndustry.industry, migrateTo: targetIndustry)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct ImportNTIndustriesSheet: View {
    @Environment(RadarStore.self) private var radarStore
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var selectedIndustries: Set<String> = []
    @State private var includeEtfs = true
    @State private var isImporting = false
    @State private var errorText: String?

    private var existingNames: Set<String> {
        Set(watchStore.snapshot.industries.map(\.industry))
    }

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: 98), spacing: 10)]

        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("已存在行业自动跳过 · 本次已选 \(selectedIndustries.count) 项")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                        ForEach(radarStore.snapshot.industries) { ind in
                            let alreadyExists = existingNames.contains(ind.industry)
                            let isSelected = selectedIndustries.contains(ind.industry)

                            Button {
                                guard !alreadyExists else { return }
                                if isSelected {
                                    selectedIndustries.remove(ind.industry)
                                } else {
                                    selectedIndustries.insert(ind.industry)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if isSelected {
                                        Circle()
                                            .fill(MeowTheme.accent(scheme, style: themeStyle))
                                            .frame(width: 6, height: 6)
                                    }
                                    Text(alreadyExists ? "\(ind.industry) ✓" : ind.industry)
                                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(
                                    alreadyExists
                                        ? MeowTheme.ink3(scheme, style: themeStyle)
                                        : (isSelected ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink1(scheme, style: themeStyle))
                                )
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 10)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(
                                            alreadyExists
                                                ? MeowTheme.bgSurfaceSoft(scheme, style: themeStyle)
                                                : (isSelected ? MeowTheme.accentBg(scheme, style: themeStyle) : MeowTheme.bgSurface(scheme, style: themeStyle))
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(
                                                    isSelected ? MeowTheme.accent(scheme, style: themeStyle).opacity(0.45) : MeowTheme.hairline(scheme, style: themeStyle),
                                                    lineWidth: 0.9
                                                )
                                        )
                                )
                            }
                            .buttonStyle(AiryPressButtonStyle())
                            .disabled(alreadyExists)
                        }
                    }
                    .padding(.vertical, 2)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Toggle(isOn: $includeEtfs) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("同时导入所选行业的国家队 ETF")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                            Text("自动写入并秒级同步历史日线数据")
                                .font(.system(size: 11.5))
                                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        }
                    }
                    .tint(MeowTheme.accent(scheme, style: themeStyle))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .airyCard(cornerRadius: 16)

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(MeowTheme.coral(scheme))
                }

                Button {
                    Task { await performImport() }
                } label: {
                    HStack {
                        Spacer()
                        if isImporting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text("导入所选 \(selectedIndustries.count) 个行业")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(selectedIndustries.isEmpty ? MeowTheme.ink3(scheme, style: themeStyle) : MeowTheme.accent(scheme, style: themeStyle))
                    )
                }
                .buttonStyle(AiryPressButtonStyle())
                .disabled(selectedIndustries.isEmpty || isImporting)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
            .navigationTitle("从国家队行业批量导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func performImport() async {
        isImporting = true
        errorText = nil
        defer { isImporting = false }
        do {
            _ = try await watchStore.importNTIndustries(Array(selectedIndustries), includeEtfs: includeEtfs)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - ETF 维护页（单笔录入代码 + 行业分组管理）

struct WatchETFManageView: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var searchText = ""
    @State private var showAddSheet = false
    @State private var showTokenSheet = false
    @State private var reassignTarget: WatchETFItem?
    @State private var errorMessage: String?

    private var filteredETFs: [WatchETFItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return watchStore.snapshot.etfs }
        return watchStore.snapshot.etfs.filter {
            $0.code.localizedCaseInsensitiveContains(q)
                || $0.name.localizedCaseInsensitiveContains(q)
                || $0.industry.localizedCaseInsensitiveContains(q)
        }
    }

    private var groupedIndustries: [(industry: String, etfs: [WatchETFItem])] {
        let byInd = Dictionary(grouping: filteredETFs, by: \.industry)
        var out: [(String, [WatchETFItem])] = []
        for ind in watchStore.snapshot.industries {
            if let list = byInd[ind.industry], !list.isEmpty {
                out.append((ind.industry, list.sorted { $0.marketValue > $1.marketValue }))
            }
        }
        return out
    }

    var body: some View {
        List {
            if !watchStore.hasAdminToken {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(MeowTheme.malt(scheme))
                        Text("需先解锁维护口令才能录入或删除 ETF")
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Button("解锁") {
                            showTokenSheet = true
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                    }
                }
                .listRowBackground(MeowTheme.maltBg(scheme))
            }

            if groupedIndustries.isEmpty {
                Section {
                    Text(watchStore.snapshot.etfs.isEmpty ? "暂无关注 ETF，点击右上角「+ 添加」录入 6 位代码。" : "没有匹配的 ETF")
                        .font(.system(size: 13))
                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                }
                .listRowBackground(MeowTheme.bgSurface(scheme, style: themeStyle))
            } else {
                ForEach(groupedIndustries, id: \.industry) { group in
                    Section("\(group.industry)（\(group.etfs.count) 只）") {
                        ForEach(group.etfs) { etf in
                            Button {
                                reassignTarget = etf
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(etf.name)
                                                .font(.system(size: 14.5, weight: .semibold))
                                                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                                .lineLimit(1)
                                            Text(etf.code)
                                                .meowNumeric(12, weight: .medium)
                                                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                                        }
                                        Text("最新价 \(CNFormatter.formatPrice(etf.close)) · 规模 \(CNFormatter.formatYuan(etf.marketValue))")
                                            .meowNumeric(11.5, weight: .medium)
                                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                                    }

                                    Spacer(minLength: 6)

                                    syncBadge(for: etf.syncStatus)
                                }
                            }
                            .listRowBackground(MeowTheme.bgSurface(scheme, style: themeStyle))
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Task {
                                        do {
                                            try await watchStore.deleteETF(code: etf.code)
                                        } catch {
                                            errorMessage = error.localizedDescription
                                        }
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
        .searchable(text: $searchText, prompt: "搜索代码、名称或行业")
        .navigationTitle("ETF 维护")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("添加")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                }
            }
        }
        .refreshable {
            await watchStore.refresh()
        }
        .sheet(isPresented: $showTokenSheet) {
            AdminTokenSheet()
        }
        .sheet(isPresented: $showAddSheet) {
            AddWatchETFSheet()
        }
        .sheet(item: $reassignTarget) { target in
            ReassignWatchETFSheet(etf: target)
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func syncBadge(for status: String) -> some View {
        switch status {
        case "pending_backfill":
            Text("待同步")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))
        case "error":
            Text("异常")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MeowTheme.coral(scheme))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(MeowTheme.coralBg(scheme)))
        default:
            Text("已同步")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MeowTheme.pine(scheme))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(MeowTheme.pineBg(scheme)))
        }
    }
}

private struct ReassignWatchETFSheet: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let etf: WatchETFItem
    @State private var selectedIndustry = ""
    @State private var isSaving = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("标的") {
                    HStack {
                        Text(etf.name)
                            .fontWeight(.semibold)
                        Spacer()
                        Text(etf.code)
                            .meowNumeric(13, weight: .medium)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    }
                }

                Section("归属关注行业") {
                    Picker("行业", selection: $selectedIndustry) {
                        ForEach(watchStore.snapshot.industries) { ind in
                            Text(ind.industry).tag(ind.industry)
                        }
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    }
                }
            }
            .navigationTitle("调整所属行业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task { await save() }
                    }
                    .disabled(selectedIndustry.isEmpty || isSaving)
                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                }
            }
            .onAppear {
                selectedIndustry = etf.industry
            }
        }
    }

    private func save() async {
        isSaving = true
        errorText = nil
        defer { isSaving = false }
        do {
            _ = try await watchStore.upsertETF(code: etf.code, industry: selectedIndustry, name: etf.name, close: etf.close)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct PendingETFBackfillPrompt: Equatable {
    let code: String
    let name: String
    let startDate: String
}

private struct AddWatchETFSheet: View {
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var codeInput = ""
    @State private var selectedIndustry = ""
    @State private var matchedIndustry: String?
    @State private var lookupResult: WatchETFLookupResult?
    @State private var isLookingUp = false
    @State private var isSubmitting = false
    @State private var isCreatingMatchedIndustry = false
    @State private var isTriggeringSync = false
    @State private var lookupError: String?
    @State private var historyRange: WatchHistoryRange = .oneYear
    @State private var customStartDate: Date = WatchHistoryRange.oneYear.defaultDate()
    @State private var pendingSyncPrompt: PendingETFBackfillPrompt?

    private var selectedStartDateString: String {
        historyRange.startDateString(customDate: customStartDate)
    }

    private var unconfiguredMatchedIndustry: String? {
        guard let matched = matchedIndustry?.trimmingCharacters(in: .whitespacesAndNewlines),
              !matched.isEmpty else { return nil }
        let exists = watchStore.snapshot.industries.contains { $0.industry == matched }
        return exists ? nil : matched
    }

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: 94), spacing: 8)]
        let rangeColumns = [GridItem(.adaptive(minimum: 82), spacing: 8)]

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("输入 6 位沪/深 ETF 代码自动识别标的")
                        .font(.system(size: 12.5))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

                    HStack(spacing: 10) {
                        TextField("如 588000", text: $codeInput)
                            .keyboardType(.numberPad)
                            .meowNumeric(18, weight: .bold)
                            .onChange(of: codeInput) { _, newValue in
                                let digits = String(newValue.filter(\.isNumber).prefix(6))
                                if digits != newValue {
                                    codeInput = digits
                                    return
                                }
                                if digits.count == 6 {
                                    Task { await performLookup(code: digits) }
                                } else {
                                    lookupResult = nil
                                    matchedIndustry = nil
                                    lookupError = nil
                                }
                            }

                        Button {
                            Task { await performLookup(code: codeInput) }
                        } label: {
                            if isLookingUp {
                                ProgressView()
                            } else {
                                Text("查询")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))
                            }
                        }
                        .disabled(codeInput.count != 6 || isLookingUp)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(MeowTheme.bgSurface(scheme, style: themeStyle))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(MeowTheme.accent(scheme, style: themeStyle).opacity(0.65), lineWidth: 1.2)
                            )
                    )

                    if let lookupError {
                        Text(lookupError)
                            .font(.system(size: 12.5))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    }

                    if let result = lookupResult {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(result.name)
                                    .font(.system(size: 15.5, weight: .bold))
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Spacer()
                                Text(CNFormatter.formatPrice(result.close))
                                    .meowNumeric(14.5, weight: .bold)
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                            }
                            HStack(spacing: 6) {
                                Text(result.exchange == "sz" ? "SZ 深交所" : "SH 上交所")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(MeowTheme.accentBg(scheme, style: themeStyle)))

                                if let matched = matchedIndustry {
                                    Text("匹配：\(matched)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(MeowTheme.bgSurfaceSoft(scheme, style: themeStyle)))
                                }

                                Text(result.historyReady ? "库内已有历史" : "库外新标的")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(result.historyReady ? MeowTheme.pine(scheme) : MeowTheme.accent(scheme, style: themeStyle))
                            }
                        }
                        .padding(14)
                        .airyCard(cornerRadius: 16)
                    }

                    Text("归属关注行业")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))

                    if watchStore.snapshot.industries.isEmpty {
                        Text("暂无关注行业，请先在「行业维护」新建或导入行业。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    } else {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                            ForEach(watchStore.snapshot.industries) { ind in
                                let isSelected = selectedIndustry == ind.industry
                                Button {
                                    selectedIndustry = ind.industry
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSelected {
                                            Circle()
                                                .fill(MeowTheme.accent(scheme, style: themeStyle))
                                                .frame(width: 6, height: 6)
                                        }
                                        Text(ind.industry)
                                            .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                    }
                                    .foregroundStyle(isSelected ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink1(scheme, style: themeStyle))
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 9)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? MeowTheme.accentBg(scheme, style: themeStyle) : MeowTheme.bgSurface(scheme, style: themeStyle))
                                            .overlay(
                                                Capsule(style: .continuous)
                                                    .stroke(isSelected ? MeowTheme.accent(scheme, style: themeStyle).opacity(0.45) : MeowTheme.hairline(scheme, style: themeStyle), lineWidth: 0.9)
                                            )
                                    )
                                }
                                .buttonStyle(AiryPressButtonStyle())
                            }
                        }
                    }

                    HStack {
                        Text("历史数据范围")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Text("\(selectedStartDateString) 起")
                            .meowNumeric(12, weight: .semibold)
                            .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                    }
                    .padding(.top, 2)

                    LazyVGrid(columns: rangeColumns, alignment: .leading, spacing: 8) {
                        ForEach(WatchHistoryRange.allCases) { option in
                            let isSelected = historyRange == option
                            Button {
                                historyRange = option
                                if option != .custom {
                                    customStartDate = option.defaultDate()
                                }
                            } label: {
                                Text(option.title)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .foregroundStyle(isSelected ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink1(scheme, style: themeStyle))
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? MeowTheme.accentBg(scheme, style: themeStyle) : MeowTheme.bgSurface(scheme, style: themeStyle))
                                            .overlay(
                                                Capsule(style: .continuous)
                                                    .stroke(isSelected ? MeowTheme.accent(scheme, style: themeStyle).opacity(0.45) : MeowTheme.hairline(scheme, style: themeStyle), lineWidth: 0.9)
                                            )
                                    )
                            }
                            .buttonStyle(AiryPressButtonStyle())
                        }
                    }

                    if historyRange == .custom {
                        VStack(alignment: .leading, spacing: 6) {
                            DatePicker(
                                "起始日期",
                                selection: $customStartDate,
                                in: WatchHistoryRange.minDate2016...Date(),
                                displayedComponents: .date
                            )
                            .font(.system(size: 13.5, weight: .medium))
                            .tint(MeowTheme.accent(scheme, style: themeStyle))

                            Text("最早仅支持选择到 2016-01-01")
                                .font(.system(size: 11))
                                .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .airyCard(cornerRadius: 14)
                    }

                    Button {
                        Task { await submitAdd() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting || isTriggeringSync {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Text(selectedIndustry.isEmpty ? "请选择归属行业" : "确认添加到「\(selectedIndustry)」")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .frame(height: 46)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill((lookupResult == nil || selectedIndustry.isEmpty) ? MeowTheme.ink3(scheme, style: themeStyle) : MeowTheme.accent(scheme, style: themeStyle))
                        )
                    }
                    .buttonStyle(AiryPressButtonStyle())
                    .disabled(lookupResult == nil || selectedIndustry.isEmpty || isSubmitting || isTriggeringSync)
                    .padding(.top, 6)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(MeowTheme.bgCanvas(scheme, style: themeStyle).ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if unconfiguredMatchedIndustry != nil {
                    Button {
                        if let missing = unconfiguredMatchedIndustry {
                            Task { await quickCreateMatchedIndustry(missing) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isCreatingMatchedIndustry {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                            Text("还没有配置该行业？")
                                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            Text("点击立刻新建")
                                .fontWeight(.semibold)
                                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                        }
                        .font(.system(size: 12.5))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(.ultraThinMaterial)
                    }
                    .buttonStyle(AiryPressButtonStyle())
                    .disabled(isCreatingMatchedIndustry)
                }
            }
            .navigationTitle("单笔添加关注 ETF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if selectedIndustry.isEmpty {
                    selectedIndustry = watchStore.snapshot.industries.first?.industry ?? ""
                }
            }
            .alert(
                "已添加到关注池",
                isPresented: Binding(
                    get: { pendingSyncPrompt != nil },
                    set: { if !$0 { pendingSyncPrompt = nil } }
                ),
                presenting: pendingSyncPrompt
            ) { prompt in
                Button("等下一轮自动同步", role: .cancel) {
                    pendingSyncPrompt = nil
                    dismiss()
                }
                Button("立即同步") {
                    Task { await triggerSyncNow(prompt) }
                }
            } message: { prompt in
                Text("「\(prompt.name)」已加入「\(selectedIndustry)」（历史范围 \(prompt.startDate) 起）。GitHub Actions 每月有调用次数限制，是否立即同步数据？")
            }
        }
    }

    private func performLookup(code: String) async {
        guard code.count == 6 else { return }
        isLookingUp = true
        lookupError = nil
        defer { isLookingUp = false }
        do {
            let res = try await watchStore.lookupETF(code: code)
            lookupResult = res
            let suggested = res.existingIndustry
                ?? res.suggestedIndustry
                ?? ETFIndustryCatalog.classify(name: res.name)
            matchedIndustry = suggested
            if watchStore.snapshot.industries.contains(where: { $0.industry == suggested }) {
                selectedIndustry = suggested
            }
        } catch {
            lookupResult = nil
            matchedIndustry = nil
            lookupError = error.localizedDescription
        }
    }

    private func quickCreateMatchedIndustry(_ industry: String) async {
        isCreatingMatchedIndustry = true
        lookupError = nil
        defer { isCreatingMatchedIndustry = false }
        do {
            try await watchStore.upsertIndustry(industry: industry)
            selectedIndustry = industry
        } catch {
            lookupError = error.localizedDescription
        }
    }

    private func submitAdd() async {
        guard let result = lookupResult, !selectedIndustry.isEmpty else { return }
        isSubmitting = true
        lookupError = nil
        defer { isSubmitting = false }
        let startDate = selectedStartDateString
        do {
            let res = try await watchStore.upsertETF(
                code: result.code,
                industry: selectedIndustry,
                name: result.name,
                close: result.close,
                historyStartDate: startDate,
                autoBackfill: false
            )
            if res.syncStatus == "pending_backfill" || !result.historyReady {
                pendingSyncPrompt = PendingETFBackfillPrompt(
                    code: result.code,
                    name: result.name,
                    startDate: startDate
                )
            } else {
                dismiss()
            }
        } catch {
            lookupError = error.localizedDescription
        }
    }

    private func triggerSyncNow(_ prompt: PendingETFBackfillPrompt) async {
        isTriggeringSync = true
        lookupError = nil
        defer { isTriggeringSync = false }
        do {
            _ = try await watchStore.triggerSync(
                mode: "etf_sync",
                codes: [prompt.code],
                startDate: prompt.startDate
            )
            pendingSyncPrompt = nil
            dismiss()
        } catch {
            pendingSyncPrompt = nil
            lookupError = "已保存关注 ETF，但触发同步失败：\(error.localizedDescription)"
        }
    }
}
