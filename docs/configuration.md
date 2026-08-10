# Configuration

Whip is deliberately thin on settings. Most behaviour is either a constant with
a defensible value or something the loop templates express better than a
checkbox.

## In the app

| Setting | Default | What it does |
|---|---|---|
| Manage `~/.claude/loop.md` | on | Off leaves the file completely alone. Nothing is written and the existing content stays. |
| Claude projects | `~/.claude/projects` | Where the `*.jsonl` transcripts live, used for the local cost estimate. Not used for quota. |
| Autonomous Loop (menu bar) | on | Off forces the resting state whatever the quota says. |

## Constants worth knowing

| Constant | Value | Where |
|---|---|---|
| 5-hour rest threshold | 85% | `LoopFileController.fiveHourPauseThreshold` |
| Weekly rest threshold | 95% | `LoopFileController.weeklyPauseThreshold` |
| Reading freshness limit | 900s | `OfficialRateLimitState.maximumAge` |
| Refresh interval | 15s | `UsageStore` |

The thresholds sit below 100 on purpose: the point is to stop *before* the
window is gone, leaving room for the work you want to do yourself.

## What Claude is actually told

The two states are plain markdown you can read and edit:

- [`templates/loop-active.md`](../templates/loop-active.md)
- [`templates/loop-resting.md`](../templates/loop-resting.md)

They ship as bundle resources and are the only copies, so editing them changes
what a tick does. Rebuild after editing.

**Per-repository override.** Claude Code reads `<cwd>/.claude/loop.md` first.
Any repository with its own file ignores Whip entirely — that is the escape
hatch when one project needs different rules.

## The App Group and the widget

The widget is sandboxed, so it can only read the app's data through a shared
App Group container. Whip ships with **no group configured**, because touching
`~/Library/Group Containers` triggers the macOS "would like to access data from
other apps" prompt on every build whose signature changed.

Trade-off:

| `WHIP_APP_GROUP` | Widget | TCC prompt |
|---|---|---|
| empty (default) | placeholder only | never |
| a registered group | live data | on signature change |

To enable it:

1. Register an App Group with your developer team (Xcode → Signing &
   Capabilities, or the developer portal).
2. Set it in `project.yml` under `settings.base.WHIP_APP_GROUP`.
3. Add the same identifier to `Supporting/Whip.entitlements` and
   `Supporting/WhipWidget.entitlements`.
4. `xcodegen generate` and rebuild.

## Environment

`CLAUDE_CONFIG_DIR` — if set, the install and uninstall scripts use it instead
of `~/.claude`.
