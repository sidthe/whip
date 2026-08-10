# Milestones

Measured against the criteria in [SUCCESS.md](SUCCESS.md).

## M1 — Usage monitor · shipped

Menu-bar app and WidgetKit extension reading Claude Code's local `*.jsonl`
transcripts: token totals, message counts, burn rate, and a cost estimate from
a locally editable price table. Deduplicates streamed records by request or
message id and limits totals to the configured window.

**Measured:** S5 met — everything is read locally and no request leaves the
machine. S3 not yet met: transcript throughput was presented as though it were
the subscription quota, which it is not.

## M2 — Official quota, not an estimate · shipped

A statusline bridge (`scripts/whip-statusline.sh`) captures Claude Code's own
5-hour and weekly percentages and their exact reset instants into
`~/.claude/whip-rate-limits.json`. The app prefers this over its own estimate
and labels which one it is showing.

**Measured:** S3 partially met — the figures became real, but nothing checked
how old they were, so a frozen reading was still shown as current. Closed in M4.

## M3 — One global loop file, two states · shipped

Whip maintains `~/.claude/loop.md` in one of two states: work the backlog while
there is quota, rest when there is none. Replaced an earlier design that
installed a shell script, a lock file and a state file into every project and
tracked a list of them.

**Measured:** S1, S2, S6 and S7 met. The loop pauses at 85% before a tick can
spend the remainder, restores itself after the reset with no user action,
writes exactly one file in the home directory, and directs work at local
changes, `SUCCESS.md`, `MILESTONES.md` and issues in that order.

## M4 — Truthful reporting · shipped

Readings older than 15 minutes are treated as unknown rather than current; the
UI reports their age. Settings decode field by field so one schema change
cannot silently reset everything. The loop-file write no longer shares a
failure path with the transcript scan.

**Measured:** S3 met — no figure is shown as live unless measured within 15
minutes. S4 met — stale and missing telemetry both yield the working state,
verified by test.

## M5 — First open-source release · shipped

MIT licence, contributing guide, a 55-check test suite runnable with the Swift
toolchain alone, and CI running both the tests and a real `xcodebuild`.

**Measured:** S1–S7 are covered by automated checks except S5, which is
structural — the app makes no network calls at all. CI now builds the app for
real on Xcode 16.4 and asserts both templates are inside the built bundle; a
compiling app that cannot write a loop file would otherwise pass unnoticed.

The workflow's first run taught its own lesson: it reported success without
building anything, because `xcodebuild` was piped through a formatter and the
step took the formatter's exit code. A green tick that cannot go red is worse
than no CI. Fixed, and the build failure it had been hiding — a project format
newer than the runner's Xcode — fixed with it.

## Next

- Tag `v0.1.0` and make the repository public.
- Screenshots in the README.
- Decide whether the local cost estimate earns its place, or whether the app
  should show quota and loop state only.
