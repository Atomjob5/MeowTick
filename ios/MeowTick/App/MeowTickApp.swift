import SwiftUI
import SwiftData

@main
struct MeowTickApp: App {
    @State private var radarStore = RadarStore()
    @State private var watchStore = WatchPoolStore()
    @State private var preferences = AppPreferences()
    @State private var router = DeepLinkRouter()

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
                .onOpenURL { url in
                    router.handle(url)
                }
        }
        .modelContainer(for: WatchlistItem.self)
    }
}
