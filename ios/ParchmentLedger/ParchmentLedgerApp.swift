// MARK: - App Entrypoint
//
// Owns the single root `LedgerStore` instance and locks the app to `.light` mode so the warm
// parchment paper palette and ink typography remain consistent regardless of system appearance.

import SwiftUI

@main
struct ParchmentLedgerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = LedgerStore()

    init() {
        NotificationService.shared.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootLedgerView()
                .environmentObject(store)
                .preferredColorScheme(.light)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .inactive || newPhase == .background {
                DatabaseManager.shared.checkpointWAL()
            }
        }
    }
}
