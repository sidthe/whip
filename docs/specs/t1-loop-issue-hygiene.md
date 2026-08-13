# T1 — The loop keeps the issue tracker honest

> **Superseded in part by
> [`t2-loop-reads-github-only.md`](t2-loop-reads-github-only.md) (2026-08-13).**
> Closing settled issues was reversed one day after it shipped: the loop now
> moves them to `status:review` + `needs:check` and the author closes them.
> Staging survives as the `status:inbox` promotion path. Kept for the record of
> what was decided and why.

## Problem

`templates/loop-active.md` treats GitHub as a work queue and nothing else:

> 4. **Open GitHub issues.** `gh issue list --state open`. Prefer the oldest
>    actionable one […]

The loop therefore only ever *consumes* issues. It never notices that an issue
is already satisfied by code that landed, and it never prepares an issue that is
not yet ready to be worked. Two consequences, both of which get worse the longer
the loop runs:

- **The tracker rots.** Work done in a tick that did not start from an issue —
  most of them, since success criteria and milestones rank above the tracker —
  frequently closes an issue as a side effect. Nobody closes it. The open list
  fills with things that are done, and every subsequent tick pays to re-read them
  before rejecting them.
- **Vague issues are permanently skipped.** An issue with no spec and no clear
  scope is not "actionable", so the loop steps over it every tick, forever. The
  cheap, high-value work of turning it *into* something actionable — reading the
  code, writing the spec, stating the tier — never happens, even though it is
  exactly the kind of unattended work that suits a loop.

## Concept

Give the loop a first-class issue-hygiene step, ranked *above* picking up new
implementation work, because both of its actions are cheaper than a feature and
both make every later tick cheaper.

Two distinct moves, deliberately not merged into one:

- **Close what is demonstrably done.** Verification, not optimism: the criteria
  in the issue must be checkable against the code in the repository right now. If
  it takes a judgement call about whether the issue is satisfied, it is not
  demonstrable, and the tick comments instead of closing.
- **Triage and stage what is coming.** For the oldest issue that is not ready,
  produce the artefact that makes it ready — the tier and a spec in
  `docs/specs/`, committed, with the issue linked to it. That is a complete unit
  of work in its own right, and it is what turns "the loop skipped this again"
  into "the loop can pick this up next tick".

Closing an issue is an outward-facing action, and the template's hard rules
otherwise forbid outward-facing changes. This is a deliberate, narrow carve-out
made by the user: closing an issue whose work is already merged is bookkeeping
that reflects reality, is reversible in one click, and destroys nothing. Opening,
merging, pushing and publishing remain forbidden. The carve-out is stated in the
template so it does not read as the loop quietly widening its own remit.

The one-unit-of-work rule is preserved: closing already-done issues is
bookkeeping the tick performs as part of its issue step, not a second unit; the
tick still does at most one piece of *work*.

### Rejected

- **Close issues automatically at the end of any tick that touched code.** A tick
  finishing part of an issue would close it. The check has to be against the
  issue's own criteria, not against "I did something nearby".
- **A separate hygiene-only tick, alternating with work ticks.** Halves the
  throughput of the loop to solve a problem that fits inside the step that is
  already reading the issue list.
- **Let the loop label and close silently.** The report line stays mandatory —
  an unattended process that mutates a shared tracker without saying so is how
  people stop trusting the tracker.
- **Auto-close stale issues by age.** Age is not evidence. Nothing is closed
  without evidence in the repository.

## Spec

`templates/loop-active.md`, "Where to look, in order" — entry 4 is replaced by
two entries, renumbering nothing else (the list ends there):

**4. GitHub issues that are already settled.** `gh issue list --state open`.
Before taking new work, close any open issue whose stated outcome is already
true in this repository — verified by reading the code or the test, not by
assuming. Comment on it with the commit or file that satisfies it, then
`gh issue close`. This is bookkeeping, not the tick's unit of work; carry on to
the next entry afterwards. If satisfaction is a judgement call, comment saying so
and leave it open.

**5. Open GitHub issues.** Prefer the oldest actionable one; a queue that always
serves the newest starves everything behind it. Skip issues labelled
`agent:blocked`, `agent:wip` or `tracking`. If the oldest issue is *not*
actionable — no clear scope, no acceptance criteria, no spec — then staging it is
the tick's work: state its tier, write `docs/specs/<tier>-<slug>.md`, comment the
plan on the issue, label it `agent:wip` if the label exists, and commit the spec.
A staged issue is a finished tick.

"Skip anything that needs a decision from the user" gains one line, so the new
closing permission cannot be read as a general widening:

- closing an issue whose work is verifiably already in the repository is
  allowed, and is the only outward-facing action that is

"Hard rules" gains one line:

- **Never close an issue you cannot point at the code for**, and never close one
  as obsolete, wontfix or stale — that is the user's call.

"Reporting" gains: name any issue closed and any issue staged, with its number.

No Swift changes; the active template is loaded by name and its header is
written above it untouched.

### Tests

`Tests/main.swift`, in the block that already asserts on the active body's
content:

- The active body tells the tick to close settled issues (`contains("gh issue
  close")`).
- The active body tells the tick to stage an unactionable issue with a spec
  (`contains("staging it is")` or the equivalent literal).

## Acceptance criteria

- [ ] The active template ranks closing settled issues above taking new work.
- [ ] It requires evidence in the repository before any close, and forbids
      closing as stale, obsolete or wontfix.
- [ ] It defines staging an unactionable issue — tier, spec file, comment,
      label — as a complete unit of work.
- [ ] The skip list and hard rules name the close carve-out explicitly, so the
      "nothing outward-facing" rule is not silently in conflict with it.
- [ ] Reporting names issues closed and staged by number.
- [ ] `make test` passes, with assertions covering both new behaviours.

## Risks / open questions

- **The loop closes something that was not done.** The main risk, and the reason
  every close needs a pointer to code and a comment recording it. A wrong close
  is visible in the issue's timeline and reopens in one click.
- **Spec-writing as a unit of work could crowd out shipping.** It only triggers
  when the oldest issue is genuinely unworkable as written, in which case the
  alternative was skipping it forever.
- `agent:wip` may not exist in a given repository. The template says to apply it
  "if the label exists" rather than creating labels, which is a repo-configuration
  decision belonging to the user.
