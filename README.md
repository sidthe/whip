# Whip

A privacy-first macOS 13+ menu-bar app that reads Claude Code's local JSONL session files, estimates token/API-equivalent spend, and switches a global Claude Code loop file between working and resting as your quota moves.

## Generate and run

**Requires macOS 13+ to run, and Xcode 16.3+ to build** — XcodeGen emits the current project format, which older Xcode versions refuse to open.

This repository is an [XcodeGen](https://github.com/yonaskolb/XcodeGen) project. The `.xcodeproj` is generated, not committed — generate it first:

```bash
brew install xcodegen
xcodegen generate
open Whip.xcodeproj
```

Choose the **Whip** scheme, set your signing team, and make the App Group identifier unique before running. The project does not include an App Sandbox entitlement: that lets the app read `~/.claude/projects` and write `~/.claude/loop.md`. For an App Store build, enable the sandbox and replace path storage with security-scoped bookmarks.

## First run

Open Settings from the menu bar and set:

- **Claude projects**: normally `~/.claude/projects`.
- **Manage `~/.claude/loop.md`**: on by default. See [The loop file](#the-loop-file) below. There is no list of projects to configure — you pick the repository by starting `/loop` in it.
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

## The loop file

Whip maintains exactly one file: `~/.claude/loop.md`.

Claude Code resolves a loop file as `<cwd>/.claude/loop.md` first and falls back to the global one, so with no project-level file anywhere this single file governs every repository. You choose which repository is being worked on by starting `/loop` there — the loop already knows where it is, so Whip does not track a list of projects.

It holds one of two states, and nothing in between:

| State | When | What it says |
|---|---|---|
| **Active** | There is quota | Work the backlog of this repository: unfinished local work first, then unmet criteria in `SUCCESS.md`, then the current milestone in `MILESTONES.md`, then open GitHub issues. Skip anything needing a decision from the user, and say what was skipped. |
| **Resting** | The 5-hour quota is at or above 85%, or the weekly at 95%, and the window has not reset | Stop the tick immediately, call no tools, say when quota returns. |

Turning **Autonomous Loop** off in the menu bar forces the resting state regardless of quota. Turning it back on restores whichever state the quota calls for.

The two texts ship as bundle resources (`templates/loop-active.md`, `templates/loop-resting.md`) and are the only copies. Whip owns the whole file rather than a marked block — the two states contradict each other, and standing instructions above a "rest now" block would tell Claude to work in the same breath. A repository that needs different behaviour overrides the global file completely by having its own `.claude/loop.md`.

Writes are atomic and skipped when nothing changed, so a 15-second refresh does not churn the file's mtime.

## Stale quota data

The statusline bridge only runs while a Claude session is alive. Between sessions the file freezes, and its numbers stop being a measurement.

Whip therefore treats anything older than 15 minutes as **unknown, not current**: the percentage is not displayed as live, and the app falls back to its local transcript estimate with a caption saying how old the reading is — "Last seen 7h ago — Claude Code is not running, so this is not current". A capture with no timestamp at all is treated as ancient rather than current.

Unknown quota counts as *available*. Refusing to work whenever the data is stale would deadlock the loop, because nothing running is exactly what makes the data stale.

## Tests

```bash
swift run WhipCoreTests
```

`WhipCore` is the Foundation-only decision layer — loop-state selection, telemetry reading, settings decoding — packaged so the suite runs with the Swift toolchain alone, without Xcode or an XCTest bundle. It reads the real `templates/*.md`, so the tests fail if the shipped instructions drift from what they promise.

CI runs that suite and a full `xcodebuild` of the app on every push, alongside the secret and PII scan.

## Privacy

Whip makes no network requests of any kind. Transcripts are read from disk to compute a local estimate and are never copied, summarised or transmitted. The statusline bridge writes rate-limit metadata only — never prompts or transcript content. All state stays in `~/.claude` and the app's own container.

## Widget

Whip writes `usage-snapshot.json` to its App Group container after each successful refresh. When running locally from Xcode before you register the App Group with your developer team, it falls back to `~/Library/Application Support/Whip/usage-snapshot.json`. The WidgetKit extension only reads that small file, so it never scans user transcript data itself.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). What Whip is for, and what it deliberately is not, is in [SUCCESS.md](SUCCESS.md).

## Licence

MIT — see [LICENSE](LICENSE).
