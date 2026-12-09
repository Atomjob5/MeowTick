import SwiftUI

struct SupabaseConfigSheet: View {
    @Environment(RadarStore.self) private var store
    @Environment(WatchPoolStore.self) private var watchStore
    @Environment(AppPreferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var urlInput = ""
    @State private var keyInput = ""
    @State private var testing = false
    @State private var testFeedback: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://xxxx.supabase.co", text: $urlInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("anon / publishable key（仅只读权限）", text: $keyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Supabase 连接参数")
                } footer: {
                    Text("客户端仅使用公开只读 Anon Key，受 RLS 行级只读策略保护；网络请求自动遵循 iOS 系统代理设置。")
                }

                if let testFeedback {
                    Section {
                        Text(testFeedback)
                            .font(.system(size: 13))
                            .foregroundStyle(
                                testFeedback.contains("成功") ? MeowTheme.pine(scheme) : MeowTheme.coral(scheme)
                            )
                    }
                }

                Section {
                    Button {
                        Task { await saveAndTest() }
                    } label: {
                        HStack {
                            Spacer()
                            if testing {
                                ProgressView()
                            } else {
                                Text("保存并测试同步")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(testing)
                }
            }
            .scrollContentBackground(.hidden)
            .background(MeowTheme.bgCanvas(scheme).ignoresSafeArea())
            .navigationTitle("Supabase 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                urlInput = prefs.supabaseURL
                keyInput = prefs.supabaseAnonKey
            }
        }
    }

    private func saveAndTest() async {
        testing = true
        defer { testing = false }

        prefs.supabaseURL = urlInput
        prefs.supabaseAnonKey = keyInput
        await store.resetConnection()
        await watchStore.resetConnection()
        async let r: Void = store.refresh(forceFull: true)
        async let w: Void = watchStore.refresh()
        _ = await (r, w)

        switch store.syncState {
        case let .live(ms):
            testFeedback = "连接成功（延迟 \(ms)ms，行情日 \(store.snapshot.meta?.tradeDate ?? "--")）"
        case let .offlineCached(reason):
            testFeedback = "连接失败：\(reason)"
        case .seedOnly:
            testFeedback = "请输入有效的 Supabase URL 与 Anon Key"
        case .syncing:
            break
        }
    }
}
