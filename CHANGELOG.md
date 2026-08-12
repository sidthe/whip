# Changelog

Notable changes to Whip. Format follows [Keep a Changelog](https://keepachangelog.com/1.1.0/);
versions follow [semantic versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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

[Unreleased]: https://github.com/sidthe/whip/compare/v0.5.0...HEAD
[0.5.0]: https://github.com/sidthe/whip/releases/tag/v0.5.0
[0.4.1]: https://github.com/sidthe/whip/releases/tag/v0.4.1
[0.4.0]: https://github.com/sidthe/whip/releases/tag/v0.4.0
