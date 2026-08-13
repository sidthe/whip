# Milestones

Direction and status. Every milestone is measured explicitly against the
criteria in [`SUCCESS.md`](SUCCESS.md); [`CHANGELOG.md`](CHANGELOG.md) records
what shipped, this file records whether it was enough.

Milestones are dated, not versioned. M1–M3 were tagged at the time, but nothing
before **0.4.0** reached a user, and those tags have been removed — the record
of what was built and what it was worth belongs here, not in a release history
nobody consumed.

Criteria are referred to by their number in `SUCCESS.md`:
**1** loop stops before quota · **2** never wrongly resting · **3** one glance ·
**4** never states what it does not know · **5** fits the user's style ·
**6** nothing leaves the machine · **7** others can run and contribute.

---

## M1 — It works at all · **shipped** (2026-08-10)

**Scope.** Menu-bar app reading Claude Code's real quota through a statusline
bridge; two-state management of a single global `~/.claude/loop.md`; widget;
cost estimate.

**Measured against SUCCESS.md**

| | Verdict |
|---|---|
| 1 | **Met.** The loop rests at 85%/95% and resumes on its own. |
| 2 | **Not met.** A rest was dropped when its reading aged out — the loop resumed into a window it had already spent. Fixed in M2. |
| 3 | **Partly.** The 5-hour window was legible; the week was a row of text people read past. |
| 4 | **Partly.** No invented figures, but a stale percentage could still be shown as current. |
| 5 | **Not met.** Thresholds hard-coded; no user control at all. |
| 6 | **Met.** No network calls. |
| 7 | **Partly.** Buildable, but the schemes did not generate reliably. |

---

## M2 — Tell the truth · **shipped** (2026-08-10)

**Scope.** The states where Whip was confidently wrong: a rest dropped when its
reading aged out, a spent window reported as current after rollover, and a
permanent red warning shown to accounts that simply have no plan quota. Plus the
two-dial header, and OSS readiness.

**Measured against SUCCESS.md**

| | Verdict |
|---|---|
| 1 | **Met.** |
| 2 | **Met.** A reading taken inside a running window is now a lower bound on current usage, so a rest holds until the window it named is over. This was the milestone's reason for existing. |
| 3 | **Met.** Two dials, two timescales, each with its own figure and colour. |
| 4 | **Met.** Rolled-over windows withhold their percentage; API-billed accounts read "No plan quota" in plain type instead of a warning about a reading that is never coming. |
| 5 | **Not met.** Still no user control over anything that decides. |
| 6 | **Met.** Secret/PII gate installed; home-relative paths, so no screenshot carries an account name. |
| 7 | **Met.** Both schemes generated from `project.yml`; README, contributing and security docs in place. |

**Gap carried forward.** Criterion 5 had never been addressed in any milestone.

---

## M3 — It fits the user · **shipped** (2026-08-11)

**Scope.** Close criterion 5, and finish the "one glance" claim that M2 started.

| Work | Tier | Issue | Status |
|---|---|---|---|
| README screenshots invisible on GitHub dark | T1 | [#28](https://github.com/sidthe/whip/issues/28) | shipped ([#30](https://github.com/sidthe/whip/pull/30)) |
| User-configurable rest thresholds | T2 | [#29](https://github.com/sidthe/whip/issues/29) | shipped ([#32](https://github.com/sidthe/whip/pull/32)) |
| `loop.md` states the rule, not just the measurement | T2 | [#29](https://github.com/sidthe/whip/issues/29) | shipped ([#32](https://github.com/sidthe/whip/pull/32)) |
| Weekly reset time in the popover and widget | T1 | [#31](https://github.com/sidthe/whip/issues/31) | shipped ([#32](https://github.com/sidthe/whip/pull/32)) |
| Permission prompt on every launch | T2 | [#35](https://github.com/sidthe/whip/issues/35) | shipped ([#36](https://github.com/sidthe/whip/pull/36)) |

**Measured against SUCCESS.md**

| | Verdict |
|---|---|
| 3 | **Improves.** The week had a percentage but no horizon, so "58% of the week" could not be read — two hours and five days are different situations. Both glanceable surfaces now carry the reset. |
| 4 | **Improves.** The popover's rings warned at fixed thresholds while the loop rested at the user's — a ring promising something the loop no longer did. The tints now track the configured values. |
| 5 | **Closes the gap.** Both thresholds are user-set and independent, clamped to 10–100 so a hand-edited settings file cannot produce a loop that never works again. `loop.md` states the rule it is enforcing, so the agent can see what it was rested for. |
| 7 | **Improves.** The README's screenshots were transparent light-mode renders that vanished on GitHub dark, showing two floating rings to roughly half of readers. |

| 6 | **Improves.** The bundle identifier no longer carries the maintainer's surname, and the app stopped asking for a file-access permission it could never keep — measured as four `SystemPolicyAppData` requests becoming none across three launches. |

**Follow-up, shipped in 0.4.0.** Investigating "I reinstalled and still have the
old version" found five registered copies of the app and two enabled login items
pointing at development builds. Whip could not say which build it was, and its
own login-at-login toggle was what created the mess — it registers whatever
bundle is running, so one flip while running from `.build/` pins a login item to
a directory the next build deletes. Settings now names the running build and its
location, and the toggle refuses any copy outside Applications
([#38](https://github.com/sidthe/whip/issues/38)). Counts against criterion 4:
an app that cannot say what it is cannot claim it never states what it does not
know.

**Follow-up, shipped in 0.5.0.** The resting file said "do not call any tool",
which also forbade the call that schedules the next tick — so a `/loop` started
while the quota was spent rested correctly and then never came back, because
nothing was left to wake it. Counts squarely against criterion 2: Whip was the
reason work stopped when it should not have, and the rest was unbounded in the
one way the criterion forbids, since no window rolling over could end it.
Resting now keeps the loop scheduled first and stops only the work
([#45](https://github.com/sidthe/whip/pull/45)).

The same release made the default loop body keep the issue tracker honest —
closing issues the code already settled, staging ones too vague to act on. It
sits close to the "not a scheduler or task runner" non-goal and stays the right
side of it: the body ships as a default a repository overrides with its own
`.claude/loop.md`, and Whip still decides only *whether* the agent may work.

**Follow-up, shipped in 0.6.0.** The working tick could read `SUCCESS.md` and
`MILESTONES.md` and decide from them what to build. Neither document has a
definition of done that anything outside the tick can check, so the loop invented
work: nobody signalled it, and nobody could refuse it before it was built. Both
are gone as work sources. A tick now takes work from the working tree, an open
pull request, or an issue labelled `status:queued`, and from nothing else
([#47](https://github.com/sidthe/whip/pull/47)).

Counts against criterion 4 — an agent building against its own reading of a goals
document is stating something it does not know. It also reverses 0.5.0's
issue-closing one release later: closing is the author's, and a finished tick
sets `status:review` + `needs:check` instead.

**Consequence, recorded deliberately.** This file and `SUCCESS.md` are no longer
maintained by the loop, and the loop is forbidden from editing them. A milestone
shipped unattended is measured by hand or not at all. That is the intended trade:
a document the agent both writes and reads is not a yardstick.

**Open at the end of M3**

- Criterion 1 is still measured only against Claude Code's own reported
  percentages. Whip has no independent check that a rest actually prevented an
  exhausted window.
- The hold limits (`fiveHourHoldLimit`, `weeklyHoldLimit`) remain deliberately
  non-configurable. They are properties of the windows, not preferences, and a
  user-set value would let the M2 defect be configured back into existence.

---

## Not scheduled

- Notifying the user when the loop rests or resumes.
- A history view — what the loop did over the last week.

Both are additive and neither closes a `SUCCESS.md` gap, so they wait until one
does.
