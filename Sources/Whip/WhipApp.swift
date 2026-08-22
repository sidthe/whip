import SwiftUI

@main
struct WhipApp: App {
    @StateObject private var usageStore = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePopoverView()
                .environmentObject(usageStore)
        } label: {
            UsageMenuBarLabel(snapshot: usageStore.snapshot,
                              codexSnapshot: usageStore.codexSnapshot)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(usageStore)
        }
    }
}
