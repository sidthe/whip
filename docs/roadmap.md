# Milestones

Measured against the criteria in [goals.md](goals.md).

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
changes, `goals.md`, `roadmap.md` and issues in that order.

## M4 — Truthful reporting · shipped

Readings older than 15 minutes are treated as unknown rather than current; the
UI reports their age. Settings decode field by field so one schema change
cannot silently reset everything. The loop-file write no longer shares a
failure path with the transcript scan.

**Measured:** S3 met — no figure is shown as live unless measured within 15
minutes. S4 met — stale and missing telemetry both yield the working state,
verified by test.

## M5 — First open-source release · shipped

MIT licence, contributing guide, a test suite of 57 checks at the time —
runnable with the Swift toolchain alone — and CI running both the tests and a
real `xcodebuild`.

**Measured:** S1–S7 are covered by automated checks except S5, which is
structural — the app makes no network calls at all. CI now builds the app for
real on Xcode 16.4 and asserts both templates are inside the built bundle; a
compiling app that cannot write a loop file would otherwise pass unnoticed.

The workflow's first run taught its own lesson: it reported success without
building anything, because `xcodebuild` was piped through a formatter and the
step took the formatter's exit code. A green tick that cannot go red is worse
than no CI. Fixed, and the build failure it had been hiding — a project format
newer than the runner's Xcode — fixed with it.

## M6 — One writer, one window · shipped

The quota display flapped between 96% and 69% and the reset time jumped with
it. Three rounds of fixes in the app did not stop it, because the cause was not
in the app.

Removed first: the fabrications. `usageFraction` fell back to the local
transcript estimate whenever no live official reading existed, and that estimate
runs several hundred times its reference figure on a normal day, so it clamped
to a hard 100%. `resetAt` fell back to a locally computed daily boundary
unrelated to Claude's 5-hour window. Both now go to nil and show an em dash, and
the two settings that fed them — an invented token limit and a reset hour —
were deleted, because neither was ever the user's to set.

That was necessary and not sufficient. The alternation was in the bridge file
itself:

    12:05:44  used=96%  resets=10:10   <- a window that ended two hours ago
    12:05:45  used=69%  resets=15:40   <- the live window
    12:05:59  used=96%  resets=10:10

Every Claude Code session runs the statusline bridge, and a session reports the
limits it last knew — the previous window's figures, stamped with the current
time. Two sessions take turns overwriting one file. No freshness check can catch
this: both writes are seconds old. Every earlier fix assumed a single writer.

The window now identifies itself. `five_hour_resets_at` only moves forward, so a
payload naming an earlier reset belongs to an older window and is dropped;
within a window usage only grows, so the higher figure wins. Sixteen checks in
`scripts/test-statusline.sh` pin it.

Two corrections along the way are worth recording, both self-inflicted. A switch
of every surface to "tokens left" was reverted to usage percentage. And treating
an elapsed reset instant as invalidating the whole reading blanked the display
for as long as the lag lasted — observed 75 minutes past a rollover, alongside a
capture one second old — leaving the app claiming it was waiting for data it
already had. An elapsed reset now invalidates only the reset *time*, which is
the part that is actually wrong.

The widget also worked for the first time. `install.sh` built with
`CODE_SIGNING_ALLOWED=NO`, which produces an ad-hoc signature carrying no
entitlements, so the App Group was stripped and WidgetKit never registered the
extension — it could not have appeared in the gallery from any install this
script had ever performed. Signing is now on by default. A second defect sat
behind it: the team id was read from the parenthesised value in the signing
certificate's common name, which is the certificate id, not the team. The team
is the OU, so the build asked for a team that does not exist while valid
profiles sat under the real one.

**Measured:** S3 met, and this time at the source — no figure is derived from a
different measurement than the one it claims to be, and a stale window is
rejected before it reaches the app rather than being filtered after. S4 held
through the change: an unusable reset instant costs the reset row, never the
loop, verified by test. S5 unchanged — the bridge still writes rate-limit
metadata only.

The suite stood at 135 checks: 119 in WhipKit, 16 in the statusline bridge.

## M7 — Accounts with no plan quota · shipped

Whip assumed every user was on a Claude plan. Claude Code's own statusline
documentation says otherwise: `rate_limits` is present "for subscribers after
first API response" and never at all for a session billed through the Anthropic
API. Those users got a red *"No quota data yet — send one Claude message to
populate it"* on every surface, forever, advising an action that could not work.

The bridge now decides the question inside the live session, where it is
answerable, and records the answer as `quota_source` in the state file — either
an API billing variable in the environment, or the payload's own evidence that a
response has landed with no rate limits attached. `Reading` gained a `.noQuota`
case that ages out at the same 900 seconds as any other reading, because "this
account has no windows" is a fact about a running session and an hour-old
heartbeat proves nothing about now. A `none` write cannot overwrite a fresh
subscription reading: the guard survives being told nothing, but not being told
there is nothing to guard.

The struct itself did not gain a `quotaSource` field as the spec first sketched.
Encoding the distinction in `Reading` alone means no caller can hold a state
value and forget to ask.

**Measured:** S3 met where it was previously broken — the app no longer presents
"we cannot see" when the truth is "there is nothing to see", and the one wording
lives in `UsageSnapshot` so four surfaces cannot drift into three stories. S4
unchanged in behaviour and stronger in explanation: the decision was always
`.active` here, and the loop file now says why. S1 protected by the asymmetric
merge rule rather than by hoping the two cases never meet.

`docs/goals.md` gained the honest non-goal: Whip cannot govern API-billed usage.
A spend cap is the obvious substitute and was deliberately not built, because it
would rest the loop on a cost estimate that cannot know the rate being billed —
the very number the open question below is about.

The suite stands at 163 checks: 136 in WhipKit, 27 in the statusline bridge.
`scripts/render-ui.sh` now renders the widget too, so the surface that is
glanced at most and run least is no longer the one nobody looks at.

## Next

- Tag `v0.1.0` and make the repository public. The gates are green: 135 checks
  pass, the secret/PII scan is clean across tracked files and the full history,
  and `install.sh` completes on a machine signing for the first time.
- Decide whether the local cost estimate earns its place, or whether the app
  should show quota and loop state only. M2 through M6 were one long argument
  against showing numbers that look authoritative and are not; the cost figure
  is the last one left, it cannot know the plan being billed, and it undercounts
  whenever a model has no price set.
