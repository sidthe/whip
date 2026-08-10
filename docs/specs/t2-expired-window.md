# T2 — What an expired window means

**Tier: T2.** It changes the rule the loop guard decides by, which is the one
thing in Whip that is hard to reverse once it has been running unattended
overnight. It also touches the reading layer, three UI surfaces, and a criterion
in `goals.md`.

## Problem

Whip treats "the reset instant has passed" and "the reading is old" as unrelated
facts, and gets both wrong in opposite directions. Both were reproduced against
the real `UsageEngine`, not inferred:

```
B. 100% used, seen 20 minutes ago, window still open for 40 more minutes
     menu bar   : "—"
     loop state : ACTIVE — No quota data — assuming quota is available

D. 100% captured 30 seconds ago, but its window ended 30 minutes ago
     menu bar   : "100%"
     loop state : ACTIVE — 5-hour quota at 100% — working
     caption    : none
```

**B is an S1 violation.** Whip rests at 100%, Claude stops, nothing refreshes the
state file, and 900 seconds later the reading ages out and the loop is told to
work again — with forty minutes of a spent window left. The next tick spends
tokens discovering there is nothing left, which is the exact failure S1 exists to
prevent. Whether it bites depends on loop cadence: ticks under 15 minutes apart
keep the reading fresh, ticks 30 minutes apart cross the line every cycle.

**D is an S3 violation.** Claude Code keeps reporting a finished window's figures
after a rollover — observed at 75 minutes in M6. Whip cannot detect that from
freshness, because `captured_at` is seconds old. It already half-knows: the
engine refuses to display `resetAt` once that instant has passed. It then
displays the percentage that arrived attached to that same instant, in full
confidence, with no caption at all.

The two are one confusion. An elapsed reset instant does not make a reading old,
and an old reading is not automatically wrong.

## Concept

Separate **how old a reading is** from **which window it describes**, and let the
second govern.

Inside one window, usage only ever increases. The bridge's own merge rule already
depends on this — it keeps the higher figure when two sessions report the same
window. The same property makes a stale reading useful rather than useless: a
20-minute-old "100% used, resets at 19:29" is not a guess about now, it is a
**lower bound** on now. Usage cannot have fallen to 40% in the meantime. Whip
currently discards that and asks the loop to work.

So the rule becomes:

| Reading | Window it describes | What it is worth |
|---|---|---|
| fresh | still open | a measurement — display it, decide on it |
| fresh | already ended | nothing about now — display *nothing*, decide as unknown |
| stale | still open | a lower bound — decide on it, display no figure |
| stale | already ended | nothing — unknown |

`.stale` inside its own window keeps the loop resting until the reset instant
arrives. That is not "resting on unknown data", which S4 forbids: it is a
bounded, monotone fact with an expiry that Whip already knows. The rest cannot
outlast the window, and any single Claude message re-measures it.

### Approaches rejected

- **Reset the counter to zero when the window expires.** Functionally identical
  for the loop — work resumes either way — but zero is a number Whip never
  measured, and after a rollover it genuinely does not know whether the new
  window is untouched or already a quarter gone. S3 makes "unknown" the honest
  form of the same instinct.
- **Shorten `maximumAge` so stale arrives sooner, or lengthen it so it arrives
  later.** Both miss: the question is not how old the reading is, it is whether
  its window is over. Lengthening it would also let a genuinely dead reading
  claim to be current.
- **Keep displaying the last percentage with an age label instead of hiding
  it.** Tempting, and rejected in M4 for the reason that still holds: two
  differently-meaning numbers in the same slot, distinguished only by a caption
  people do not read. The reset time is the actionable figure while resting, and
  it is shown.
- **Have the app write the state file itself when it notices a rollover.** The
  bridge is the only writer, deliberately (M6). A second writer racing it is how
  the alternating-window bug happened in the first place.

## Spec

### 1. `OfficialRateLimitState.Reading`

`var age` becomes `func age(now: Date)`, because rolled-over is a fact about the
reading *relative to a clock*, not a property of the file:

```swift
func age(now: Date) -> UsageSnapshot.QuotaAge {
    switch self {
    case .fresh(let s): s.fiveHourResetAt > now ? .live : .rolledOver
    case .noQuota:      .noQuota
    case .stale(let s): .stale(capturedAt: s.capturedAt)
    case .missing:      .missing
    }
}
```

`UsageSnapshot.QuotaAge` gains `case rolledOver`. Like `.noQuota` it produces no
red `caption()` — nothing is broken and the user can do nothing about it — and
carries an informational note instead.

### 2. `LoopFileController.decide`

Signature changes from `(forcedRest:official:noPlanQuota:now:)` to
`(forcedRest:reading:now:)`. Taking the whole reading is the point: no caller can
hold a state value and forget to ask how old it is, which is how B happened.

- `.fresh` — as today, except a reading whose five-hour reset has passed no
  longer pauses on its percentage (already true) *and* no longer reports that
  percentage in its reason.
- `.stale(state)` — **holds** the rest when the reading, taken as a lower bound,
  would have paused and its window is still open:
  - five-hour: `percentage >= 85 && fiveHourResetAt > now && now - capturedAt <= 5h`
  - weekly: `weekly >= 95 && sevenDayResetAt > now && now - capturedAt <= 7d`
  - otherwise active, reason "No current quota data — assuming quota is
    available".
  - The reason names the age: "5-hour quota was at 100% 20m ago — resting until
    19:29".
- `.noQuota`, `.missing` — active, as today.

The age caps are belt and braces. A sane reset instant is at most one window
after its capture, so `now < reset` already implies the reading is younger than
the window; the cap only stops a nonsense far-future reset from pinning the loop.

### 3. `UsageEngine`

- Passes the whole `Reading` to `decide`.
- `officialUsagePercentage` is set only when the five-hour window is still open,
  so a rolled-over reading produces no figure anywhere. The weekly figure is
  gated on its own reset instant independently — the two windows expire at
  different times and one must not blank the other.
- `resetAt` comes from whichever reading governed the decision, fresh or held,
  and still only when it is in the future. This is what lets the menu bar show
  "resting until 19:29" while holding.

### 4. UI

| State | Popover / Settings | Widget | Menu bar |
|---|---|---|---|
| holding on a stale reading | existing red staleness caption, plus the loop reason naming the age and the resume time | unchanged | the resume time |
| rolled over | secondary-grey note: "The 5-hour window has rolled over — waiting for Claude Code's first reading of the new one." | "New window" in place of the percentage | "—" |

No new red anywhere. Both states are Whip waiting for Claude Code, not the user
failing to configure something.

### 5. `docs/goals.md`

S4 currently reads "Missing or stale telemetry results in the working state,
always." That sentence is what B was built on and it is wrong. It becomes:
*unknown* results in working, always — and a reading whose window has not yet
ended is not unknown, it is a lower bound, which keeps resting until the window
it names is over.

## Acceptance criteria

1. A stale reading of 100% whose reset is 40 minutes away yields `.resting`, and
   `loop.md` names both the age of the figure and the resume time.
2. The same reading, once its reset instant has passed, yields `.active`.
3. A stale reading of 20% inside its own window yields `.active`.
4. A stale reading whose capture is more than 5 hours old yields `.active` even
   with a future reset instant.
5. A stale weekly reading of 97% inside its weekly window yields `.resting`.
6. Forced rest still overrides everything; `.noQuota` and `.missing` still yield
   `.active`.
7. A fresh reading whose five-hour reset has passed produces
   `quotaAge == .rolledOver`, no `quotaFraction`, no `resetAt`, and no red
   caption.
8. That same reading still reports its weekly figure when the weekly window is
   open.
9. While holding, `snapshot.resetAt` is the held reading's reset instant and the
   menu bar shows that time.
10. No surface renders `Brand.paused` in the rolled-over state — verified by
    screenshot, per global rule 3.
11. Everything M6 pinned still passes: a fresh reading with an elapsed reset
    still does not blank the app's other figures, and the bridge is unchanged.

## Risks / open questions

- **A held rest cannot be overridden into working.** The menu-bar switch forces
  resting, not working; the escapes are turning off loop-file management or a
  per-repository `loop.md`. A wrong reset instant from Claude Code could
  therefore pin the loop for up to a window — bounded, and any single message
  corrects it, but it is a new way to be stuck that did not exist before. If it
  proves real, the fix is a "work anyway" override, not a shorter cap.
- **Weekly holds last days, not hours.** Correct by the same monotonicity
  argument, and it already happens while a reading is fresh, but it is the
  longest unattended commitment Whip can make on one measurement.
- **The rollover lag is Claude Code's, and this only mitigates it.** Whip stops
  displaying a dead window's figure; it still cannot show the live one until
  Claude Code reports it. The gap is honest but it is a gap.
