# T3 — One harness, many automation projects

Tier: **T3**. It changes the persisted settings shape, changes the snapshot
shape the widget decodes, and removes four of the five places the harness is
currently defined. Cross-cutting and awkward to reverse once settings have been
migrated.

## Problem

### One harness, written five times

The queue harness exists in five places, and they disagree:

| Copy | Read by | Notes |
|---|---|---|
| `templates/work_manager.sh` | nothing | 49 lines; the README tells the user to copy it |
| `UsageStore.workManager` | the installer | 15 lines, different logic |
| `templates/loop.md` | nothing | 13 lines |
| `UsageStore.loopInstructions` | the installer | 5 lines, different wording |
| `LoopFileManager.activeGuard` / `pausedGuard` | the loop-file sync | a third phrasing of the same rules |

The `templates/` directory is dead weight: "Install Whip harness" writes the
embedded strings, so the files the README points at are never read. A user who
follows the README and a user who clicks the button get different harnesses.

Two more copies live in the consuming project (`orchard`), written against a
different contract again — `scripts/work-manager.sh` rather than the
`./work_manager.sh` the guard block names, so the guard points at a file that
does not exist.

### The harness itself is wrong in three ways

- `git diff-index --quiet HEAD --` ignores untracked files, so a feature that
  is entirely new files reads as a clean tree and the loop starts something
  else on top of it.
- `gh issue list --limit 1` takes the newest issue and re-picks it on every
  tick, so one issue that cannot be closed starves the queue forever.
- `date -v+1H +%s > .rate_limit_lock` guesses an hour. The real reset instant
  is already known — Claude Code publishes it through the statusline bridge,
  which is the whole reason this app exists.

### One project at a time

`MonitorSettings.projectPath` is a single string. Anyone with more than one
repo must re-point the app to switch, which silently moves the circuit breaker
off the project it was guarding — the lock file stays behind in the old project
and nothing is watching the new one.

## Concept

**One definition, loaded not duplicated.** `templates/work_manager.sh` and
`templates/loop.md` become the only copies and ship as bundle resources. The
installer copies them out of `Bundle.main`. The embedded string constants are
deleted. What the README describes and what the button installs are then the
same bytes by construction, not by discipline.

The one thing that stays in Swift is the guard block, because it is genuinely
dynamic: the app rewrites it between active and paused as the quota crosses the
threshold. It is generated content, not a second copy of the instructions — so
it stays short and delegates to the script rather than restating the rules.

**The lock file stays the authority.** The earlier objection to
`.rate_limit_lock` — that a rate-limited Claude cannot write its own lock — does
not apply here, because *Whip* writes it, from outside the session. That is the
correct design and it is kept. The script reads the lock first, before anything
else, so the menu-bar toggle is obeyed immediately and unconditionally. The
statusline JSON is then a second, finer signal: it carries exact percentages
and reset instants, and lets the script stop before a window is spent rather
than after.

**Projects become a list.** `projectPaths: [String]`. Every operation that took
the single path now maps over the list: the breaker locks and unlocks all of
them, the loop-file sync maintains each project's `.claude/loop.md`, and the
queue view aggregates. Migration reads the old `projectPath` key and seeds the
array, so an existing install keeps working with no user action.

**Rejected — a "current project" selector.** It reintroduces the bug: whichever
project is not selected is unguarded, and the user cannot tell which one the
menu-bar percentage refers to. Guarding all of them is the only honest reading
of a global quota, which is what the 5-hour window is.

**Rejected — generating the Swift constants from the templates at build time.**
A build phase that stringifies a shell script is a third artifact to keep
correct, and it fails silently when the phase is skipped. Bundle resources are
the platform's answer to this.

## Spec

### Settings

```swift
var projectPaths: [String]   // was: var projectPath: String
```

- Decoding tolerates the old key: if `projectPaths` is absent and `projectPath`
  is present and non-empty, the array is seeded with it.
- Paths are deduplicated and empty entries dropped on save.

### Circuit breaker

- `isLoopEnabled()` is true when **no** configured project holds an unexpired
  lock. An expired lock is removed and does not count.
- `setLoopEnabled(false)` writes `.rate_limit_lock` into every project,
  containing the reset timestamp; `true` removes it from every project.
- Per-project state is exposed so Settings can show which projects are paused.
- A project path that no longer exists is reported, not silently skipped — a
  breaker that cannot write its lock must not look armed.

### Loop file

- `LoopFileManager.synchronize` runs for every configured project.
- Only the text between `<!-- WHIP-LOOP-GUARD:BEGIN -->` and `:END` is
  replaced; everything else is preserved byte-for-byte.
- The guard names `./work_manager.sh`, matching what the installer writes.
- Above 85% official 5-hour usage, and before the reset, the paused guard is
  written; otherwise the active guard.

### Harness script contract

`work_manager.sh` prints `STATUS: <status>` then `key: value` detail lines,
always exits 0, and publishes `.whip_queue_state.json` as
`{status, updated_at, detail}` on every run. Statuses, in test order:

| Status | Condition |
|---|---|
| `RATE_LIMITED` | `.rate_limit_lock` exists and its timestamp is in the future. Whip's toggle, and the reset instant it wrote. |
| `BUDGET_EXHAUSTED` | Statusline telemetry, fresher than 15 minutes, shows a window at or above its threshold with the reset still ahead. |
| `LOCAL_WORK_PENDING` | `git status --porcelain` is non-empty — untracked files included. |
| `GITHUB_ISSUE_AVAILABLE` | An open issue exists that is not skipped by label or number. Oldest first. |
| `IDLE` | Nothing to do, including `gh` missing or logged out. |

`BUDGET_EXHAUSTED` is added to `QueueStatus`; the existing `BACKOFF` case is
retained for decoding older state files.

Configurable by environment: `BUDGET_5H_PCT` (90), `BUDGET_7D_PCT` (95),
`RATE_LIMIT_STALE_SECS` (900), `SKIP_LABELS`
(`agent:blocked,agent:wip,tracking`), `SKIP_ISSUES`, `RATE_LIMIT_FILE`.

Stale telemetry means *unknown*, never *limited*: the statusline only runs while
a session is alive, so treating staleness as exhaustion would deadlock the loop
— nothing running is exactly what makes it stale.

### Snapshot

`UsageSnapshot` gains `projects: [ProjectQueueState]`, each carrying path,
status, `updatedAt` and whether that project is locked. `queueStatus` and
`queueUpdatedAt` remain as the aggregate the widget shows, so an older widget
build keeps decoding. Aggregate status is the most urgent across projects,
ordered: `GITHUB_ISSUE_AVAILABLE` > `LOCAL_WORK_PENDING` > `BUDGET_EXHAUSTED` >
`RATE_LIMITED` > `BACKOFF` > `IDLE` > `NOT_CONFIGURED`.

### Settings UI

The **Local data** section is split. Automation projects become their own
section: a list, each row showing the project's folder name, its queue status,
whether it is paused, and whether the harness is installed. Per row: install or
update the harness, reveal in Finder, remove. One "Add project…" control.

Rows show the folder name, with the full path as a tooltip — a column of long
absolute paths is unreadable.

## Acceptance criteria

- `templates/` contains the only copies of the harness; no shell or loop-file
  text remains embedded in Swift except the generated guard block.
- Clicking "Install harness" and following the README produce identical files.
- An install with the old `projectPath` key set migrates to `projectPaths` with
  that one entry, and keeps working without user action.
- Adding two projects, then toggling Autonomous Loop off, writes
  `.rate_limit_lock` in both; toggling on removes both.
- With a lock present, `work_manager.sh` reports `RATE_LIMITED` and does not
  call `gh`.
- With a single untracked file, it reports `LOCAL_WORK_PENDING`.
- With a clean tree it picks the lowest-numbered eligible issue and never one
  labelled `agent:wip`, `agent:blocked` or `tracking`.
- Every run leaves a `.whip_queue_state.json` whose status matches stdout.
- Stale or absent telemetry never yields `BUDGET_EXHAUSTED`.
- Removing a project from the list stops Whip maintaining its loop file.

## Risks / open questions

- Renaming the App Group orphans the existing widget container; the widget
  falls back to Application Support until the group is re-registered.
- Whip pauses at 85% while the script's own threshold is 90%. The lock is
  checked first, so the app wins; the script's threshold only matters when the
  app is not running.
- The guard block is rewritten on a 15-second refresh. It is idempotent and
  skips the write when nothing changed, but a project's `loop.md` is
  nonetheless a file the app edits under the user.
- No `xcodebuild` is available in this environment, so changes are verified by
  `swiftc -parse` and by running the shell harness directly — not by a real
  build. A full build in Xcode is still required before release.
