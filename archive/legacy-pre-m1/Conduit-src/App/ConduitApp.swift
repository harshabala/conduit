import SwiftUI

@MainActor
struct ConduitApp: App {
    @StateObject private var appState = AppStateObserver()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
        }
    }
}
