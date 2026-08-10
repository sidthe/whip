# T3 — One global loop file, two states

Tier: **T3**. Removes a subsystem, changes the persisted settings shape again,
and changes the snapshot the widget decodes. Supersedes
[T3-multi-project-automation](T3-multi-project-automation.md), which is kept for
the record of what was tried.

## Problem

The previous design put a shell script in every automation project. The script
polled GitHub, inspected the working tree, published a state file, and the app
tracked a list of projects so it could maintain each one's `.claude/loop.md`
and lock file.

That was more machinery than the job needs, and it was wrong in two ways.

**It put project-shaped files in project repositories.** A repo destined to be
open-sourced ended up carrying a `work_manager.sh` referencing an app nobody
else has, plus `.gitignore` entries for two runtime files that mean nothing
outside this setup. The automation is a property of the machine, not of the
codebase.

**It decided what to work on in bash.** `gh issue list` in a shell script can
rank issues by number, and nothing else. It cannot tell that an issue is
blocked on a decision only the user can make, that a milestone in
`MILESTONES.md` is half-finished, or that a criterion in `SUCCESS.md` is
unmet. Those are the things actually worth picking up, and reading them is
Claude's job, not a script's.

The user selects the repository by starting `/loop` in it. That makes the
per-project list redundant: the loop already knows where it is.

## Concept

**Whip maintains exactly one file: `~/.claude/loop.md`.** Claude Code resolves
a loop file as `<cwd>/.claude/loop.md` first, falling back to
`~/.claude/loop.md`. With no project-level file anywhere, the global one
applies to every repository, and a repository that genuinely needs different
behaviour overrides it completely by having its own — a single, explainable
rule.

**Two states, and nothing in between.**

- **Active** — there is quota. Work the backlog: unfinished local work first,
  then the gap between `SUCCESS.md` and reality, then `MILESTONES.md`, then
  open issues. Skip anything that needs a decision from the user, and say what
  was skipped.
- **Resting** — there is no quota. Stop immediately, call no tools, say when it
  returns.

**The state is chosen from the real reset instant, not a guess.** The
statusline bridge already captures Claude Code's own 5-hour and weekly figures
including exact reset times. Active below the threshold, resting at or above it
until the reset passes.

**Rejected — keeping a cheap shell gate.** Without a script, every active tick
costs a turn of inference to work out what to do. That is the point of the
trade: the expensive case is the one where there is quota to spend, and the
resting state makes the cheap case genuinely cheap, because the file tells
Claude to stop before it calls anything.

**Rejected — Whip owning only a marked block of the global file.** The two
states contradict each other; standing instructions above a "rest now" block
would tell Claude to work in the same breath. Whip owns the whole file, which
is honest about it being generated. Per-repository customisation is the
override, not an edit.

**Rejected — keeping `.rate_limit_lock`.** Nothing reads it once the script is
gone. The menu-bar toggle now forces the resting state directly, which is the
same control with one fewer moving part.

## Spec

### The loop file

- Path: `~/.claude/loop.md`, written atomically, only when the content changes.
- Content comes from `templates/loop-active.md` or `templates/loop-resting.md`,
  shipped as bundle resources — the only copies.
- The resting file states the reset time, so the text itself says when work can
  resume.
- A header marks the file as generated and names Whip.

### State selection

In order:

1. **Forced rest** — the menu-bar toggle is off. Always resting.
2. **Quota** — resting when the official 5-hour percentage is at or above
   `pauseThreshold` (85) and its reset is still ahead; likewise for the weekly
   percentage at 95. Otherwise active.
3. **No telemetry** — active. Absent or stale data means unknown, and unknown
   must not stop work, or the loop deadlocks the moment nothing is running.

### Settings

The automation-projects section is removed. In its place, a **Loop control**
section showing: the managed file path, the current state with the reason
(`Quota at 91%, resting until 02:30`), a **Write now** action, and a control to
stop managing the file. Claude projects path stays.

`MonitorSettings` drops `projectPaths` and gains `managesLoopFile: Bool`.
Decoding tolerates both the `projectPath` string and the `projectPaths` array
from earlier versions, ignoring them.

### Snapshot

`QueueStatus` and `ProjectQueueState` are removed. `UsageSnapshot` gains
`loopState: LoopState` (`active`, `resting`, `unmanaged`) and `loopStateReason:
String`. `loopEnabled` remains, meaning "not forced to rest", so the menu-bar
icon keeps its meaning.

### Removed

`Sources/App/CircuitBreaker.swift`, `templates/work_manager.sh`,
`templates/loop.md`, the queue-state reader, and every reference to
`.rate_limit_lock` and `.whip_queue_state.json`.

## Acceptance criteria

- With quota below the threshold, `~/.claude/loop.md` holds the active text.
- At or above it with the reset ahead, it holds the resting text naming that
  reset time.
- After the reset passes, the next refresh restores the active text.
- Turning the menu-bar toggle off writes the resting text regardless of quota;
  turning it on restores the correct state for the current quota.
- Absent or stale telemetry yields the active text.
- Unchanged content is not rewritten, so the file's mtime is stable across
  refreshes.
- Turning off "manage the loop file" leaves the existing file untouched and
  stops further writes.
- No project repository contains `work_manager.sh`, `.whip_queue_state.json` or
  `.rate_limit_lock`.

## Risks / open questions

- A repository with its own `.claude/loop.md` silently ignores the global file.
  This is the intended override, but it is invisible from Whip — the app cannot
  know which repo a loop is running in.
- An active tick costs inference before it can conclude there is nothing to do.
  Accepted: the resting state covers the case that matters.
- Whip rewrites a file in the user's home directory on a 15-second refresh. It
  is idempotent and skips no-op writes, but it is still a managed file.
- No `xcodebuild` in this environment: verification is `swiftc -typecheck`
  against the macOS 13 SDK plus direct inspection of the written file. A real
  build in Xcode is still required.
