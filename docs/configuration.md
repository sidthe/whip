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
App Group container. Whip ships **with a group configured** (`group.com.arcea.Whip`), because
without one the widget can only ever show a placeholder.

The cost is the macOS "would like to access data from other apps" prompt.
It is keyed to the **code signature**, so:

| | Prompt |
|---|---|
| An installed, signed build | once |
| Rebuilding during development | every build, because the signature changes each time |

Trade-off:

| `WHIP_APP_GROUP` | Widget | Prompt |
|---|---|---|
| `group.com.arcea.Whip` (default) | live data | once per signature |
| empty | placeholder only | never |

To use your own group, set it in `project.yml` under
`settings.base.WHIP_APP_GROUP` **and** in both files under `Supporting/`, then
`xcodegen generate`. To turn it off entirely, clear all three.

## Environment

`CLAUDE_CONFIG_DIR` — if set, the install and uninstall scripts use it instead
of `~/.claude`.
