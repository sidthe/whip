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
| Longest hold on a stale 5-hour reading | 5h | `LoopFileController.fiveHourHoldLimit` |
| Longest hold on a stale weekly reading | 7d | `LoopFileController.weeklyHoldLimit` |
| Refresh interval | 15s | `UsageStore` |

The thresholds sit below 100 on purpose: the point is to stop *before* the
window is gone, leaving room for the work you want to do yourself.

The two hold limits are belt and braces, not the mechanism. What ends a hold is
the reset instant the reading itself carries; the limits only stop a nonsense
future instant from pinning the loop for longer than the window it claims.

## Accounts with no plan quota

Claude Code reports 5-hour and weekly windows only for Claude plan accounts.
A session billed through the Anthropic API — an API key, `apiKeyHelper`,
Bedrock or Vertex — has no windows at all, so there is nothing for Whip to
guard and the loop simply keeps working.

The bridge detects this from inside the live session and records it, rather than
leaving Whip to guess from silence:

```jsonc
// ~/.claude/whip-rate-limits.json — a subscription reading
{ "five_hour_used_percentage": 42, "five_hour_resets_at": 1900000000,
  "captured_at": 1786370000, "quota_source": "subscription" }

// the same file for an API-billed session: a heartbeat, no figures
{ "quota_source": "none", "captured_at": 1786370000 }
```

| `quota_source` | Meaning |
|---|---|
| absent | A subscription reading written before this field existed. |
| `subscription` | Claude Code reported real windows. |
| `none` | A live session with no windows — API billing. |

Detection is either an API billing variable in the environment
(`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_USE_BEDROCK`,
`CLAUDE_CODE_USE_VERTEX`, or `apiKeyHelper` in `settings.json`), or the payload
itself: `context_window.current_usage` is non-null once an API response has
landed, and a response with no rate limits means there are none to report.

A `none` heartbeat never overwrites a subscription reading captured in the last
900 seconds, and ages out into "unknown" after the same 900 seconds — it is a
fact about a session that was running, not a standing claim about the account.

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
