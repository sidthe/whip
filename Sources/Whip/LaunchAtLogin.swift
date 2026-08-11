import ServiceManagement
import SwiftUI

/// Registers Whip as a login item.
///
/// A quota watchdog that does not start with the machine is half a product:
/// if Whip is not running, nothing maintains the loop file, and a loop left in
/// the resting state has nothing to switch it back. (The resting template
/// self-heals for exactly that case, but the file only tells the truth while
/// something is keeping it current.)
///
/// `SMAppService` is macOS 13+, which is the deployment target, so there is no
/// fallback path to maintain.
@MainActor
final class LaunchAtLogin: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var failure: String?

    init() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func set(_ enabled: Bool) {
        // A login item is a path, and a build directory is not a durable one:
        // `make` deletes it. Registering from there leaves an entry pointing at
        // an app that no longer exists — no icon, no developer name, and
        // unremovable from inside Whip, because SMAppService can only
        // unregister the bundle that is running.
        //
        // The view disables the control too. This guard is here as well because
        // a disabled control is a UI state, not an invariant.
        guard BuildInfo.isInstalled || !enabled else {
            failure = "Whip is running from \(BuildInfo.locationNote ?? "a build directory"), "
                + "not from Applications. Starting that copy at login would point the login item "
                + "at a directory the next build deletes. Install it first."
            return
        }

        do {
            if enabled {
                // Re-registering an already-registered service throws, so the
                // status check is not merely an optimisation.
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
            failure = nil
        } catch {
            // Most often "Operation not permitted" for an unsigned build, or
            // the user having denied it in System Settings → Login Items.
            failure = "Couldn't change the login item: \(error.localizedDescription). "
                + "Check System Settings → General → Login Items."
            Log.loop.error("launch at login failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }
}
