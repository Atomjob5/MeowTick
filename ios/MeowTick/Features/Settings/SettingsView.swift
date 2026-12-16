import SwiftUI

struct SettingsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(MarketStore.self) private var marketStore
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
                marketMaintenanceSection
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
            await marketStore.resetConnection()
            async let r: Void = store.refresh(forceFull: true)
            async let m: Void = marketStore.refresh()
            _ = await (r, m)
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

    private var marketMaintenanceSection: some View {
        let unlocked = marketStore.hasAdminToken
        let tokenDot = unlocked ? MeowTheme.pine(scheme) : MeowTheme.malt(scheme)
        let tokenText = unlocked ? "已解锁 · Keychain" : "未解锁 · 点击验证"
        let excludedCount = marketStore.snapshot.meta?.excludedCount ?? marketStore.excludedETFs.count

        return VStack(alignment: .leading, spacing: 9) {
            Text("ETF 市场维护")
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
                    router.settingsPath.append(RadarRoute.marketIndustriesManage)
                } label: {
                    HStack {
                        Text("行业分类管理")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        Spacer()
                        Text("\(marketStore.snapshot.industries.count) 个行业")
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
                    router.settingsPath.append(RadarRoute.marketExcludedETFs)
                } label: {
                    HStack {
                        Text("已排除 ETF")
                            .font(.system(size: 14.5))
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        Spacer()
                        Text("\(excludedCount) 只")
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

            Text("全市场 ETF 每日盘后自动同步（已剔除货币与债券 ETF）。解锁维护口令后，可在行业/ETF 详情页右上角「...」菜单中回补更多历史数据、纠偏行业分类或排除标的。")
                .font(.system(size: 11))
                .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                .padding(.horizontal, 4)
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
    @Environment(MarketStore.self) private var marketStore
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
                    Text("口令仅保存于本机 iOS Keychain，用于鉴权调用 Supabase `market-admin` Edge Function。")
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

                if marketStore.hasAdminToken {
                    Section {
                        Button(role: .destructive) {
                            marketStore.clearAdminToken()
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
            try await marketStore.verifyAndSaveToken(tokenInput)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 行业分类管理页（新增 / 重命名 / 排序 / 迁移删除）

struct MarketIndustryManageView: View {
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var showCreateSheet = false
    @State private var showTokenSheet = false
    @State private var renameTarget: MarketIndustryItem?
    @State private var migrateTarget: MarketIndustryItem?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if !marketStore.hasAdminToken {
                Section {
                    Button {
                        showTokenSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(MeowTheme.malt(scheme))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("维护口令未解锁")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text("点击验证口令后即可新增、重命名或调整行业分类")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            }
                        }
                    }
                }
            }

            Section {
                if marketStore.snapshot.industries.isEmpty {
                    Text("暂无市场行业，待首次全市场同步完成后自动生成")
                        .font(.system(size: 13))
                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                        .padding(.vertical, 8)
                } else {
                    ForEach(marketStore.snapshot.industries) { ind in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(ind.industry)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Text("\(ind.numEtfs) 只 ETF · 规模 \(CNFormatter.formatYuan(ind.marketValue))")
                                    .meowNumeric(12, weight: .medium)
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            }
                            Spacer()
                            Button {
                                renameTarget = ind
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                            .disabled(!marketStore.hasAdminToken)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if marketStore.hasAdminToken {
                                Button(role: .destructive) {
                                    handleDeleteTap(ind)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .onMove(perform: handleMove)
                }
            } header: {
                Text("全部市场行业（长按可拖拽排序）")
            }
        }
        .navigationTitle("行业分类管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!marketStore.hasAdminToken)
            }
        }
        .refreshable {
            await marketStore.refresh()
        }
        .sheet(isPresented: $showTokenSheet) {
            AdminTokenSheet()
        }
        .sheet(isPresented: $showCreateSheet) {
            EditMarketIndustrySheet(existing: nil)
        }
        .sheet(item: $renameTarget) { target in
            EditMarketIndustrySheet(existing: target)
        }
        .sheet(item: $migrateTarget) { target in
            MigrateMarketIndustrySheet(sourceIndustry: target)
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func handleDeleteTap(_ ind: MarketIndustryItem) {
        if ind.numEtfs > 0 {
            migrateTarget = ind
        } else {
            Task {
                do {
                    try await marketStore.deleteIndustry(ind.industry)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func handleMove(from source: IndexSet, to destination: Int) {
        guard marketStore.hasAdminToken else { return }
        var names = marketStore.snapshot.industries.map(\.industry)
        names.move(fromOffsets: source, toOffset: destination)
        Task {
            do {
                try await marketStore.reorderIndustries(names)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct EditMarketIndustrySheet: View {
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let existing: MarketIndustryItem?
    @State private var nameInput = ""
    @State private var isSaving = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("行业名称") {
                    TextField("例如：算力基建 / 核心宽基", text: $nameInput)
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    }
                }
            }
            .navigationTitle(existing == nil ? "新增行业" : "重命名行业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task { await save() }
                    }
                    .disabled(nameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .onAppear {
                nameInput = existing?.industry ?? ""
            }
        }
    }

    private func save() async {
        let trimmed = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSaving = true
        errorText = nil
        defer { isSaving = false }
        do {
            try await marketStore.upsertIndustry(oldIndustry: existing?.industry, industry: trimmed)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct MigrateMarketIndustrySheet: View {
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    let sourceIndustry: MarketIndustryItem
    @State private var targetIndustry = ""
    @State private var isMigrating = false
    @State private var errorText: String?

    private var candidateTargets: [MarketIndustryItem] {
        marketStore.snapshot.industries.filter { $0.industry != sourceIndustry.industry }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("「\(sourceIndustry.industry)」下仍有 \(sourceIndustry.numEtfs) 只 ETF，删除前需先将它们迁移至其他行业（同时写入人工归类覆写）。")
                        .font(.system(size: 13))
                        .foregroundStyle(MeowTheme.ink2(scheme))
                }

                Section("迁移目标行业") {
                    if candidateTargets.isEmpty {
                        Text("暂无其他行业，请先新建目标行业")
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.ink3(scheme))
                    } else {
                        Picker("迁移至", selection: $targetIndustry) {
                            ForEach(candidateTargets) { ind in
                                Text(ind.industry).tag(ind.industry)
                            }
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
            .navigationTitle("迁移并删除行业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isMigrating ? "处理中..." : "迁移并删除") {
                        Task { await confirmDelete() }
                    }
                    .foregroundStyle(MeowTheme.coral(scheme))
                    .disabled(targetIndustry.isEmpty || isMigrating)
                }
            }
            .onAppear {
                targetIndustry = candidateTargets.first?.industry ?? ""
            }
        }
    }

    private func confirmDelete() async {
        isMigrating = true
        errorText = nil
        defer { isMigrating = false }
        do {
            try await marketStore.deleteIndustry(sourceIndustry.industry, migrateTo: targetIndustry)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 已排除 ETF 管理页（支持恢复）

struct MarketExcludedETFsView: View {
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    @State private var showTokenSheet = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if marketStore.excludedETFs.isEmpty {
                Section {
                    Text("当前没有手工排除的 ETF。若在 ETF 市场中发现漏网的债基/货基或其他异常标的，可在该 ETF 详情页右上角「...」菜单中选择排除。")
                        .font(.system(size: 13))
                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                        .padding(.vertical, 8)
                }
            } else {
                Section("已从市场列表排除的标的") {
                    ForEach(marketStore.excludedETFs) { etf in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(etf.name)
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                    Text(etf.code)
                                        .meowNumeric(12, weight: .medium)
                                        .foregroundStyle(MeowTheme.ink3(scheme, style: themeStyle))
                                }
                                Text("归属行业：\(etf.industry)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            }
                            Spacer()
                            Button("恢复") {
                                restore(etf.code)
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                            .disabled(marketStore.isMutating)
                        }
                    }
                }
            }
        }
        .navigationTitle("已排除 ETF")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task {
            await marketStore.loadExcludedETFs()
        }
        .refreshable {
            await marketStore.loadExcludedETFs()
        }
        .sheet(isPresented: $showTokenSheet) {
            AdminTokenSheet()
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func restore(_ code: String) {
        guard marketStore.hasAdminToken else {
            showTokenSheet = true
            return
        }
        Task {
            do {
                try await marketStore.setETFExcluded(code: code, excluded: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 按需获取更多历史数据弹层（行业 / ETF 详情页右上角 ... 触发）

struct MarketHistoryBackfillSheet: View {
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let scope: String // "etf" | "industry" | "all"
    let code: String?
    let industry: String?
    let displayTitle: String
    let earliestDate: String?
    var onSubmitted: ((MarketMutationResponse) -> Void)? = nil

    @State private var selectedRange: MarketBackfillRange = .threeYears
    @State private var customDate: Date = MarketBackfillRange.threeYears.defaultDate()
    @State private var isSubmitting = false
    @State private var showTokenSheet = false
    @State private var resultBanner: String?
    @State private var errorText: String?

    private var computedStartDate: String {
        selectedRange.startDateString(customDate: customDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("目标")
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Text(displayTitle)
                            .fontWeight(.semibold)
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                    }
                    HStack {
                        Text(scope == "all" ? "回补策略" : "当前最早数据")
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Text(
                            scope == "all"
                                ? (earliestDate ?? "自动跳过已覆盖标的")
                                : (earliestDate.map { String($0.prefix(10)) } ?? "待回补")
                        )
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                    }
                } header: {
                    Text("回补对象")
                }

                Section {
                    let columns = [GridItem(.adaptive(minimum: 86), spacing: 8)]
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(MarketBackfillRange.allCases) { r in
                            let active = selectedRange == r
                            Button {
                                selectedRange = r
                                if r != .custom {
                                    customDate = r.defaultDate()
                                }
                            } label: {
                                Text(r.title)
                                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? .white : MeowTheme.ink1(scheme, style: themeStyle))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(active ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.bgSurfaceSoft(scheme, style: themeStyle))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)

                    if selectedRange == .custom {
                        DatePicker(
                            "自定义起始日",
                            selection: $customDate,
                            in: MarketBackfillRange.minDate...Date(),
                            displayedComponents: .date
                        )
                    }

                    HStack {
                        Text("回补起始日期")
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Text(computedStartDate)
                            .meowNumeric(13.5, weight: .semibold)
                            .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                    }
                } header: {
                    Text("选择历史区间")
                } footer: {
                    Text(
                        scope == "all"
                            ? "系统将自动跳过历史已覆盖该起始日的 ETF，写入单条后台任务按市值优先分批执行，可在采集日志步骤条查看各批次进度。"
                            : "提交后将写入后台采集队列并自动触发 GitHub Actions 拉取历史份额与收盘价，完成后下拉刷新即可查看。"
                    )
                }

                if !marketStore.hasAdminToken {
                    Section {
                        Button {
                            showTokenSheet = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(MeowTheme.malt(scheme))
                                Text("需先解锁维护口令，点击验证")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                            }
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

                if let resultBanner {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(MeowTheme.pine(scheme))
                            Text(resultBanner)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                        }
                    }
                }

                Section {
                    Button {
                        Task { await submitBackfill() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSubmitting {
                                ProgressView()
                            } else {
                                Text("提交历史回补任务")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSubmitting || !marketStore.hasAdminToken)
                    .foregroundStyle(marketStore.hasAdminToken ? MeowTheme.accent(scheme, style: themeStyle) : MeowTheme.ink3(scheme))
                }
            }
            .navigationTitle(scope == "all" ? "历史数据回补" : "获取更多历史数据")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showTokenSheet) {
                AdminTokenSheet()
            }
        }
    }

    private func submitBackfill() async {
        isSubmitting = true
        errorText = nil
        resultBanner = nil
        defer { isSubmitting = false }
        do {
            let res = try await marketStore.enqueueBackfill(
                scope: scope,
                code: code,
                industry: industry,
                startDate: computedStartDate
            )
            let startLabel = res.startDate ?? computedStartDate
            if scope == "all", (res.targetCount ?? 0) == 0 {
                let skippedPart = (res.skippedCount ?? 0) > 0 ? "（已跳过 \(res.skippedCount ?? 0) 只）" : ""
                resultBanner = "所有活跃 ETF 的历史数据均已覆盖 \(startLabel)\(skippedPart)"
            } else if let batches = res.batchCount, batches > 1 {
                let taskPart = res.taskId.map { "任务 #\($0)" } ?? "回补任务"
                let cntPart = res.targetCount.map { "共 \($0) 只 · 分 \(batches) 批" } ?? "分 \(batches) 批"
                let skippedPart = (res.skippedCount ?? 0) > 0 ? "，跳过 \(res.skippedCount ?? 0) 只已覆盖" : ""
                resultBanner = "\(taskPart)已入队（\(cntPart)\(skippedPart)），起始日 \(startLabel)"
            } else {
                let taskPart = res.taskId.map { "任务 #\($0)" } ?? "回补任务"
                let cntPart = res.targetCount.map { "（共 \($0) 只标的）" } ?? ""
                resultBanner = "\(taskPart)已入队\(cntPart)，起始日 \(startLabel)"
            }
            onSubmitted?(res)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 手工纠偏 ETF 所属行业弹层

struct MarketOverrideIndustrySheet: View {
    @Environment(MarketStore.self) private var marketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.radarThemeStyle) private var themeStyle

    let etf: MarketETFItem
    @State private var searchText = ""
    @State private var selectedIndustry = ""
    @State private var isSaving = false
    @State private var errorText: String?

    private var allIndustryNames: [String] {
        var names = marketStore.snapshot.industries.map(\.industry)
        for entry in ETFIndustryCatalog.allEntries where !names.contains(entry.name) && entry.name != "债券货币" {
            names.append(entry.name)
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return names }
        return names.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("标的")
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Text("\(etf.name) (\(etf.code))")
                            .fontWeight(.semibold)
                    }
                    HStack {
                        Text("自动分类")
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                        Spacer()
                        Text(etf.autoIndustry ?? etf.industry)
                            .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                    }
                    if let ov = etf.industryOverride {
                        HStack {
                            Text("当前人工纠偏")
                                .foregroundStyle(MeowTheme.ink2(scheme, style: themeStyle))
                            Spacer()
                            Text(ov)
                                .fontWeight(.semibold)
                                .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                        }
                    }
                }

                if etf.industryOverride != nil {
                    Section {
                        Button {
                            Task { await save(resetToAuto: true) }
                        } label: {
                            HStack {
                                Image(systemName: "arrow.uturn.backward")
                                Text("恢复自动分类（\(etf.autoIndustry ?? "其他主题")）")
                            }
                            .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                        }
                        .disabled(isSaving)
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(MeowTheme.coral(scheme))
                    }
                }

                Section("选择目标行业") {
                    ForEach(allIndustryNames, id: \.self) { name in
                        Button {
                            selectedIndustry = name
                        } label: {
                            HStack {
                                Text(name)
                                    .foregroundStyle(MeowTheme.ink1(scheme, style: themeStyle))
                                Spacer()
                                if selectedIndustry == name {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(MeowTheme.accent(scheme, style: themeStyle))
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索行业名称")
            .navigationTitle("修改所属行业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中..." : "保存") {
                        Task { await save(resetToAuto: false) }
                    }
                    .disabled(selectedIndustry.isEmpty || isSaving)
                }
            }
            .onAppear {
                selectedIndustry = etf.industry
            }
        }
    }

    private func save(resetToAuto: Bool) async {
        isSaving = true
        errorText = nil
        defer { isSaving = false }
        do {
            _ = try await marketStore.overrideETFIndustry(
                code: etf.code,
                industry: resetToAuto ? nil : selectedIndustry,
                resetToAuto: resetToAuto
            )
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
