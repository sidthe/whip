# T1 — Resting pauses the work, never the schedule

## Problem

`templates/loop-resting.md` currently opens with:

> There is no quota left to spend. **Stop this tick immediately.**
>
> Do not call any tool. Do not read files, run commands, check git, poll GitHub,
> or start any work.

"Do not call any tool" is true of the *work*, but it also forbids the one call
that keeps the loop existing. Claude Code's `/loop <interval>` skill does two
things when a loop is started: it creates the recurring cron job, **and it runs
the first tick immediately, in the same turn**. If the resting file is in place
when the loop is started, that first tick reads "stop immediately, call no
tool", ends the turn — and the `CronCreate` call never happens.

Observed, verbatim, from a user session after a `/loop 10m`:

```
No scheduled jobs.

The /loop 10m you started earlier didn't leave a cron behind — it hit the
quota-rest branch in loop.md and stopped that tick without scheduling
anything, so there's nothing recurring.
```

The failure is silent and permanent in the direction that matters: the loop
looks like it started, rests correctly, and then never comes back when the quota
does, because nothing is left to wake it. Whip's whole promise — "rest the loop,
don't burn the window" — turns into "kill the loop" whenever the user happens to
start it while spent. That is the worst possible time for it to fail, since a
spent window is exactly when someone reaches for an unattended loop.

The dynamic-pacing paragraph lower in the same file already contradicts the
blanket ban: it tells a self-paced loop to "set the next wake-up from that reset
time", which is a `ScheduleWakeup` call. The file asks for a tool call it has
already forbidden, and the ban is the instruction that wins, being first and
bolder.

## Concept

Separate the two things the file was conflating: **spending quota on work**, and
**staying scheduled**. Only the first is what a rest is for. Scheduling calls
(`CronCreate`, `ScheduleWakeup`) cost no quota worth counting and are what makes
the pause a pause rather than a stop.

So the resting template states the schedule obligation *before* the stop
instruction, not after it. Order is the mechanism here: the previous file's stop
instruction was read and obeyed before the reader ever reached the dynamic-mode
paragraph. Putting "keep the loop alive" first, with the ban rewritten to name
what it actually bans, removes the contradiction rather than adding a second
sentence hoping to outweigh the first.

The rest of the file — one-line reply, the self-healing "if the reset already
passed, ignore this file" clause — is unchanged and still correct.

### Rejected

- **Fix it in `LoopFileController`.** There is nothing to fix in Swift; the
  decision logic is right and well tested. The defect is entirely in the prose
  contract, so the prose is what changes.
- **Drop "do not call any tool" entirely.** It is doing real work: without it a
  resting tick drifts into `git status`, `gh issue list`, and a "small" fix. The
  ban stays; it just names work rather than tools.
- **Have Whip create the cron itself.** Whip would have to know the session, the
  interval and the loop skill's internals, and would fight the user's own
  `/loop` invocation. Whip owns one file. That boundary is why it is small enough
  to trust.
- **Ask the user to start loops only while quota is available.** A workaround
  dressed as a rule, for the exact case the product exists to handle.

## Spec

`templates/loop-resting.md` is rewritten to this shape (exact prose in the
implementation):

1. **Title and one-line state.** "Loop resting — no quota", followed by the fact
   that there is no quota to spend and that this is a pause, not a stop.

2. **"Keep the loop scheduled" section, first.** Three instructions:
   - If this tick is the one setting the loop up — a `/loop` just started —
     **create the recurring schedule anyway**, before ending the tick.
     Scheduling is not work and costs no quota; a loop that was never scheduled
     does not come back when the quota does.
   - If the loop is self-pacing (bare `/loop`), schedule the next wake-up from
     the reset time in the header rather than ticking blindly into a window that
     resets hours from now.
   - **Never cancel, delete or stop the loop because of quota.** Only the user
     ends a loop. Resting is a state the loop is in, not a reason to end it.

3. **"Then do nothing else" section.** The existing ban, rescoped: no reading
   files, running commands, checking git, polling GitHub, or starting any work,
   and no smaller version of the work instead. Explicitly excepts the scheduling
   call above.

4. **Reply and reset clause**, unchanged in substance: one line saying the loop
   is resting until the stated reset, then end the tick; and the self-healing
   "if the stated reset has already passed, ignore this file and work normally".

No Swift changes. `LoopFileController.template(for:)` already loads this file by
name and the header is written above it untouched.

### Tests

`Tests/main.swift`, in the existing "state transitions" and "forced rest"
blocks, which currently assert on `"Stop this tick immediately"`:

- The resting body tells the tick to keep the loop scheduled
  (`contains("Keep the loop scheduled")`).
- The resting body forbids cancelling the loop over quota
  (`contains("Never cancel")`).
- The resting body still stops the work (a phrase from the rewritten ban).
- The existing self-heal and "no active body" assertions stay.

The assertions on the removed literal `"Stop this tick immediately"` are updated
rather than deleted — the intent they encode is still required, only its wording
moves.

## Acceptance criteria

- [ ] Starting `/loop 10m` while Whip is resting leaves a cron job behind;
      `/cron list` shows it.
- [ ] `templates/loop-resting.md` states the scheduling obligation before any
      stop instruction.
- [ ] The file contains no unqualified "do not call any tool".
- [ ] The file tells the reader never to cancel or delete the loop because of
      quota.
- [ ] The self-healing past-reset clause survives verbatim in substance.
- [ ] `make test` passes, with the resting-body assertions updated to the new
      wording and a new one covering the scheduling obligation.

## Risks / open questions

- The rewrite trades a very blunt instruction for a scoped one, and a scoped ban
  is easier to rationalise around ("checking `git status` isn't really work").
  Mitigated by keeping the enumeration of forbidden actions concrete and by
  leaving it in its own section with a hard heading.
- The exact tool names (`CronCreate`, `ScheduleWakeup`) belong to Claude Code and
  could be renamed. The file names them as examples alongside the plain-language
  obligation, so it degrades to still-correct prose if they change.
- Whip cannot verify from the outside that the loop stayed scheduled — it owns a
  file, not the scheduler. The acceptance criterion is checked by hand.
