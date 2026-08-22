# Architecture

Whip answers one question, continuously: **should the coding agent be working
right now, or resting?** Everything below serves that.

With Codex support enabled, that question is answered independently for Claude
and Codex. One provider reaching its threshold never rests the other.

## The flow

```
  Claude Code
      │  statusline JSON on stdin, every ~15s while a session is alive
      ▼
  scripts/whip-statusline.sh          ← bash, no state of its own
      │  projects exactly 5 numeric fields
      ▼
  ~/.claude/whip-rate-limits.json     ← the only quota input
      │
      ▼
  OfficialRateLimitState.read()       ← adds age; stale ≠ current
      │
      ▼
  LoopFileController.decide()         ← pure function, no I/O
      │
      ▼
  LoopFileController.write()          ← atomic, idempotent, symlink-aware
      │
      ▼
  ~/.claude/loop.md                   ← what every /loop tick reads
```

The opt-in Codex path is parallel:

```
  codex app-server --stdio
      │  account/rateLimits/read (JSONL)
      ▼
  CodexRateLimitRepository       ← raw response discarded after projection
      │  percentage, duration, reset, capturedAt only
      ▼
  CodexDecisionEngine
      │
      ▼
  codex-gate.json                ← no account, session, transcript or repo identity
      │
      ▼
  whip-codex-tick                ← external scheduler invokes; resting exits early
```

Provider state remains separate at the presentation boundary too. The popover
and Settings select one provider tab at a time, and WidgetKit exposes separate
Claude and Codex widget kinds. No surface invents a combined percentage or
quota state.

The transcript scanner sits beside this, not in it: it produces a *cost
estimate* and never influences the decision.

## Modules

| Module | Imports | Contains |
|---|---|---|
| `Sources/WhipKit` | Foundation only | Every decision, every parse, every file format. All of it testable without Xcode. |
| `Sources/Whip` | SwiftUI, AppKit | Menu bar, popover, settings. Renders state; decides nothing. |
| `Sources/WhipWidget` | WidgetKit | Reads a snapshot. Never scans anything itself. |

The boundary is enforced in CI by a grep for UI imports under `WhipKit`, not by
access control — see the rationale in `Package.swift`. `WhipKit` is compiled
twice: by SwiftPM for the tests, by Xcode into both app targets.

## Invariants

These are the rules the code is built around. Breaking one is a bug even if
nothing crashes.

**1. A number is never shown as current unless it was measured recently.**
Every reading carries `capturedAt`. Past `OfficialRateLimitState.maximumAge`
(15 minutes) it is reported as stale, with its age, and the UI falls back to the
local estimate. The bridge only runs while a Claude session is alive, so a
frozen file is the normal state between sessions — not an error, but not a
measurement either.

**2. Unknown means keep working.** Missing or stale telemetry yields the
*active* state, always. Resting on absence would deadlock the loop: nothing
running is exactly what makes the data stale, so a loop that stopped could never
learn it was allowed to start again.

**3. The loop file is maintained independently of everything else.** It is
written before the transcript scan and outside its failure path. A wrong
transcripts directory costs you the cost estimate, never the quota guard.

**4. Whip writes exactly one file outside its own container.** `~/.claude/loop.md`.
It never writes into a repository being worked on.

**5. A pre-existing loop file is never destroyed silently.** On first run, a
`loop.md` without the `Managed by Whip` marker triggers a prompt and is backed
up before Whip takes over.

**6. The resting file heals itself.** It tells Claude to ignore it once the
stated reset has passed, so a quit or crashed Whip cannot leave a loop resting
forever.

**7. Resting pauses the work, never the schedule.** The resting file's first
instruction is to keep the loop scheduled — create the recurring job if this is
the tick that starts it, set the next wake-up if the loop is self-pacing, and
never cancel it over quota. A rest that drops the schedule is a stop, and the
loop would not return when the window did.

## Concurrency

`UsageStore` is `@MainActor` and owns published state and a 15-second poll.
Refreshes are **single-flighted with a generation token**: a refresh that
started before a toggle cannot resume afterwards and publish the pre-toggle
decision. The transcript scan runs on a detached task; the decision and the
write do not.

## State ownership

| State | Written by | Read by |
|---|---|---|
| `~/.claude/whip-rate-limits.json` | the bash bridge | `OfficialRateLimitState` |
| — its `quota_source` | the bash bridge | `OfficialRateLimitState.Reading.noQuota` |
| `~/.claude/loop.md` | `LoopFileController` | Claude Code |
| `usage-snapshot.json` | `SnapshotStore` (app) | the widget |
| `UserDefaults` | `MonitorSettings`, `UsageStore` | both |

One-way flows throughout. Nothing reads what it writes except to skip a no-op.

## Deliberate non-choices

**No scheduler.** Whip does not start Claude or run loops. It changes what a
tick reads, and ticks are Claude Code's business.

**No task queue.** An earlier design shipped a shell script into every project
to poll GitHub and rank issues. A script can rank by issue number and nothing
else — it cannot see that a milestone is half-finished or that an issue is
blocked on a decision only the user can make. That judgement belongs to the
model reading the loop file, so the ranking lives in `templates/loop-active.md`
as prose.

**No per-project state.** The repository being worked on is the one the user
started `/loop` in. Claude Code resolves `<cwd>/.claude/loop.md` before the
global file, which doubles as the per-repository escape hatch.

**No Whip network client.** The Claude path is fully local. The opt-in Codex
integration launches the authenticated Codex app-server to request its own quota;
Whip does not read credentials or open a socket itself. There are still no
update, analytics, or crash-report requests.

**No App Group by default.** The widget needs one to read the app's data, but
reaching into `~/Library/Group Containers` trips a macOS TCC prompt on every
build whose signature changed. Off by default; see
[configuration](configuration.md).

## Verification

| Layer | How |
|---|---|
| Domain (`WhipKit`) | `swift run WhipKitTests` — no Xcode required |
| Bash bridge | `scripts/test-statusline.sh` — every input shape must exit 0 |
| Module boundary | CI greps `Sources/WhipKit` for UI imports |
| App + widget | CI builds with `xcodebuild`, then asserts the bundle contains the templates, `LSUIElement`, an icon, and a widget with a WidgetKit extension point |
| Brand assets | CI regenerates the icon and fails if it differs from the committed set |
