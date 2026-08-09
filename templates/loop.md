# Autonomous work loop

Run `./work_manager.sh` and branch on the `STATUS:` line. Do nothing else
first — no exploring, no `gh` calls, no reading files. The script is the only
thing that decides whether this tick costs anything.

Whip maintains the guard block at the bottom of this file and rewrites it as
your quota moves. Everything above that block is yours; edit it freely.

## STATUS: RATE_LIMITED

Whip's Autonomous Loop switch is off, or it paused the queue until a known
reset. Say the `resumes_in` value and **stop**. Do not call any tool.

## STATUS: BUDGET_EXHAUSTED

A usage window is spent. Say which one and when it resets, then **stop**. Do
not call any tool.

If this loop is self-pacing (started as a bare `/loop` with no interval), set
the next wake-up from the reset time rather than ticking blindly — there is
nothing to learn from waking every fifteen minutes into a window that resets in
four hours.

## STATUS: IDLE

Say "nothing to pick up" and the `note`, then **stop**. No tools.

## STATUS: LOCAL_WORK_PENDING

Unfinished work takes priority over the issue queue — always finish what is
already started before beginning something new.

1. Read the changed files and `git diff` to work out what was in progress.
2. If a spec in `docs/specs/` matches it, that spec is the definition of done —
   work to its acceptance criteria, not to your own reading of the diff.
3. Finish it, run the project's build and tests, and commit.

If the tree holds something you cannot identify or safely finish — a stray
file, a half-applied experiment, a conflict — **do not guess and do not delete
it.** Say what you found and stop. An unexplained diff is for a human.

## STATUS: GITHUB_ISSUE_AVAILABLE

One issue per tick. Never start a second.

1. `gh issue view <number>` for the full body and comments.
2. **Claim it first:** `gh issue edit <number> --add-label "agent:wip"`
   (create the label once with `gh label create agent:wip` if missing).
   Without the claim, a crash mid-issue means the next tick starts it again.
3. Classify the tier. Anything above a trivial change gets a written spec in
   `docs/specs/` before code — Problem, Concept including rejected approaches,
   Spec, Acceptance criteria, Risks. Unattended is when this matters most,
   because nobody is watching the reasoning.
4. Implement, build, and test.
5. If it touches a UI, verify it in a real browser or a real build — console
   captured, screenshot looked at. "It compiles" is not verification.
6. Commit referencing the issue (`… (#<number>)`).
7. Release the claim: `gh issue edit <number> --remove-label "agent:wip"`.

## Hard rules for unattended work

- **Never bypass a secret-scan gate.** No `--no-verify`, no `SKIP=`, no editing
  a file to dodge a pattern. A finding blocks the tick; fix it or mark the
  issue blocked.
- **Never push to the default branch, and never open or merge a PR
  unattended.** Commit locally and stop. Pushing is a human decision.
- **Never force-push, rewrite history, or `git clean` away work you did not
  create this tick.**
- **Do not touch credentials or local data directories.**

## Circuit breaker

If the same work fails twice — tests you cannot fix, an unreachable endpoint, a
build that will not go green — **stop retrying.** Retrying is what turns an
unattended loop into a budget fire.

```
gh issue edit <number> --add-label "agent:blocked" --remove-label "agent:wip"
gh issue comment <number> --body "Stopped after two attempts: <what failed, precisely>"
```

Then end the tick. The script skips that issue from now on.

Do not write `.rate_limit_lock` yourself — that file is Whip's, and Whip sets
it from the real reset time. Writing a guessed timestamp into it silently
overrides the app.

If the harness itself misbehaves — the script errors, or the same status
repeats with no progress across several ticks — say so plainly and stop looping.

## Reporting

End every tick with one or two lines: the status, what you did, what is left.
Never claim something was verified that was not. If a step was skipped, say
which and why.
