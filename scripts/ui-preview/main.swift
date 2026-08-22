import AppKit
import SwiftUI

// Renders Whip's views offscreen to PNGs so layout can be reviewed without a
// running app or Screen Recording permission. Used for design review and for
// the README screenshot.
//
//   ./scripts/render-ui.sh <output-directory>

/// The two appearances every view is rendered in, and the filename suffix each
/// one gets. The dark variant exists because the README's screenshots used to
/// be transparent light-mode renders: on GitHub's dark theme they composited
/// near-black text onto a near-black page and vanished, leaving only the two
/// coloured rings visible.
let appearances: [(name: NSAppearance.Name, suffix: String)] = [
    (.aqua, ""),
    (.darkAqua, "-dark"),
]

extension URL {
    /// `popover-working.png` + `-dark` -> `popover-working-dark.png`.
    func suffixed(_ suffix: String) -> URL {
        guard !suffix.isEmpty else { return self }
        let base = deletingPathExtension().lastPathComponent
        return deletingLastPathComponent()
            .appendingPathComponent(base + suffix)
            .appendingPathExtension(pathExtension)
    }
}

/// Draws through a real NSHostingView in an offscreen window.
///
/// ImageRenderer cannot draw AppKit-backed controls — a grouped Form comes out
/// blank and Toggles come out as placeholder blocks — so the real view
/// hierarchy is laid out and asked to cache its display instead.
///
/// The background is painted here rather than at the call sites. It was a
/// per-call-site detail once, three widget renders remembered it and the six
/// README-bound ones did not, and the ones that forgot are the ones that
/// shipped broken.
@MainActor
func renderOnce(_ view: some View, size: CGSize, appearance: NSAppearance.Name, to url: URL) {
    let hosting = NSHostingView(rootView: AnyView(
        view.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
    ))
    hosting.frame = CGRect(origin: .zero, size: size)
    hosting.appearance = NSAppearance(named: appearance)

    let window = NSWindow(
        contentRect: hosting.frame,
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    window.appearance = NSAppearance(named: appearance)
    window.contentView = hosting
    window.orderFront(nil)

    // Give SwiftUI a run loop turn to lay out and resolve async content.
    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    hosting.layoutSubtreeIfNeeded()
    hosting.displayIfNeeded()

    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
        FileHandle.standardError.write(Data("no bitmap for \(url.lastPathComponent)\n".utf8))
        return
    }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("failed to encode \(url.lastPathComponent)\n".utf8))
        return
    }
    try? png.write(to: url)
    window.orderOut(nil)
    print("wrote \(url.lastPathComponent)")
}

/// Writes one PNG per appearance, so no screenshot can exist in only one theme.
@MainActor
func render(_ view: some View, size: CGSize, to url: URL) {
    for (name, suffix) in appearances {
        renderOnce(view, size: size, appearance: name, to: url.suffixed(suffix))
    }
}

/// Renders at the view's own height rather than a guessed one.
///
/// The fixed heights this started with left a band of empty space above and
/// below every popover — invisible in review, obvious once a render was pasted
/// into the README as a screenshot.
///
/// Measured per appearance: light and dark can resolve different text metrics,
/// and sharing one height would clip the taller of the two.
@MainActor
func renderFitting(_ view: some View, width: CGFloat, to url: URL) {
    for (name, suffix) in appearances {
        let probe = NSHostingView(rootView: AnyView(view.frame(width: width)))
        probe.appearance = NSAppearance(named: name)
        probe.layoutSubtreeIfNeeded()
        renderOnce(
            view,
            size: CGSize(width: width, height: max(probe.fittingSize.height, 80)),
            appearance: name,
            to: url.suffixed(suffix)
        )
    }
}

@MainActor
func store(_ configure: (inout UsageSnapshot) -> Void) -> UsageStore {
    let store = UsageStore(startPolling: false)
    var snapshot = UsageSnapshot(resetAt: Date().addingTimeInterval(3600))
    snapshot.tokens = 65_318_476
    snapshot.messages = 191
    snapshot.estimatedCostUSD = 129.63
    snapshot.burnRateTokensPerHour = 1_240_000
    configure(&snapshot)
    store.previewSnapshot = snapshot
    return store
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

// The renderer is a command-line tool, not a bundle, so BuildInfo would
// otherwise report "— (—)" and this process's temp directory — into the README.
BuildInfo.preview = BuildInfo.Preview(version: "0.7.0", build: "1", location: nil)

MainActor.assumeIsolated {
    UserDefaults.standard.set(AgentProvider.claude.rawValue, forKey: "selectedProvider")
    let working = store {
        $0.officialUsagePercentage = 62
        $0.officialWeeklyUsagePercentage = 36
        $0.officialWeeklyResetAt = Date().addingTimeInterval(180_000)
        $0.loopState = .active
        $0.loopStateReason = "5-hour quota at 62% — working"
        $0.quotaAge = .live
    }
    renderFitting(UsagePopoverView().environmentObject(working),
           width: 340,
           to: output.appendingPathComponent("popover-working.png"))
    renderFitting(SettingsView().environmentObject(working),
           width: 520,
           to: output.appendingPathComponent("settings.png"))

    let codexPreview = store {
        $0.officialUsagePercentage = 34
        $0.loopState = .active
        $0.loopStateReason = "5-hour quota at 34% — working"
        $0.quotaAge = .live
    }
    codexPreview.previewSettings.codexEnabled = true
    codexPreview.previewCodexSnapshot = CodexUsageSnapshot(
        enabled: true,
        loopEnabled: true,
        loopState: .resting,
        loopStateReason: "Codex weekly quota at 88% — resting",
        primaryUsagePercentage: 88,
        primaryDurationMinutes: 10080,
        primaryResetAt: Date().addingTimeInterval(180_000),
        resumeAt: Date().addingTimeInterval(180_000),
        secondaryUsagePercentage: nil,
        secondaryDurationMinutes: nil,
        secondaryResetAt: nil,
        updatedAt: .now)
    UserDefaults.standard.set(AgentProvider.codex.rawValue, forKey: "selectedProvider")
    renderFitting(UsagePopoverView().environmentObject(codexPreview),
           width: 340,
           to: output.appendingPathComponent("popover-codex.png"))
    renderFitting(SettingsView().environmentObject(codexPreview),
           width: 520,
           to: output.appendingPathComponent("settings-codex.png"))

    codexPreview.previewSettings.claudeEnabled = false
    renderFitting(UsagePopoverView().environmentObject(codexPreview),
           width: 340,
           to: output.appendingPathComponent("popover-codex-only.png"))
    codexPreview.previewSettings.claudeEnabled = true
    UserDefaults.standard.set(AgentProvider.claude.rawValue, forKey: "selectedProvider")

    let noProviders = store { snapshot in
        snapshot.loopState = .unmanaged
        snapshot.loopStateReason = "Claude support is off"
    }
    noProviders.previewSettings.claudeEnabled = false
    noProviders.previewSettings.codexEnabled = false
    renderFitting(UsagePopoverView().environmentObject(noProviders),
           width: 340,
           to: output.appendingPathComponent("popover-no-providers.png"))
    renderFitting(SettingsView().environmentObject(noProviders),
           width: 520,
           to: output.appendingPathComponent("settings-claude-disabled.png"))

    // The case the rows read past: plenty of the 5-hour window left, and the
    // week nearly gone. The ring has to be the thing that says so.
    let weeklyNearlyGone = store {
        $0.officialUsagePercentage = 21
        $0.officialWeeklyUsagePercentage = 96
        $0.officialWeeklyResetAt = Date().addingTimeInterval(180_000)
        $0.loopState = .active
        $0.loopStateReason = "5-hour quota at 21% — working"
        $0.quotaAge = .live
    }
    renderFitting(UsagePopoverView().environmentObject(weeklyNearlyGone),
           width: 340,
           to: output.appendingPathComponent("popover-weekly-nearly-gone.png"))

    let noWeekly = store {
        $0.officialUsagePercentage = 62
        $0.loopState = .active
        $0.loopStateReason = "5-hour quota at 62% — working"
        $0.quotaAge = .live
    }
    renderFitting(UsagePopoverView().environmentObject(noWeekly),
           width: 340,
           to: output.appendingPathComponent("popover-no-weekly.png"))

    let resting = store {
        $0.officialUsagePercentage = 100
        $0.officialWeeklyUsagePercentage = 39
        $0.officialWeeklyResetAt = Date().addingTimeInterval(180_000)
        $0.loopState = .resting
        $0.loopStateReason = "5-hour quota at 100%, resting until 14:10"
        $0.quotaAge = .live
    }
    renderFitting(UsagePopoverView().environmentObject(resting),
           width: 340,
           to: output.appendingPathComponent("popover-resting.png"))

    let stale = store {
        $0.loopState = .active
        $0.loopStateReason = "No quota data — assuming quota is available"
        $0.quotaAge = .stale(capturedAt: Date().addingTimeInterval(-7 * 3600))
    }
    renderFitting(UsagePopoverView().environmentObject(stale),
           width: 340,
           to: output.appendingPathComponent("popover-stale.png"))

    // Billed through the Anthropic API: no windows, and nothing wrong. This one
    // exists to be looked at — it is the state that used to render in red.
    let noQuota = store {
        $0.resetAt = nil
        $0.loopState = .active
        $0.loopStateReason = "No plan quota (API billing) — working"
        $0.quotaAge = .noQuota
        $0.provenance = .noQuota
    }
    renderFitting(UsagePopoverView().environmentObject(noQuota),
           width: 340,
           to: output.appendingPathComponent("popover-no-quota.png"))
    renderFitting(SettingsView().environmentObject(noQuota),
           width: 520,
           to: output.appendingPathComponent("settings-no-quota.png"))
    render(UsageMenuBarLabel(snapshot: noQuota.snapshot,
                             codexSnapshot: CodexUsageSnapshot(),
                             claudeEnabled: true,
                             codexEnabled: false).padding(6),
           size: CGSize(width: 90, height: 30),
           to: output.appendingPathComponent("menubar-no-quota.png"))

    // A current reading of a window that has already finished. Claude Code
    // keeps reporting one for up to an hour after the rollover.
    let rolledOver = store {
        $0.resetAt = nil
        $0.loopState = .active
        $0.loopStateReason = "The 5-hour window has rolled over — working"
        $0.quotaAge = .rolledOver
    }
    renderFitting(UsagePopoverView().environmentObject(rolledOver),
           width: 340,
           to: output.appendingPathComponent("popover-rolled-over.png"))
    renderFitting(SettingsView().environmentObject(rolledOver),
           width: 520,
           to: output.appendingPathComponent("settings-rolled-over.png"))

    // Resting on a reading that is old but still inside the window it named.
    let holding = store {
        $0.resetAt = Date().addingTimeInterval(40 * 60)
        $0.loopState = .resting
        $0.loopStateReason = "5-hour quota was at 100% 20m ago — resting until "
            + Date().addingTimeInterval(40 * 60).formatted(date: .omitted, time: .shortened)
        $0.quotaAge = .stale(capturedAt: Date().addingTimeInterval(-20 * 60))
    }
    renderFitting(UsagePopoverView().environmentObject(holding),
           width: 340,
           to: output.appendingPathComponent("popover-holding.png"))
    renderFitting(SettingsView().environmentObject(holding),
           width: 520,
           to: output.appendingPathComponent("settings-holding.png"))

    // Thresholds the user has moved off the defaults, and a loop file Whip has
    // been told not to manage — the state where the sliders are inert and have
    // to look it. Neither is reachable from the default fixtures, and an
    // unrendered disabled state is one nobody has ever actually looked at.
    let customised = store {
        $0.officialUsagePercentage = 62
        $0.officialWeeklyUsagePercentage = 36
        $0.officialWeeklyResetAt = Date().addingTimeInterval(180_000)
        $0.loopState = .active
        $0.loopStateReason = "5-hour quota at 62% — working"
        $0.quotaAge = .live
    }
    customised.previewSettings.pauseThresholds = PauseThresholds(fiveHour: 70, weekly: 40)
    renderFitting(SettingsView().environmentObject(customised),
           width: 520,
           to: output.appendingPathComponent("settings-custom-thresholds.png"))

    let unmanaged = store {
        $0.officialUsagePercentage = 62
        $0.loopState = .unmanaged
        $0.loopStateReason = "Whip is not managing the loop file"
        $0.quotaAge = .live
    }
    unmanaged.previewSettings.managesLoopFile = false
    renderFitting(SettingsView().environmentObject(unmanaged),
           width: 520,
           to: output.appendingPathComponent("settings-unmanaged.png"))

    // A build running from somewhere other than Applications. Its login item
    // would point at a directory the next `make` deletes, so the toggle is off
    // and the About section says where this copy actually is — the state that
    // sent someone hunting through Info.plist by hand.
    BuildInfo.preview = BuildInfo.Preview(
        version: "0.7.0", build: "1",
        location: "~/Development/projects/whip/.build/xcode/Build/Products/Release")
    renderFitting(SettingsView().environmentObject(working),
           width: 520,
           to: output.appendingPathComponent("settings-not-installed.png"))
    BuildInfo.preview = BuildInfo.Preview(version: "0.7.0", build: "1", location: nil)

    // The widget is the surface glanced at without opening anything, so its
    // wrong states are the ones nobody notices. Both are rendered here.
    render(WhipWidgetView(entry: UsageEntry(date: .now, snapshot: working.snapshot), provider: .claude),
           size: CGSize(width: 170, height: 170),
           to: output.appendingPathComponent("widget-working.png"))
    render(WhipWidgetView(entry: UsageEntry(date: .now, snapshot: noQuota.snapshot), provider: .claude),
           size: CGSize(width: 170, height: 170),
           to: output.appendingPathComponent("widget-no-quota.png"))
    render(WhipWidgetView(entry: UsageEntry(date: .now, snapshot: rolledOver.snapshot), provider: .claude),
           size: CGSize(width: 170, height: 170),
           to: output.appendingPathComponent("widget-rolled-over.png"))
    render(WhipWidgetView(entry: UsageEntry(date: .now, snapshot: codexPreview.snapshot), provider: .codex),
           size: CGSize(width: 170, height: 170),
           to: output.appendingPathComponent("widget-codex.png"))
}
