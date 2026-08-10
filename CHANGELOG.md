# Changelog

Notable changes to Whip. Format follows [Keep a Changelog](https://keepachangelog.com/1.1.0/);
versions follow [semantic versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed
- Accounts billed through the Anthropic API — an API key, `apiKeyHelper`,
  Bedrock or Vertex — no longer see a permanent red *"No quota data yet — send
  one Claude message to populate it"*. Claude Code publishes quota windows only
  for plan accounts, so no message could ever have populated it. The statusline
  bridge now records `quota_source` in `~/.claude/whip-rate-limits.json`, and
  every surface says **No plan quota** in plain type instead of warning about a
  reading that is never coming ([#5](https://github.com/sidthe/whip/issues/5)).

## [0.1.0] — first public release

### Added
- Menu-bar app showing Claude Code's real 5-hour and weekly quota, captured
  locally by a statusline bridge.
- Two-state management of a single global `~/.claude/loop.md`: **working** while
  there is quota, **resting** at or above 85% of the 5-hour window (95% weekly)
  until it resets.
- Manual override — the Autonomous Loop switch forces resting whatever the
  quota says.
- WidgetKit extension showing loop state and burn rate.
- Local cost estimate from transcripts, against an editable price table.
- `scripts/install.sh` / `scripts/uninstall.sh`, and a `Makefile`.
- Brand-derived app icon generated from source geometry by
  `scripts/make-app-icon.swift`.
- `WhipKit` test suite, plus a bash test for the statusline bridge, runnable with the Swift toolchain alone.

### Fixed
- Quota figures were shown as current no matter how old they were. The
  statusline bridge only runs while a Claude session is alive, so the file
  freezes between sessions and the app reported a stale percentage — most
  visibly a value that "randomly" reappeared hours later. Readings older than
  15 minutes are now reported as stale, with their age.
- The loop-file write shared a failure path with the transcript scan, so a
  wrong transcripts directory silently stopped the quota guard entirely.
- Settings decoded all-or-nothing: one missing key reset every setting to its
  default.

[Unreleased]: https://github.com/sidthe/whip/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/sidthe/whip/releases/tag/v0.1.0
