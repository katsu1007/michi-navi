import SwiftUI

@main
struct MichiNaviApp: App {
    @StateObject private var nav = NavModel()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(nav)
                .environmentObject(nav.search)
                .environmentObject(nav.prefs)
                .environmentObject(nav.saved)
                .environmentObject(nav.regions)
                .environment(\.locale, Locale(identifier: "ja_JP"))
        }
    }
}
