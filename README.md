# Whip

A privacy-first macOS 13+ menu-bar app that reads Claude Code's local JSONL session files, estimates token/API-equivalent spend, and controls a local automation circuit breaker.

## Generate and run

This repository is an [XcodeGen](https://github.com/yonaskolb/XcodeGen) project. The `.xcodeproj` is generated, not committed — generate it first:

```bash
brew install xcodegen
xcodegen generate
open Whip.xcodeproj
```

Choose the **Whip** scheme, set your signing team, and make the App Group identifier unique before running. The project does not include an App Sandbox entitlement: that lets the user-selected app read `~/.claude/projects` and write a lock file in an arbitrary automation project. For an App Store build, enable the sandbox and replace path storage with security-scoped bookmarks.

## First run

Open Settings from the menu bar and set:

- **Claude projects**: normally `~/.claude/projects`.
- **Automation projects**: every repository you want guarded. Add as many as you like — Whip maintains each one's `.claude/loop.md` and writes the pause lock into all of them together. The 5-hour quota is a single shared budget, so there is deliberately no "current project" selection: whichever one you did not select would otherwise be left unguarded while still contributing to the same percentage.
- **Token limit** and **reset hour**: the local estimate’s reference values.

The app scans `*.jsonl` recursively, parsing `message.usage` (or `usage`) for `input_tokens`, `output_tokens`, `cache_read_input_tokens`, and `cache_creation_input_tokens`. It deduplicates streamed records by request/message identifier, limits totals to the current configured reset window, and calculates burn rate from the past hour. The figures are local estimates; transcript records do not provide authoritative subscription quota percentage or rate-limit reset time.

The model-price table in `Sources/App/MonitorSettings.swift` is deliberately local and editable. Update it to match the models and pricing you use before relying on the cost estimate.

### Accurate Claude.ai quota percentage

Transcript token throughput is not a subscription quota: cache reads in particular can be huge while having a different effect on the Claude.ai 5-hour limit. To display the exact 5-hour/weekly percentage and reset time already known by Claude Code, install the included local statusline bridge:

```bash
chmod +x scripts/whip-statusline.sh
cp scripts/whip-statusline.sh ~/.claude/whip-statusline.sh
```

Then add this to `~/.claude/settings.json` (or merge its `statusLine` property with your existing settings):

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/whip-statusline.sh"
  }
}
```

After the next Claude response, the script writes only rate-limit metadata to `~/.claude/whip-rate-limits.json`. The menu-bar app and widget prefer this official local capture; otherwise they clearly fall back to a local estimate.

## Circuit breaker contract

When **Autonomous Loop** is switched off, the app atomically creates `.rate_limit_lock` in **every** configured project, containing the Unix timestamp of the reset time. Switching it on removes them all. If any project cannot be written — the folder was moved or deleted — the toggle reports the failure rather than silently leaving that project unguarded.

This lock is the authority, and it is checked before anything else. It works precisely because Whip writes it from outside the Claude session: a session that has exhausted its quota cannot be relied upon to record its own exhaustion, but the app always can.

Your worker can use this guard before claiming work:

```bash
lock_file="$PROJECT_DIR/.rate_limit_lock"
if [[ -f "$lock_file" ]]; then
  resume_at="$(tr -dc '0-9' < "$lock_file")"
  now="$(date +%s)"
  if [[ "$resume_at" =~ ^[0-9]+$ && "$now" -lt "$resume_at" ]]; then
    exit 0
  fi
  rm -f "$lock_file"
fi
```

## Autonomous queue harness

Whip does not poll GitHub or start Claude loops itself. Use **Install harness** on a project row in Settings, which copies [work_manager.sh](templates/work_manager.sh) into the project root, [loop.md](templates/loop.md) to `.claude/loop.md` if there is not one already, and adds the two runtime files to the project's `.gitignore`.

Those two files in `templates/` ship as bundle resources and are the only copies — installing from the app and copying them by hand give you the same bytes. Re-running **Update harness** rewrites the script, so project-specific instructions belong in `loop.md`, which is never overwritten.

The manager checks, in order: Whip's lock, the official quota, uncommitted work, then the GitHub issue queue. It always exits 0 and publishes `.whip_queue_state.json`, which Whip reads to show queue status without making any network request of its own.

| Status | Meaning |
|---|---|
| `RATE_LIMITED` | Whip's lock is set and has not expired |
| `BUDGET_EXHAUSTED` | A usage window is at or above its threshold, per the statusline capture |
| `LOCAL_WORK_PENDING` | `git status --porcelain` is non-empty, untracked files included |
| `GITHUB_ISSUE_AVAILABLE` | Oldest open issue not skipped by label or number |
| `IDLE` | Nothing to do, including `gh` missing or logged out |

Tunable by environment: `BUDGET_5H_PCT` (90), `BUDGET_7D_PCT` (95), `RATE_LIMIT_STALE_SECS` (900), `SKIP_LABELS` (`agent:blocked,agent:wip,tracking`), `SKIP_ISSUES`, `RATE_LIMIT_FILE`.

Stale telemetry counts as *unknown*, never as *limited*. The statusline bridge only runs while a Claude session is alive, so treating staleness as exhaustion would deadlock the loop — nothing running is exactly what makes the file stale.

When the official 5-hour percentage reaches 85%, Whip atomically replaces only its marked block in each project's `.claude/loop.md` with a no-tools pause instruction, and restores the active guard after the reset. Everything outside the markers is preserved byte-for-byte. A loop turn already in progress cannot be interrupted by editing a file; `.rate_limit_lock` remains the immediate breaker for shell workers.

## Widget

Whip writes `usage-snapshot.json` to its App Group container after each successful refresh. When running locally from Xcode before you register the App Group with your developer team, it falls back to `~/Library/Application Support/Whip/usage-snapshot.json`. The WidgetKit extension only reads that small file, so it never scans user transcript data itself.
