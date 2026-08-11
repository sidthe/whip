# T2 — User-configurable rest thresholds

**Tier: T2.** It spans storage (`MonitorSettings`), the domain decision
(`LoopFileController.decide`), and two views (Settings, popover), and it changes
the behaviour of the one thing Whip exists to do. Not T3: no new subsystem, no
data-model rework, and it is trivially reversible.

## Problem

Whip rests the loop at hard-coded thresholds:

```swift
// Sources/WhipKit/LoopFileController.swift:22
static let fiveHourPauseThreshold = 85.0
static let weeklyPauseThreshold   = 95.0
```

85% and 95% are one opinion about one working style, and it is the wrong opinion
for most of the people who install Whip:

- Someone on Max who wants every last token stops 15% early, every window,
  forever. Over a week that is a meaningful amount of paid quota deliberately
  left unspent.
- Someone who keeps headroom for interactive work — the loop is a background
  consumer, not the only consumer — wants the loop out of the way at 60%, so
  their own session is never the one that hits the wall.
- The weekly window is the expensive one to misjudge: 95% of a week is hours of
  runway, and someone who wants the loop to stop at 80% and hand the rest to
  themselves has no way to say so.

The numbers are visible in Settings ("Rests at 85% of the 5-hour quota or 95% of
the weekly one") but not touchable, which is the worst arrangement: the app
tells the user the rule and then refuses to let them set it.

## Concept

Move both thresholds into `MonitorSettings` — the existing user-owned,
JSON-in-`UserDefaults` settings record — and thread them into the decision as an
explicit parameter.

The design constraint that shapes everything else: **`LoopFileController.decide`
is a pure static function, and must stay one.** It is the single most
test-covered thing in the repo (`Tests/main.swift` drives it through ~20 cases)
precisely because it is a function of its arguments and nothing else. A
threshold read from `UserDefaults` inside `decide` would make the entire rest
decision depend on ambient global state, and every one of those tests would
start sharing mutable process state.

So thresholds arrive the way `now` and `reading` already do: as a parameter,
with a default. Every existing caller and test keeps working unchanged; the two
production call sites pass the user's values.

### A small value type, not two loose Doubles

```swift
struct PauseThresholds: Codable, Equatable, Sendable {
    var fiveHour: Double   // percent, 0…100
    var weekly: Double
    static let defaults = PauseThresholds(fiveHour: 85, weekly: 95)
}
```

Two bare `Double` parameters at a call site are two chances to swap them
silently — and swapping them is not a crash, it is a loop that rests at the
wrong time and looks plausible while doing it. The type also gives the clamping
rule one home.

### Clamping is part of the type, not the UI

`MonitorSettings` is JSON in `UserDefaults`; it is hand-editable, and it survives
across versions. A `0` in there means "rest always" and a `-5` or `NaN` means
something worse — an app that never works again, with no visible cause. So
`PauseThresholds` clamps on init to **10…100**, and `NaN` falls back to the
default. The floor of 10 is deliberate: below it the loop is effectively off,
and the menu-bar switch already expresses "off" properly.

100 is allowed and means "only rest when the window is genuinely spent" — a
legitimate choice for someone who wants every token, and the reason the decision
uses `>=` rather than `>`.

### Rejected

- **A single "aggressiveness" slider (Conservative / Balanced / Greedy).** Fewer
  decisions for the user, but the two windows are genuinely independent — the
  common request is a *high* 5-hour threshold with a *low* weekly one, and one
  slider cannot express it.
- **Reading `MonitorSettings.load()` inside `decide`.** Smallest diff, destroys
  the purity that makes the decision testable. Rejected on principle.
- **Making `LoopFileController` an instance type holding the settings.** Cleaner
  in the abstract; churns every call site and every test for no behavioural
  gain. The enum-of-statics is doing fine.
- **Per-project thresholds.** `~/.claude/loop.md` is global by design (the file's
  own doc comment says why: which repo a loop runs in is decided by where the
  user starts it). Per-project thresholds would need per-project state that
  Whip deliberately does not have.
- **Absolute token budgets instead of percentages.** Claude Code reports
  percentages; token budgets are not knowable per plan.

## Spec

### 1. `Sources/WhipKit/PauseThresholds.swift` (new)

```swift
struct PauseThresholds: Codable, Equatable, Sendable {
    static let range: ClosedRange<Double> = 10...100
    static let defaults = PauseThresholds(fiveHour: 85, weekly: 95)

    var fiveHour: Double
    var weekly: Double

    init(fiveHour: Double, weekly: Double)   // clamps both; NaN -> default
    init(from decoder: Decoder) throws       // per-field fallback, then clamp
}
```

- Clamping happens in `init`, so no construction path can produce an
  out-of-range value — including `Codable` decode, which routes through it.
- Stored as percentages (85), not fractions (0.85), matching
  `OfficialRateLimitState.fiveHourPercentage` and the existing constants. The
  popover divides by 100 at the point of use, as it does today.

### 2. `MonitorSettings`

- New field `var pauseThresholds: PauseThresholds`.
- New `CodingKeys` case; encoded and decoded alongside the rest.
- `init(from:)` uses the existing per-field `value(_:_:)` fallback so a settings
  blob written by 0.2.0 (which has no such key) decodes to the defaults rather
  than throwing — the mechanism is already there and documented in that file.
- `defaults` gains `pauseThresholds: .defaults`.
- The memberwise `init` gains the parameter **with a default of `.defaults`**,
  so the ~6 existing construction sites in `Tests/main.swift` are untouched.

### 3. `LoopFileController`

- `fiveHourPauseThreshold` / `weeklyPauseThreshold` static constants are
  **removed**; `PauseThresholds.defaults` is the single source of the numbers.
- `decide` gains a parameter, defaulted so existing callers and tests compile:

```swift
static func decide(
    forcedRest: Bool,
    reading: OfficialRateLimitState.Reading,
    thresholds: PauseThresholds = .defaults,
    now: Date = .now
) -> Decision
```

- `decideOnMeasurement` and `decideOnLowerBound` take `thresholds` and use
  `thresholds.fiveHour` / `thresholds.weekly` at the four comparison sites
  (lines 77, 87, 119, 131 today).
- **Unchanged:** `fiveHourHoldLimit` / `weeklyHoldLimit`. Those are properties of
  the windows themselves, not preferences, and a user-set hold limit would let
  someone configure the stale-reading bug back into existence.
- **Unchanged:** the reason strings' shape. They already interpolate the
  measured percentage, not the threshold.

### 4. Call sites

| Site | Change |
|---|---|
| `UsageEngine.swift:65` | pass `settings.pauseThresholds` (`settings` is already a stored property) |
| `UsageStore.swift:219` (`writeLoopFileNow`) | pass `settings.pauseThresholds` |
| `UsagePopoverView.swift:129` (`fiveHourTint`) | `store.settings.pauseThresholds.fiveHour / 100` |
| `UsagePopoverView.swift:139` (`weeklyTint`) | `store.settings.pauseThresholds.weekly / 100` |
| `SettingsView.swift:147` (footer) | interpolate the configured values |

The popover changes matter as much as the decision ones: the ring turning blue
"before it ever rests" is a promise about *this* user's threshold, and a ring
that warns at 85 while the loop rests at 60 is actively misleading.

### 5. The rule in the file

`loop.md` currently states the *measurement* ("5-hour quota at 62% — working")
but not the rule that produced it. Claude reads this file as its instruction and
cannot see the threshold it is being held to, so a rest that arrives at 60%
looks arbitrary from inside the loop.

The header gains one line, under the state sentence:

```markdown
<!-- Managed by Whip. Edits are overwritten.
     A repository overrides this entirely with its own .claude/loop.md. -->

> **5-hour quota at 62% — working.**
> Whip rests the loop at 85% of the 5-hour window or 95% of the week.
```

- Carried on `Decision` as `var rule: String?`, computed in `decide` rather than
  formatted in `header(_:resumeAt:)`. `decide` is the thing that knows whether a
  threshold was consulted at all, and putting it there makes it assertable in the
  existing `decide` tests instead of only through a file write.
- **`rule` is nil for `.noQuota`** — there is no window to cross, and stating a
  rule that cannot fire is the same defect the Settings footer already avoids
  (its comment says so: it "reads as a promise Whip is failing to keep").
- **`rule` is nil for `forcedRest`** — "Paused by you" was not a threshold
  decision, and quoting a percentage rule beside it implies the loop will resume
  when usage drops, which is false.
- Present in **both** the active and resting states. Knowing the rule while
  working is the more useful half: it tells Claude how much runway is left
  before the rest it can already see coming.
- Because `write` skips identical content, the added line does not change write
  frequency — but it does mean the file is rewritten once after a threshold
  change even when the state is unchanged, which is correct.

### 6. Settings UI

Two rows in the existing **Loop** section, directly beneath "Manage the loop
file" and above "File":

```
Rest at          5-hour  [ 85 ]%  ──────●───   (slider, 10–100, step 5)
                 Weekly  [ 95 ]%  ────────●─
```

- `Slider(value:in:step:)` with a monospaced-digit `Text` showing the value, so
  the number is readable while dragging. A bare `TextField` invites a typo that
  changes when the loop rests; a bare `Stepper` needs 18 clicks to cross the
  useful range.
- Both rows are `.disabled(!store.settings.managesLoopFile)`, matching the
  "Write now" button — thresholds do nothing when Whip is not writing the file.
- Both rows are **not** disabled for `hasNoPlanQuota`, despite the footer
  dropping its threshold sentence for those accounts. The setting is persistent
  and would govern the moment such an account had a window; blocking it stops
  someone configuring Whip before the thing it configures exists.
- `.disabled` alone is not enough. `LabeledContent` does not dim its label, and
  neither the percentage `Text` nor the `Slider` knob visibly change — the row
  stops working without looking stopped, beside an already-greyed "Write now".
  The row also takes `.opacity(0.4)` when inert. Found by rendering the state,
  which is the reason `settings-unmanaged` exists as a fixture.
- Committing a change calls `store.saveSettings(_:)`, which persists and calls
  `refresh()`. **`refresh()` must reach a loop-file write**, so lowering the
  threshold below the current usage rests the loop within the poll interval
  rather than at some unpredictable later point.
- Footer text becomes: `Rests at \(Int(t.fiveHour))% of the 5-hour quota or
  \(Int(t.weekly))% of the weekly one, until that window resets.` — the existing
  sentence, now telling the truth about the configured values.
- Slider `onEditingChanged` gates the save, so dragging does not write settings
  and rewrite `loop.md` on every intermediate frame.

### 7. Tests (`Tests/main.swift`)

New section `PauseThresholds`:

- clamps below 10 up to 10; above 100 down to 100; `NaN` to the default
- decodes a missing key to the defaults
- decodes an out-of-range stored value to a clamped one
- `MonitorSettings` round-trips thresholds through encode/decode
- a 0.2.0-shaped settings JSON (no `pauseThresholds` key) decodes with defaults
  **and preserves the other fields** — the regression `init(from:)` exists for

New cases in `LoopFileController.decide`:

- `rule` is nil for `.noQuota` and for `forcedRest`, and non-nil and quoting the
  configured values for fresh, stale and missing readings

- at `thresholds: .init(fiveHour: 50, weekly: 95)`, a 60% reading rests
  (defaults would keep it active)
- at `fiveHour: 100`, a 99% reading stays active and a 100% reading rests
- the weekly threshold moves independently of the 5-hour one
- a custom threshold applies to the **stale** path too, not just the fresh one —
  `decideOnLowerBound` is the path most likely to be missed in the edit

## Acceptance criteria

- [ ] Changing either slider and reopening Settings shows the new value.
- [ ] With the 5-hour threshold set below current usage, `~/.claude/loop.md`
      switches to the resting template within one refresh interval, and its
      header quotes the real percentage.
- [ ] Raising the threshold back above current usage returns the file to active.
- [ ] The popover's 5-hour ring turns blue at the *configured* threshold.
- [ ] A settings blob saved by 0.2.0 loads with 85/95 and every other setting
      intact — verified by a test, not by inspection.
- [ ] A hand-edited `pauseThresholds` of `0` or `-1` in `UserDefaults` loads as
      10; `500` loads as 100.
- [ ] The Settings footer sentence quotes the configured values.
- [ ] `loop.md` carries the rule line in both states, quoting the configured
      values, and omits it for forced rest and for no-plan-quota accounts.
- [ ] Threshold rows are disabled **and visibly dimmed** when "Manage the loop
      file" is off, and remain usable for a no-plan-quota account.
- [ ] `make test` passes, including the existing ~20 `decide` cases unmodified.
- [ ] `make ui` re-rendered, README/docs screenshots updated if the Loop section
      changed height (it will), in **both** appearances — see
      `t1-dark-mode-screenshots.md`.

## Risks / open questions

- **The `decide` default parameter is a trap.** `thresholds: .defaults` keeps
  tests compiling, and will just as happily let a production call site forget to
  pass the user's values — silently ignoring the setting. Mitigation: only two
  such call sites exist, both listed above; a test asserts `UsageEngine`
  honours a non-default threshold end to end, rather than testing `decide`
  alone.
- **Very low thresholds make Whip look broken.** At 10% the loop rests almost
  immediately and the user may not connect it to the slider. The reason string
  already says "5-hour quota at 12%, resting until …", which names the cause;
  worth confirming that reads clearly at the extreme.
- **Resolved:** the weekly threshold is fully independent of the 5-hour one, any
  value in 10…100. No coupling, no ordering constraint, no warning when weekly
  sits below 5-hour — that combination is legitimate, not a mistake to catch.
- **Resolved:** `loop.md` states the rule. See "The rule in the file" below.
