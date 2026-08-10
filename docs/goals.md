# What success looks like for Whip

Whip exists to answer one question without being asked: **should Claude Code be
working right now, or resting?** Everything else in the app serves that.

## Measurable criteria

**S1 — The loop stops before the quota is gone.**
When the official 5-hour figure reaches 85%, `~/.claude/loop.md` holds the
resting text before the next loop tick fires. No tick spends tokens discovering
that there are none left.

**S2 — The loop restarts by itself.**
Once the window resets, the next refresh restores the working text with no user
action. A returning user finds work already resumed, not a paused loop waiting
for a click.

**S3 — A displayed number is a true number.**
No figure is presented as current unless it was measured within the last 15
minutes **and the window it measured is still running**. When it was not, the
app says how old it is, or what it is waiting for. Being silent about staleness
is a failure even if the number happens to still be right, and a figure whose
window has ended is not stale — it is finished, and belongs off the screen.

**S4 — Unknown never blocks work.**
Genuinely unknown telemetry results in the working state, always. A monitor that
stops the loop when it cannot see is worse than no monitor, because nothing
running is exactly what makes it blind.

An old reading is not automatically unknown. Usage only rises within a window,
so a reading taken inside the window still running is a **lower bound** on now,
not a guess: it keeps the loop resting until the window it named is over. The
rest is bounded by that instant and any message re-measures it. What must never
happen is a rest with no expiry attached.

**S5 — Nothing leaves the machine.**
No network calls. Transcripts are read locally and never copied, summarised or
transmitted. The statusline bridge writes rate-limit metadata only — never
prompts or transcript content.

**S6 — A project repository stays clean.**
Whip writes exactly one file, in the user's home directory. It never adds
scripts, lock files or state files to a repository being worked on.

**S7 — The instructions are worth following.**
The working state directs Claude at unfinished local work, unmet `goals.md`
criteria, the current milestone, then open issues — in that order — and says to
skip anything needing a decision from the user rather than guess.

## Non-goals

- **Not an accurate billing tool.** The cost figure is an estimate from
  transcripts against a locally editable price table. Anyone who needs real
  numbers should read their invoice.
- **Not a governor of API-billed usage.** Claude Code publishes quota windows
  only for plan accounts. On an API key, Bedrock or Vertex there is no window to
  guard, so S1 and S2 are unmeasurable and Whip does not pretend otherwise: it
  says there is no plan quota and leaves the loop working. A spend cap is the
  obvious substitute and is deliberately not built, because it would rest the
  loop on the local cost estimate — a number that cannot know the rate being
  billed.
- **Not a scheduler.** Whip does not start Claude, run loops, or decide when a
  tick happens. It changes what the tick reads.
- **Not a task queue.** It does not poll GitHub, rank issues, or track work.
  That judgement belongs to the model reading the loop file, which can weigh a
  half-finished milestone against an issue number.
- **Not multi-machine.** State is local. There is no sync, account or server.
- **Not App Store software** as it stands: it deliberately runs unsandboxed so
  it can read `~/.claude/projects` and write `~/.claude/loop.md`.
