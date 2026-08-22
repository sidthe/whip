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
                              codexSnapshot: usageStore.codexSnapshot,
                              claudeEnabled: usageStore.settings.claudeEnabled,
                              codexEnabled: usageStore.settings.codexEnabled)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(usageStore)
        }
    }
}
