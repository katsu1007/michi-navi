import SwiftUI

@main
struct MichiNaviApp: App {
    @StateObject private var nav = NavModel()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(nav)
                .environmentObject(nav.search)
                .environment(\.locale, Locale(identifier: "ja_JP"))
        }
    }
}
