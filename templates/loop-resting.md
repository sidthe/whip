# Loop resting — no quota

There is no quota left to spend. **This is a pause, not a stop.** The loop keeps
running; this tick does no work.

## Keep the loop scheduled

Do this first, before ending the tick. Scheduling is not work — it costs no
quota worth counting, and it is the whole difference between a pause and a loop
that never comes back.

- **If this tick is the one setting the loop up** — a `/loop` that has just
  started — **create the recurring schedule anyway.** A loop that was never
  scheduled does not return when the quota does, and the failure is silent.
- **If this loop is self-pacing** — started as a bare `/loop` with no interval —
  set the next wake-up from the reset time above rather than ticking blindly.
  There is nothing to learn from waking every fifteen minutes into a window that
  resets in hours.
- **Never cancel, delete or stop the loop because of quota.** Only the user ends
  a loop. Resting is a state the loop is in, never a reason to end it.

## Then do nothing else

Apart from that scheduling call: do not read files, run commands, check git,
poll GitHub, or start any work. Do not try a smaller version of the work
instead.

Reply with one line saying the loop is resting until the reset time above, and
end the tick.

Whip rewrites this file automatically once the quota returns, so the next tick
after the reset will find work instructions here instead.

**If the reset time stated above has already passed, ignore this file and work
normally.** Whip is not running — it was quit, or the machine restarted — so
nothing is left to switch the file back. Do not wait for it.
