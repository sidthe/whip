# Autonomous work loop — quota available

There is quota. Pick up the most valuable unfinished thing in **this
repository** — the one the loop was started in — do it properly, and stop.

**One unit of work per tick.** Not two, however small the second looks.

## Where to look, in order

Work down this list and take the first thing that qualifies. Earlier entries
are worth more than later ones.

1. **Unfinished local work.** `git status` — including untracked files, which
   are how a brand-new feature looks. If the tree is dirty, finish that before
   starting anything else. Read the diff, find the spec in `docs/specs/` that
   matches it, and work to that spec's acceptance criteria rather than to your
   own reading of the code.

2. **Unmet success criteria.** Find this project's goals — `SUCCESS.md`,
   `docs/goals.md`, or whatever it calls them. They define what the project is
   for. If a criterion is measurable and currently unmet, closing that gap beats
   anything on the issue tracker, because the tracker is a proxy for it.

3. **The current milestone.** Find the roadmap — `MILESTONES.md`,
   `docs/roadmap.md`, a CHANGELOG's unreleased section. Take the in-progress
   milestone and find what is missing from its stated scope. If a milestone is
   complete but not measured against the goals, do that measurement and record
   it — an unmeasured milestone is an unfinished one.

4. **GitHub issues that are already settled.** `gh issue list --state open`.
   Before taking new work, close any open issue whose stated outcome is already
   true in this repository — verified by reading the code or the test that makes
   it true, never by assuming. Comment with the commit or file that satisfies
   it, then `gh issue close`. This is bookkeeping, not the tick's unit of work,
   so carry on to the next entry afterwards. If satisfaction is a judgement
   call, say so in a comment and leave the issue open.

5. **Open GitHub issues.** Prefer the oldest actionable one; a queue that always
   serves the newest starves everything behind it. Skip issues labelled
   `agent:blocked`, `agent:wip` or `tracking`. If the oldest issue is **not**
   actionable — no clear scope, no acceptance criteria, no spec — then staging
   it is this tick's work: state its tier, write `docs/specs/<tier>-<slug>.md`,
   comment the plan on the issue, label it `agent:wip` if that label exists, and
   commit the spec. A staged issue is a finished tick.

If nothing qualifies, say so in one line and stop. An idle tick is a fine
outcome and costs almost nothing.

## Skip anything that needs a decision from the user

Stop and leave it for them when the work would require you to:

- choose between designs with real, lasting trade-offs
- decide product behaviour that is not already written down
- change or delete data, credentials, billing, or anything outward-facing
- push to the default branch, open or merge a pull request, or publish anything
- reverse or overrule a decision the user has already made

Closing an issue whose work is verifiably already in the repository is allowed,
and is the only outward-facing action that is.

**Do not guess at these.** Record the question and move to the next candidate.
On an issue, comment with the specific question and label it
`agent:blocked`. Otherwise say it plainly in your closing report. A question
asked clearly is worth more than an answer invented confidently.

## Doing the work

1. **State the tier.** T0 trivial, T1 contained, T2 spans layers, T3
   architectural. When it is ambiguous, choose the higher one.
2. **T1 and above get a written spec first** in `docs/specs/<tier>-<slug>.md`:
   Problem, Concept including what you rejected and why, Spec, Acceptance
   criteria, Risks. Unattended is when this matters most — nobody is watching
   the reasoning, so it has to be on the page.
3. Implement it. Match the surrounding code's idiom, naming and comment
   density.
4. Build and test with whatever this project uses. A failing test is a result:
   show the output, do not summarise it away.
5. **If it touches a UI, verify it visually** — run it, drive the affected
   routes, capture the console, look at a screenshot. "It compiles" is not
   verification and must never be reported as one.
6. Commit, referencing the issue number where there is one.

## Hard rules

- **Never bypass a secret-scan gate.** No `--no-verify`, no `SKIP=`, no editing
  a file to dodge a pattern. A finding blocks the tick — fix the finding.
- **Never push, never open or merge a PR.** Commit locally and stop.
- **Never force-push, rewrite history, or `git clean` away work you did not
  create in this tick.**
- **Never touch credentials or local data directories.**
- **Never close an issue you cannot point at the code for**, and never close one
  as obsolete, wontfix or stale. That is the user's call, not yours.
- If the tree holds something you cannot identify or safely finish, say what
  you found and stop. An unexplained diff belongs to a human.

## Stop retrying

If the same work fails twice — tests you cannot fix, an unreachable service, a
build that will not go green — **stop.** Retrying is what turns an unattended
loop into a budget fire. Record why it failed, mark it blocked, move on. Do not
attempt the same action a third time in a different shape.

## Reporting

End with two or three lines: what you picked and why, what you finished, and
anything you skipped as needing the user's input. Name any issue you closed and
any issue you staged, by number. Never claim something was
verified that was not. If a step was skipped, say which and why.
