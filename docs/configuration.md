# Configuration

Whip is deliberately thin on settings. Most behaviour is either a constant with
a defensible value or something the loop templates express better than a
checkbox.

## In the app

| Setting | Default | What it does |
|---|---|---|
| Start Whip at login | off | Keeps enabled provider monitors available across restarts. This is global, not provider-specific. |
| Claude support | on | Reads Claude quota and local transcript estimates. Off stops both and safely rests a Whip-managed Claude loop. |
| Manage `~/.claude/loop.md` | on | Off leaves the file completely alone. Nothing is written and the existing content stays. |
| Claude projects | `~/.claude/projects` | Where the `*.jsonl` transcripts live, used for the local cost estimate. Not used for quota. |
| Autonomous Loop (menu bar) | on | Off forces the resting state whatever the quota says. |
| Codex support | off | Reads Codex quota through app-server and writes the minimal Codex execution-gate state. |
| First Codex window threshold | 85% | Rests only Codex when its first reported window reaches this value. The UI names it from its real duration, such as Weekly. |
| Additional Codex window threshold | 95% | Appears only when Codex reports another window and uses that window's real duration as its label. |

## Codex preview privacy boundary

Codex support is disabled by default. When enabled, Whip launches
`codex app-server --stdio` for a bounded quota request and keeps only
`usedPercent`, `windowDurationMins`, `resetsAt`, and the local capture time.
Raw JSON, stderr, account metadata, session ids, transcript paths, and absolute
home paths are neither persisted nor logged.

The GUI resolves Codex without running a login shell: first from its inherited
`PATH`, then from the standard user-local, Homebrew, and `/usr/local` install
locations. Raw paths never appear in the UI or error reports.

The popover and Settings keep Claude and Codex on separate provider tabs. Each
provider can be enabled independently; disabled providers disappear from the
popover, while Settings always keeps both tabs available so they can be restored. The
widget gallery likewise offers **Whip — Claude** and **Whip — Codex** as separate
widgets; add both if both providers should remain visible at a glance.

The opt-in installer flag `--codex` installs an execution helper and a Codex
PreToolUse adapter. The adapter contains no scan rules; it delegates to the
canonical `credentials-scanner`, fails closed when that scanner or the hook
payload is unavailable, and abbreviates the home directory in scanner feedback.

The scanner detects high-confidence credentials and structured personal data.
It cannot prove arbitrary text, images, or documents contain no private data.
Use repository `.secretscanpolicy` rules to forbid opaque artifact types, and
keep the repository hooks and CI workflow installed.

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
App Group container. Whip ships **with a group configured**, because without one
the widget can only ever show a placeholder.

The identifier is derived, not literal:

```
WHIP_APP_GROUP: $(DEVELOPMENT_TEAM).group.com.sidthe.Whip
```

**The team id prefix is load-bearing.** Whip is not sandboxed, and macOS
requires a non-sandboxed app's group identifier to begin with its team id.
Without it the container is not recognised as one Whip owns, every access counts
as reaching into another app's data, and the "would like to access data from
other apps" prompt returns on **every launch** — the app works, and asks again
forever.

Reading the container is what raises the prompt at all, so the trade-off is:

| `WHIP_APP_GROUP` | Widget | Prompt |
|---|---|---|
| `$(DEVELOPMENT_TEAM).group.com.sidthe.Whip` (default) | live data | once |
| empty | placeholder only | never |

`install.sh` passes the value for you: your team id when it finds a signing
identity, and empty when it does not — a build with no team cannot form a valid
group identifier, so it gets none rather than a broken one.

To use your own group, set `settings.base.WHIP_APP_GROUP` in `project.yml` and
run `xcodegen generate`. The two files under `Supporting/` reference
`$(WHIP_APP_GROUP)` and do not need editing. To turn it off entirely, set it to
`""`.

Installed builds also set `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO`, which keeps
the `get-task-allow` debug entitlement out of them. macOS will not hold a
permission grant for a binary that can be attached to by a debugger, so leaving
it in brings the prompt back regardless of the group identifier.

## Environment

`CLAUDE_CONFIG_DIR` — if set, the install and uninstall scripts use it instead
of `~/.claude`.
