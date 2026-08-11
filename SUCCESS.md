# What success means for Whip

Whip decides when a coding agent works and when it rests. Everything below is
measured against that one sentence.

This is a living document. It is the yardstick every milestone in
[`MILESTONES.md`](MILESTONES.md) is measured against, not a record of what has
been built.

## The outcomes that matter

**1. The loop stops before the quota does.**
A user leaves Claude Code looping and never finds a window spent that they
wanted for themselves, and never finds the agent awake and thrashing against a
wall it has already hit. Measured by: the loop file is in the resting state
before the window is exhausted, and returns to working without intervention once
it refills.

**2. Whip is never the reason work stopped when it should not have.**
Resting is the dangerous direction: an agent told to rest does nothing at all.
Unknown quota must therefore count as available, and a rest must be bounded by
the window that caused it. Measured by: no state in which Whip rests the loop
indefinitely on data it cannot confirm.

**3. It answers "where am I?" in one glance.**
Both windows, their percentages, their horizons, and the loop's current state,
readable without opening anything and without arithmetic. Measured by: a user
can tell whether to start a long session from the menu bar alone.

**4. It never states something it does not know.**
No invented reset times, no local estimate dressed as an official reading, no
percentage from an hour ago presented as current, no red warning for an account
that is simply billed differently. Measured by: every figure on screen is
traceable to a real reading, and anything stale says so.

**5. It fits the user's working style, not ours.**
The thresholds, the file, and whether Whip manages anything at all are the
user's decisions. Measured by: no hard-coded policy that a reasonable user would
want to change and cannot.

**6. Nothing leaves the machine.**
No network calls, no telemetry, no account identifiers in screenshots or logs.
Measured by: the app makes zero outbound connections, and the secret/PII gate
passes on every commit.

**7. Someone else can run it and contribute to it.**
Measured by: a clean clone builds and installs from a documented command, the
README shows what the app actually looks like, and the test suite runs without
Xcode.

## Non-goals

- **Not a cost tracker.** The cost estimate is a local convenience and must
  never influence the loop.
- **Not a scheduler or task runner.** Whip decides *whether* the agent may work,
  never *what* it works on. The loop file's body is the user's.
- **Not multi-agent or multi-machine.** One machine, one user, one global loop
  file.
- **Not a Claude Code replacement or wrapper.** Whip observes what Claude Code
  reports; it never proxies, patches or drives it.
- **Not cross-platform.** macOS menu-bar app, deliberately.
- **Not per-project configuration.** Which repository a loop runs in is decided
  by where the user starts it.
