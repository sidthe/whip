# Changelog

Notable changes to Whip. Format follows [Keep a Changelog](https://keepachangelog.com/1.1.0/);
versions follow [semantic versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.4.1] — 2026-08-11

### Removed
- Code and instructions that existed only for installs older than 0.4.0: a
  price-key migration for a settings blob nobody has, and manual repair steps
  for a stale login item no current build can create. 0.1.0–0.3.0 shipped in two
  days and had no users; compatibility code is the kind that never gets deleted,
  and every month it survives makes it look more load-bearing
  ([#41](https://github.com/sidthe/whip/issues/41)).

## [0.4.0] — 2026-08-11

### Added
- **Settings shows which build is running.** A new About section carries the
  version and build number, and — when the running copy is not the one in
  Applications — where it actually is. Reinstalling and still getting an old
  version left no way to find out but reading `Info.plist` by hand
  ([#38](https://github.com/sidthe/whip/issues/38)).

### Fixed
- **A development build can no longer register itself at login.**
  "Start Whip at login" registers whatever bundle is running, so flipping it
  while running from `.build/` or Xcode left a permanent login item pointing at
  a directory the next build deletes — no icon, no developer name, and
  unremovable from inside Whip. The toggle is now off for any copy outside
  Applications, and the About section says why
  ([#38](https://github.com/sidthe/whip/issues/38)).

## [0.3.0] — 2026-08-11

### Changed
- **The bundle identifier is now `com.sidthe.Whip`.** A bundle identifier is an
  identity, so this is effectively a new app to macOS: **settings reset to their
  defaults on upgrade**, and anyone who had customised their thresholds,
  transcripts path or price table should set them again once. No migration is
  shipped — for a release that is one day old, a permanent code path carrying
  the old identifier forward costs more than it saves
  ([#35](https://github.com/sidthe/whip/issues/35)).
  The old container and preferences domain are simply left on disk, inert and
  read by nothing.

### Added
- The rest thresholds are yours to set. Whip rested at a hard-coded 85% of the
  5-hour window and 95% of the week — one opinion about one working style, shown
  in Settings and impossible to change. Both are now sliders, fully independent,
  anywhere from 10% to 100%. The popover's rings warn at the configured values
  too, so a ring can no longer promise something the loop has stopped doing
  ([#29](https://github.com/sidthe/whip/issues/29)).
- `~/.claude/loop.md` states the rule it is enforcing and not just the
  measurement that tripped it. Claude could see that it had been rested without
  seeing what for, which makes a rest at 60% look arbitrary from the inside.
  Omitted where no threshold was consulted — a forced rest, or an account with
  no window the rule could ever fire on
  ([#29](https://github.com/sidthe/whip/issues/29)).
- The weekly window shows when it resets, in the popover and in the widget.
  "58% of the week" cannot be read without knowing whether it refills in two
  hours or in five days ([#31](https://github.com/sidthe/whip/issues/31)).

### Fixed
- **Whip no longer asks "would like to access data from other apps" on every
  launch.** Two causes, both in the build configuration. Whip is not sandboxed,
  and macOS requires a non-sandboxed app's App Group identifier to begin with
  its team id — ours did not, so the container was never recognised as one Whip
  owned and every access counted as reaching into another app's data. The
  installed build also carried `get-task-allow`, the debug entitlement, and
  macOS will not hold a permission grant for a binary that can be attached to.
  The group is now derived as `$(DEVELOPMENT_TEAM).group.com.sidthe.Whip`, and
  Release builds no longer carry the debug entitlement. Measured before and
  after: four `SystemPolicyAppData` requests became none across three launches
  ([#35](https://github.com/sidthe/whip/issues/35)).
- The README's screenshots are visible on GitHub's dark theme. They were
  transparent light-mode renders, so their near-black text composited onto a
  near-black page and disappeared — leaving two coloured rings floating on their
  own for roughly half of readers. Every state is now rendered in both
  appearances ([#28](https://github.com/sidthe/whip/issues/28)).

## [0.2.0] — 2026-08-10

### Added
- The popover shows the week as well as the 5-hour window: two dials side by
  side, each with its own percentage in the middle and its own colour for how
  close it is to resting the loop. A comfortable 5-hour figure beside a week
  that is nearly gone now reads at a glance instead of being a row people read
  past. The two quota rows are gone with it — each figure is printed inside its
  own dial ([#16](https://github.com/sidthe/whip/issues/16),
  [#17](https://github.com/sidthe/whip/issues/17)).

### Fixed
- Paths in Settings are shown as `~/.claude/loop.md` rather than in full. The
  absolute form put the account's short username on screen — and into every
  screenshot, screen share and bug report — to say something the reader already
  knew ([#23](https://github.com/sidthe/whip/issues/23)).
- Both schemes, **Whip** and **WhipWidget**, are now generated from
  `project.yml`. They were left to Xcode's autocreation, which local user data
  can suppress per target — leaving a freshly generated project offering only
  WhipWidget in the scheme dropdown, with the app itself unbuildable from the UI
  ([#19](https://github.com/sidthe/whip/issues/19)).
- Settings opens in front. Whip is an accessory app, so opening Settings did not
  activate it and the window arrived behind whatever was already there — or on
  another Space, invisible ([#14](https://github.com/sidthe/whip/issues/14)).
- Settings no longer scrolls when it does not need to. The view pinned itself to
  600pt while its content measured 632, so it scrolled by exactly the amount it
  was short and clipped the last line ([#15](https://github.com/sidthe/whip/issues/15)).
- The loop no longer resumes 15 minutes into a window it had already spent.
  Whip rested at 100%, Claude went quiet, the reading aged out, and the loop was
  told to work again with the window still gone — the exact failure the app
  exists to prevent. A reading taken inside the window still running is now
  treated as a lower bound on current usage rather than discarded, so the rest
  holds until the window it named is over
  ([#11](https://github.com/sidthe/whip/issues/11)).
- A percentage from a window that has already ended is no longer displayed as
  current. Claude Code keeps reporting a finished window for up to an hour after
  the rollover; Whip already refused to show the reset instant that arrived with
  it, and now withholds the percentage too, saying what it is waiting for
  ([#12](https://github.com/sidthe/whip/issues/12)).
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

[Unreleased]: https://github.com/sidthe/whip/compare/v0.4.1...HEAD
[0.4.1]: https://github.com/sidthe/whip/releases/tag/v0.4.1
[0.4.0]: https://github.com/sidthe/whip/releases/tag/v0.4.0
[0.3.0]: https://github.com/sidthe/whip/releases/tag/v0.3.0
[0.2.0]: https://github.com/sidthe/whip/releases/tag/v0.2.0
[0.1.0]: https://github.com/sidthe/whip/releases/tag/v0.1.0
