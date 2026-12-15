import SwiftUI

@main
struct PocketBinderApp: App {
    @StateObject private var store = BinderStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .tint(Color.binderAccent)
                .task { await store.start() }
        }
    }
}

extension Color {
    static let binderAccent = Color(red: 0x51 / 255, green: 0x45 / 255, blue: 0xDC / 255)
}
