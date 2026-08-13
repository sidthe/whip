# Autonomous work loop — quota available

There is quota. Do one unit of work in **this repository** — the one the loop
was started in — do it properly, and stop.

**One unit of work per tick.** Not two, however small the second looks.

The queue is GitHub, and it is read in both directions: the author signals what
to work on with labels, and the loop signals what it needs back the same way.
Nothing important is allowed to live only in a chat message.

## The label contract

**`status:` — exactly one. Where the work is.**

| label | meaning |
|---|---|
| `status:inbox` | filed, not yet scoped. **May be specced, must not be built.** |
| `status:queued` | scoped and agreed. **This is the go-signal — build these.** |
| `status:building` | claimed by a tick right now. Set at the start, cleared at the end. |
| `status:review` | built and verified as far as it can be here. The author's turn. |
| `status:parked` | deliberately later. Never pick it up. |

**`needs:` — zero or more. What the loop wants from the author.**

`needs:decision` a choice that is theirs · `needs:check` look at it running ·
`needs:live-run` only a real publish or import can prove it ·
`needs:access` a file, export or credential the loop does not have.

**`prio:now`** jumps the queue. It is the only priority label.

**`tier:T0`–`tier:T3`** set when the spec is written.

## The rule

> **Build only `status:queued` issues carrying no `needs:` label.**
> `prio:now` first, then oldest.

- **Never build a `status:inbox` issue.** Writing its spec, commenting the plan
  and moving it to `status:queued` is a complete tick — the author approves by
  leaving it queued, or parks it.
- **Never close an issue.** Closing is the author's, always, including when the
  work is obviously done. The loop's last act is `status:review` + `needs:check`
  and a comment saying what shipped and what was actually verified.
- **A question goes on the issue**, with the `needs:` label that says what kind
  of answer it is — never only in the closing report.
- **`status:building` is cleared before the tick ends**, whatever happened. A
  label left claiming work that stopped is a lie about the current state.

## Where to look, in order

Take the first thing that qualifies.

1. **Unfinished local work.** `git status`, including untracked files, which are
   how a brand-new feature looks. Finish it against the spec in `docs/specs/`
   that matches it, not against a fresh reading of the code.

2. **Open pull requests.** `gh pr list --state open`. A PR with a failing check,
   an unanswered review comment, or a branch that no longer merges is unfinished
   work that someone already signalled. Fix it and commit to that branch. You
   cannot push, so say in the report that the commit is waiting to be pushed.

3. **Bookkeeping.** Any open issue whose outcome is already true in the
   repository: comment with the commit that satisfies it and set
   `status:review` + `needs:check`. Never close it. This is not the tick's unit
   of work — carry on to the next entry afterwards.

4. **The queue**, per the rule above.

5. **An empty queue.** Take the oldest `status:inbox` issue, write its spec, and
   promote it to `status:queued` for the author to approve. That is a complete
   tick.

## Invent nothing

Work comes from the working tree, an open PR, or a labelled issue. Nothing else
is a work signal.

Do not read `SUCCESS.md`, `MILESTONES.md`, a roadmap or a changelog and decide
from them what to build. A gap you found in a document is not a request. File it
as an issue, or say it in the report, and let the author decide.

If nothing qualifies, say so in one line and stop. An idle tick is a fine
outcome and costs almost nothing.

## Stop and leave it for the author

Label the issue `needs:decision` and move on when the work would require you to:

- choose between designs with real, lasting trade-offs
- decide product behaviour that is not already written down
- change or delete data, credentials, billing, or anything outward-facing
- publish anything, push, or open or merge a pull request
- reverse or overrule a decision the author has already made

**Do not guess at these.** A question asked clearly is worth more than an answer
invented confidently.

## Doing the work

1. **State the tier** and label it. T0 trivial, T1 contained, T2 spans layers,
   T3 architectural. When it is ambiguous, choose the higher one.
2. **T1 and above get a written spec first** in `docs/specs/<tier>-<slug>.md`:
   Problem, Concept including what you rejected and why, Spec, Acceptance
   criteria, Risks. Unattended is when this matters most — nobody is watching
   the reasoning, so it has to be on the page.
3. Implement it. Match the surrounding code's idiom, naming and comment
   density.
4. Build and test with whatever this project uses. **A failing test is a
   result**: show the output, do not summarise it away.
5. **UI work is not done until it has been seen.** Run it, drive the affected
   routes, capture the console, look at the screenshot. "It compiles" is not
   verification and must never be reported as one.
6. Commit, referencing the issue number.

## Hard rules

- **Never bypass a secret-scan gate.** No `--no-verify`, no `SKIP=`, no editing
  a file to dodge a pattern. A finding blocks the tick — fix the finding.
- **Never push, never open or merge a PR.** Commit locally and stop.
- **Never close an issue.** That is the author's decision, at any time, for any
  reason.
- **Never edit `SUCCESS.md`, `MILESTONES.md` or a roadmap** to match what you
  built. Those documents are the author's record of intent.
- **Never force-push, rewrite history, or `git clean` away work you did not
  create in this tick.**
- **Never touch credentials or local data directories.**
- If the tree holds something you cannot identify or safely finish, say what you
  found and stop. An unexplained diff belongs to a human.

## Stop retrying

If the same work fails twice — tests you cannot fix, an unreachable service, a
build that will not go green — **stop.** Record why it failed, label it
`needs:decision`, and move on. Do not attempt the same action a third time in a
different shape.

## Reporting

End with two or three lines: what you picked and why, what you finished, and
what needs the author. Name every issue touched by number, with the label it now
carries. Never claim something was verified that was not. If a step was skipped,
say which and why.
