import SwiftUI
import SwiftData

@main
struct MeowTickApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @State private var radarStore = RadarStore()
    @State private var watchStore = WatchPoolStore()
    @State private var preferences = AppPreferences()
    @State private var router = DeepLinkRouter()
    @State private var lastBackgroundAt: Date?

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(radarStore)
                .environment(watchStore)
                .environment(preferences)
                .environment(router)
                .preferredColorScheme(preferences.appearanceMode.preferredColorScheme)
                .task {
                    async let r: Void = radarStore.bootstrap()
                    async let w: Void = watchStore.bootstrap()
                    _ = await (r, w)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .background:
                        lastBackgroundAt = Date()
                    case .active:
                        guard let bgAt = lastBackgroundAt else { return }
                        lastBackgroundAt = nil
                        if Date().timeIntervalSince(bgAt) >= 20 || !radarStore.syncState.isHealthyLive {
                            Task {
                                await radarStore.resetConnection()
                                await watchStore.resetConnection()
                                async let r: Void = radarStore.refresh(forceFull: false)
                                async let w: Void = watchStore.refresh()
                                _ = await (r, w)
                            }
                        }
                    default:
                        break
                    }
                }
                .onOpenURL { url in
                    router.handle(url)
                }
        }
        .modelContainer(for: WatchlistItem.self)
    }
}
