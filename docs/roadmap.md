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

## M8 — What an expired window means · shipped

Two defects sat either side of one confusion: an elapsed reset instant does not
make a reading old, and an old reading is not automatically wrong. Both were
reproduced against the real engine before anything was changed.

The loop resumed 15 minutes after Claude went quiet, with the window still
spent. Whip rested at 100%, Claude stopped, nothing refreshed the state file,
the reading aged out, and "unknown means work" did the rest — S1 defeated by its
own guard going blind. The fix is not a longer freshness limit but a different
question: usage only rises within a window, so a reading taken inside the window
still running is a lower bound on now, not a guess. 100% twenty minutes ago
cannot have become 40%. The rest now holds until the instant the reading itself
names, and `decide` takes the whole `Reading` rather than a state value plus
flags — a caller that holds a percentage should not be able to forget to ask
which window it belongs to, which is precisely how this happened.

The other direction: a capture seconds old, describing a window that ended an
hour earlier, displayed as a confident "100%". M6 had already half-seen this and
hid the reset instant while keeping the percentage, on the grounds that the reset
was the untrustworthy part. That was half right. They arrive together and
describe the same finished window; trusting one and not the other is what left
the menu bar reading 100% for a window that was over. Both are withheld now, and
the surfaces say what they are waiting for.

**Measured:** S1 met where it was previously defeated — a rest survives the
silence that follows it, and its expiry is the window's, not a timeout's. S3 met
more strictly: a figure now has to be recent *and* describe a live window, which
is what "current" meant all along. S4 rewritten rather than broken — genuinely
unknown still works, and `goals.md` now states why a stale reading inside its own
window is not unknown. S2 unchanged: the hold releases itself at the reset
instant with no user action, verified by test.

One user-visible loss, taken deliberately: while resting on a held reading there
is no percentage on screen at all. The alternative was two differently-meaning
numbers in the same slot, distinguished by a caption — the mistake M4 spent a
milestone undoing. The resume time is the actionable figure and it is shown.

The suite stands at 186 checks: 159 in WhipKit, 27 in the statusline bridge.

## M9 — Two windows, one glance · shipped

The popover's ring showed the 5-hour window and ignored the week, which was
already captured, already rested the loop at its own threshold, and already had
a row. The case that mattered was the one the rows are read past: a comfortable
5-hour figure beside a week nearly gone, with the ring saying "plenty".

It shipped as two concentric rings and was revised within the hour, on sight, to
two dials side by side. The popover had the room, and side by side lets each
dial print its own figure in its own middle; nested, only the outer one could,
so the inner arc had to be read against a number that was not its own — the very
confusion the feature exists to remove. The two quota rows went with the change,
since each figure is now inside its dial. Either way the weekly tint
deliberately does not follow `loopState`: a loop resting because the 5-hour
window is spent must not paint the week red while the week is barely touched.

The lesson is the cheap one: the first version was specified from a description
and the second from a screenshot, and only the screenshot settled it.

Two Settings defects went with it. The window opened behind whatever was in
front, because an accessory app is not activated by opening a window; it now
activates and orders itself forward from inside the window's own lifecycle,
since there are two open paths and only one of them is ours. And the view pinned
itself to 600pt while its content measures 632, so it scrolled by exactly the
32pt it was short, clipping the last footer line. Unpinned, the scene sizes the
window to whatever the current state needs.

**Measured:** no criterion moves — this is presentation, not decision. S3 holds:
the weekly arc is drawn from the weekly figure or not at all, never from the
5-hour one standing in. The suite stands at 189 checks: 162 in WhipKit, 27 in
the bridge.

Honestly recorded: the front-ordering fix is verified at the mechanism level —
the view, hosted in a real window ordered in behind an active TextEdit, takes
key and activates its app — but *not* end to end through the shipping app's
menu-bar path. Screen capture is unavailable in the environment it was built in,
and driving the status item over the accessibility API proved unreliable enough
to terminate the app twice. It wants one look on a real desktop.

## Next

**Done since this list was written:** the repository is public, `v0.1.0` is
tagged at the commit its changelog entry actually describes, and `v0.2.0`
releases everything after it. GitHub secret scanning and push protection are on
as a fourth layer under the project's own gate, and private vulnerability
reporting is enabled so `SECURITY.md` points somewhere real.

The audit that preceded publication found one leak, and it was in an image: the
committed Settings screenshot carried the account's short username in an
absolute path. Nothing in the text of any commit, and nothing in the history.
The lesson is that a scanner reads files, and a screenshot is a file it cannot
read.

- Decide whether the local cost estimate earns its place, or whether the app
  should show quota and loop state only. M2 through M6 were one long argument
  against showing numbers that look authoritative and are not; the cost figure
  is the last one left, it cannot know the plan being billed, and it undercounts
  whenever a model has no price set.
