import SwiftUI

struct SettingsView: View {
    @Environment(RadarStore.self) private var store
    @Environment(AppPreferences.self) private var prefs
    @Environment(DeepLinkRouter.self) private var router
    @Environment(\.colorScheme) private var scheme

    @State private var showSupabaseSheet = false
    @State private var showClearAlert = false

    var body: some View {
        @Bindable var bindablePrefs = prefs

        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("设置")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(MeowTheme.ink1(scheme))

                syncHealthSection
                dataServiceSection
                appearanceSection(bindablePrefs)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
        .navigationBarHidden(true)
        .sheet(isPresented: $showSupabaseSheet) {
            SupabaseConfigSheet()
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
            default: return "就绪"
            }
        }()

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("采集与同步")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MeowTheme.ink1(scheme))
                Spacer()
                Text("Actions → Supabase")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(MeowTheme.ink2(scheme))
            }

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
                            .foregroundStyle(MeowTheme.ink2(scheme))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MeowTheme.ink3(scheme))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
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
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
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
                    .padding(.horizontal, 15)
                    .padding(.vertical, 13)
                }
                .buttonStyle(AiryPressButtonStyle())
            }
            .airyCard(cornerRadius: 22)
        }
    }

    private func appearanceSection(_ bindablePrefs: Bindable<AppPreferences>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("外观与偏好")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MeowTheme.ink1(scheme))

            VStack(spacing: 0) {
                HStack {
                    Text("外观主题")
                        .font(.system(size: 14.5))
                        .foregroundStyle(MeowTheme.ink1(scheme))
                    Spacer()
                    Picker("外观主题", selection: bindablePrefs.appearanceMode) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(MeowTheme.sage(scheme))
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 8)

                Divider().overlay(MeowTheme.hairline(scheme)).padding(.horizontal, 15)

                Toggle(isOn: bindablePrefs.redUpGreenDown) {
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
        default: return MeowTheme.ink3(scheme)
        }
    }
}
