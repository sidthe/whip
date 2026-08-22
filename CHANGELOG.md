# Changelog

Notable changes to Whip. Format follows [Keep a Changelog](https://keepachangelog.com/1.1.0/);
versions follow [semantic versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.7.0] — 2026-08-22

### Added
- **Opt-in Codex support beside Claude.** Whip reads ChatGPT/Codex quota through
  the authenticated local `codex app-server`, labels windows from their reported
  duration (including weekly allocations), and controls an independent execution
  gate for scheduled Codex ticks.
- **Separate provider surfaces.** Claude and Codex have their own popover tabs,
  settings, status, thresholds, autonomous-loop control, and independently
  addable widgets. Either provider can be disabled without hiding its settings
  tab, and disabling both leaves a clear route back to Settings.
- **Codex execution-gate integration.** Whip can gate an externally scheduled
  Codex tick. Its automation helper requires a separately provisioned publishing
  guard and is not part of the public installation instructions.

### Changed
- Settings now puts the global login option first, gives each provider an
  equivalent status/resume card above its loop controls, and makes the provider
  selector deliberately prominent.
- The Settings window has a stable, roomier minimum height. The menu-bar label
  has a fixed outer width so changing providers cannot move the open popover.
- Codex's first quota request shows an explicit Loading state and survives an
  unrelated Claude watcher refresh instead of waiting for the retry interval.

### Security
- Codex protocol responses are immediately projected to quota percentages,
  durations, reset times, and a local timestamp. Whip does not persist or log
  raw responses, account identifiers, email, auth tokens, sessions, transcript
  paths, or repository identity.
- The Codex gate stores only work/rest state and timestamps. Active decisions
  expire after 15 minutes, and missing scanner/hook state fails closed.

## [0.6.0] — 2026-08-13

### Changed
- **The working tick takes work from GitHub only.** Three sources: the working
  tree, open pull requests, and issues carrying a `status:queued` label with no
  `needs:` label. Reading `SUCCESS.md`, `MILESTONES.md`, a roadmap or a
  changelog and deciding from them what to build is now forbidden — a gap found
  in a document is not a request, and work nobody signalled is work nobody can
  refuse before it exists.
- **The loop no longer closes issues.** Closing is the author's, including when
  the work is obviously done; a finished tick sets `status:review` +
  `needs:check` and comments what shipped. This reverses the closing behaviour
  added in 0.5.0. Fixes to an open PR are committed locally and wait to be
  pushed.
- **The label contract is documented in the README**, with the one command that
  creates the labels.

## [0.5.0] — 2026-08-12

### Fixed
- **A rest no longer kills the loop.** The resting file said "do not call any
  tool", which also forbade the call that schedules the next tick — so a `/loop`
  started while the quota was spent rested correctly and then never came back,
  because nothing was left to wake it. Resting now keeps the loop scheduled
  first and stops only the work.

### Changed
- **The working tick keeps the issue tracker honest.** Before taking new work it
  closes open issues whose outcome is already true in the repository, evidence
  first; and when the oldest issue is too vague to act on, staging it — tier,
  spec, plan comment — is the tick's work rather than something skipped forever.

## [0.4.1] — 2026-08-11

### Removed
- Unreachable compatibility code, and the instructions that went with it: a
  price-key migration reading a settings blob no install has, and manual repair
  steps for a login item no current build can create. Compatibility code is the
  kind nobody deletes — every month it survives makes it look more load-bearing
  ([#41](https://github.com/sidthe/whip/issues/41)).

## [0.4.0] — 2026-08-11

First release.

### Added
- **Claude Code's real quota in the menu bar**, 5-hour and weekly, captured
  locally by a statusline bridge. Two dials side by side, each carrying its own
  percentage and its own colour for how close *it* is to resting the loop, so a
  comfortable five hours beside a week that is nearly gone reads at a glance.
- **Two-state management of a single global `~/.claude/loop.md`** — working
  while there is quota, resting once a threshold is crossed, until that window
  resets. The file states the rule it is enforcing and not just the measurement
  that tripped it, so the agent can see what it was rested for.
- **Rest thresholds are yours to set**, independent for the two windows,
  anywhere from 10% to 100%.
- **Manual override** — the Autonomous Loop switch forces resting whatever the
  quota says.
- **Both windows show when they reset**, in the popover and in the widget: a
  percentage without its horizon cannot be read.
- **Settings → About** names the running build, and where it is when that is not
  Applications.
- WidgetKit extension showing loop state, quota and burn rate.
- Local cost estimate from transcripts against an editable price table. Affects
  nothing but the cost figure — never the loop.
- `scripts/install.sh` / `scripts/uninstall.sh`, a `Makefile`, an app icon
  generated from the brand geometry, and a `WhipKit` test suite plus a bash test
  for the statusline bridge — both runnable with the Swift toolchain alone.

### What it refuses to do
- **Never states what it does not know.** No invented reset times, no local
  estimate dressed as an official reading, no percentage from a finished window
  shown as current, and no red warning for an account billed through the
  Anthropic API that simply has no quota window to guard.
- **Never drops a rest because a reading aged.** A reading taken inside a window
  that is still running is a lower bound on current usage, so a rest holds until
  the window it named is over rather than lapsing while the window is still
  gone.
- **Never registers a development build at login**, which would pin a login item
  to a directory the next build deletes.
- **Never talks to the network.** Nothing leaves the machine.

[Unreleased]: https://github.com/sidthe/whip/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/sidthe/whip/releases/tag/v0.7.0
[0.6.0]: https://github.com/sidthe/whip/releases/tag/v0.6.0
[0.5.0]: https://github.com/sidthe/whip/releases/tag/v0.5.0
[0.4.1]: https://github.com/sidthe/whip/releases/tag/v0.4.1
[0.4.0]: https://github.com/sidthe/whip/releases/tag/v0.4.0
