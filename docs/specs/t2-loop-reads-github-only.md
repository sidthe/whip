# T2 — The working tick reads GitHub, not the project's own documents

## Problem

`templates/loop-active.md` lists four places a tick may take work from. Two of
them are prose documents:

> 2. **Unmet success criteria.** Find this project's goals — `SUCCESS.md`,
>    `docs/goals.md`, or whatever it calls them.
> 3. **The current milestone.** Find the roadmap — `MILESTONES.md`,
>    `docs/roadmap.md`, a CHANGELOG's unreleased section.

Both ask the tick to read a document, decide what part of it is not yet true,
and turn that judgement into work. Neither has a definition of done that anything
outside the tick can check. The result is invented work: a criterion is declared
unmet on one tick's reading of it, a milestone is declared unmeasured, and code
lands for a goal the author never asked for in that form. Nobody signalled the
work, so nobody can refuse it before it is built.

Two more defects follow from the same root:

- **Closing issues.** The template currently closes an issue when the code
  appears to satisfy it. That is the same judgement call in a place where it is
  irreversible from the author's side without noticing it happened.
- **Open pull requests are invisible.** A PR with a failing check or an
  unanswered review is the most clearly signalled unfinished work a repository
  has, and no entry in the list mentions it.

The author already runs a label contract in another repository
(`lyra/.claude/loop.md`) that solves the signalling problem: work is picked up
only when a label says it is ready, and every question the loop has goes back on
the issue as a label. That contract is not in this repository's template, so a
loop governed by Whip cannot use it.

## Concept

**The queue is GitHub.** A tick works on what a human has signalled, and on
nothing else. Three sources, in this order:

1. Unfinished local work — the working tree is unambiguous evidence that
   something was started.
2. Open pull requests — a PR is unfinished work with its state already public.
3. Issues, through the label contract.

`SUCCESS.md`, `MILESTONES.md`, roadmaps and changelogs are removed as work
sources. They stay in the repository and stay useful to a human deciding what to
file; the loop stops mining them. Anything worth building becomes an issue first,
which is where the author can see it before it is built and not after.

**The label contract is adopted from `lyra/.claude/loop.md` unchanged in
substance**, because it is already in use and already the author's decision.
`status:` says where the work is, `needs:` says what the loop wants from the
author, `prio:now` jumps the queue, `tier:` records the tier. Only
`status:queued` with no `needs:` label is buildable.

**Closing an issue is never the loop's act.** This reverses the change made in
0.5.0 one day earlier, deliberately. The evidence rule ("close only what the code
proves") was still a judgement made unattended and applied to a shared tracker.
Moving the issue to `status:review` + `needs:check` with a comment says the same
thing, leaves the decision with the author, and costs one click when they agree.

**Pull requests are worked on locally.** The no-push rule stays. A tick may fix
what an open PR needs and commit to that branch; the commit waits for the author
to push. This is a real limit and the template says so, rather than implying the
fix reached CI.

### Rejected

- **Keep `SUCCESS.md` as a work source but require a matching issue.** Two
  sources of truth for the same decision, and the issue is the one that works.
- **Keep closing, restricted to issues the loop itself opened.** The loop does
  not open issues, so the rule would never fire.
- **Let a tick push to a branch that already has an open PR.** Considered and
  taken back by the author within the same session. The no-push rule is the one
  hard rule that makes an unattended loop safe to leave running.
- **Invent a label scheme for this repository.** The author has one. A second one
  would guarantee they disagree.

## Spec

### `templates/loop-active.md`

Rewritten. Structure:

1. **Opening.** The queue is GitHub, read in both directions: the author signals
   work with labels, the loop signals what it needs back with labels. One unit of
   work per tick.

2. **The label contract.** The `status:`, `needs:`, `prio:now` and `tier:` tables
   from `lyra/.claude/loop.md`, unchanged in substance.

3. **The rule.** Build only `status:queued` issues carrying no `needs:` label.
   `prio:now` first, then oldest. Never build `status:inbox`. Never close an
   issue. Questions go on the issue with a `needs:` label. `status:building` is
   cleared before the tick ends, whatever happened.

4. **Where to look, in order.**
   - Unfinished local work (`git status`, untracked files included), worked
     against the matching spec in `docs/specs/`.
   - Open pull requests: failing checks, unanswered review comments, a branch
     that no longer merges. Fix and commit to that branch. Never push, so say in
     the report that the commit is waiting to be pushed.
   - Bookkeeping: an open issue whose outcome is already true gets a comment
     naming the commit, plus `status:review` + `needs:check`. Never closed. Not
     the tick's unit of work.
   - The queue, per the rule.
   - An empty queue: take the oldest `status:inbox` issue, write its spec,
     promote it to `status:queued` for the author to approve. That is a complete
     tick.

5. **Invent nothing.** An explicit section: no work that is not signalled by the
   tree, a PR, or a labelled issue. If nothing qualifies, say so in one line and
   stop. Reading `SUCCESS.md` or `MILESTONES.md` and deciding something is
   missing is not a work signal.

6. **Stop and leave it for the author**, **Doing the work**, **Hard rules**,
   **Stop retrying** and **Reporting** carry over, with:
   - the issue-closing carve-out added in 0.5.0 removed;
   - a hard rule that the loop never closes an issue and never edits
     `SUCCESS.md` or `MILESTONES.md` to match what it built;
   - reporting names every issue touched, by number, with the label it now
     carries.

### `README.md`

A new `### The label contract` subsection under `## Usage`, after the existing
loop-file description. It carries the same tables and the one-line rule, so a
reader of the repository can set the labels up without opening the template. The
`## Configuration` note that the templates are the only copies stays as it is.

### `docs/specs/t1-loop-issue-hygiene.md`

Gains a note at the top: superseded in part by this spec. Closing was reversed;
staging survives as the `status:inbox` promotion path.

### Tests

`Tests/main.swift`, the block asserting on the active body:

- replace the `gh issue close` assertion with one that the body forbids closing;
- assert the body carries `status:queued` and `needs:`;
- assert the body no longer names `SUCCESS.md` or `MILESTONES.md`.

## Acceptance criteria

- [ ] The active template names exactly three work sources: local tree, open
      PRs, labelled issues.
- [ ] It contains no instruction to read `SUCCESS.md`, `MILESTONES.md`, a
      roadmap or a changelog for work.
- [ ] It carries the `status:`/`needs:`/`prio:`/`tier:` contract as written in
      `lyra/.claude/loop.md`.
- [ ] It forbids closing an issue, and forbids editing the goals or milestone
      documents to match what was built.
- [ ] It states that PR fixes are committed locally and not pushed.
- [ ] The README documents the same contract.
- [ ] `make test` passes with the assertions above.

## Risks / open questions

- **A repository with no labels set up gets a loop that can build nothing.** The
  template's empty-queue path still works (`status:inbox` does not exist either,
  so the tick idles and says so). Documenting the contract in the README is what
  makes the labels creatable in a minute.
- **The author's global `CLAUDE.md` requires `SUCCESS.md` and `MILESTONES.md` to
  be kept current.** That rule governs the author and interactive sessions. The
  loop no longer updates them, so a milestone shipped by an unattended tick is
  measured by hand. That is the intended trade.
- **Lyra keeps its own override until it is deleted separately.** Until then it
  is outside Whip's quota guard, which is a separate defect from this one.
