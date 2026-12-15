import SwiftUI

@main
struct PocketBinderApp: App {
    @StateObject private var store = MissionStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Color.pokeRed)
                .task { await store.start() }
        }
    }
}
