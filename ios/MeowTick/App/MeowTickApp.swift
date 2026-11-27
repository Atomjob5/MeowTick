import SwiftUI
import SwiftData

@main
struct MeowTickApp: App {
    @State private var radarStore = RadarStore()
    @State private var preferences = AppPreferences()
    @State private var router = DeepLinkRouter()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(radarStore)
                .environment(preferences)
                .environment(router)
                .preferredColorScheme(preferences.appearanceMode.preferredColorScheme)
                .task {
                    await radarStore.bootstrap()
                }
                .onOpenURL { url in
                    router.handle(url)
                }
        }
        .modelContainer(for: WatchlistItem.self)
    }
}
