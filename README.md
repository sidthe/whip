# Whip

A privacy-first macOS 13+ menu-bar app that reads Claude Code's local JSONL session files, estimates token/API-equivalent spend, and controls a local automation circuit breaker.

## Generate and run

This repository is an [XcodeGen](https://github.com/yonaskolb/XcodeGen) project. With full Xcode installed:

```bash
brew install xcodegen
xcodegen generate
open Whip.xcodeproj
```

Choose the **Whip** scheme, set your signing team, and make the App Group identifier unique before running. The project does not include an App Sandbox entitlement: that lets the user-selected app read `~/.claude/projects` and write a lock file in an arbitrary automation project. For an App Store build, enable the sandbox and replace path storage with security-scoped bookmarks.

## First run

Open Settings from the menu bar and set:

- **Claude projects**: normally `~/.claude/projects`.
- **Automation project**: the directory that contains your queue script.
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

When **Autonomous Loop** is switched off, the app atomically creates `<automation-project>/.rate_limit_lock`, containing the Unix timestamp of the configured reset time. Switching it on removes that file.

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

Whip does not poll GitHub or start Claude loops itself. Copy [work_manager.sh](templates/work_manager.sh) to your queue project as `work_manager.sh`, make it executable, and copy [loop.md](templates/loop.md) to `.claude/loop.md`. The manager checks the lock, uncommitted work, and GitHub locally; it writes `.whip_queue_state.json`, which Whip reads to display the queue status without making any network request.

When an official Claude Code rate-limit percentage reaches 85%, Whip atomically updates only its marked block in the project’s `.claude/loop.md` with a no-tools pause instruction. The next `/loop` iteration therefore exits before spending more tokens. When the percentage falls below the threshold after reset, Whip restores the active guard. A loop turn already in progress cannot be interrupted by editing a file; the `.rate_limit_lock` remains the immediate circuit breaker for shell workers.

## Widget

Whip writes `usage-snapshot.json` to its App Group container after each successful refresh. When running locally from Xcode before you register the App Group with your developer team, it falls back to `~/Library/Application Support/Whip/usage-snapshot.json`. The WidgetKit extension only reads that small file, so it never scans user transcript data itself.
