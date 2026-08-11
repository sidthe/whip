# T1 — Show the weekly reset time in the popover and the widget

## Problem

The popover shows one reset time:

```swift
// UsagePopoverView.swift:154
if let resets = store.snapshot.resetAt {
    MetricRow("Resets", resets.formatted(date: .omitted, time: .shortened), "timer")
}
```

That is `resetAt` — the **5-hour** window. The weekly window has a ring in the
header carrying its percentage, and `officialWeeklyResetAt` is already in the
snapshot, but its reset instant appears nowhere in the popover. The widget is
worse: it shows no reset time at all, and no weekly figure either.

This breaks exactly the reading the two-dial header was built for. A user
looking at "Week 58%" has no way to know whether that 58% resets in two hours or
in five days, and those are completely different situations — the first is
nothing, the second means pacing the rest of the week. Settings already prints
`58% used · resets Aug 13, 2026 at 13:11`, so the app *has* the fact and shows
it on the one surface nobody keeps open.

## Concept

Put the weekly reset where the weekly percentage already is: beside its ring's
figures, on both glanceable surfaces.

**Popover** — a second row under "Resets". The metrics block is already a list
of window-scoped facts (tokens this window, messages, cost, resets), so a
"Week resets" row directly beneath the 5-hour one reads without any relabelling
of the existing row, and keeps the vertical order of the two rings above it.

**Widget** — the widget currently renders only 5-hour usage and a burn rate. It
gains a weekly line: percentage and reset together, because a percentage without
its horizon is the ambiguity this spec exists to remove. It replaces nothing;
the burn-rate/staleness line stays.

### Formatting: the two windows need different formats

The 5-hour reset is always within five hours, so `13:11` is unambiguous and
correct. The weekly reset is usually days out, where a bare `13:11` is actively
misleading — it reads as today. So the weekly one carries its day, and drops it
on the day it actually falls:

| When | Popover | Widget |
|---|---|---|
| Today | `13:11` | `13:11` |
| Another day | `Thu 13:11` | `Thu 13:11` |

Abbreviated weekday rather than Settings' full `Aug 13, 2026 at 13:11`: a weekly
window is at most seven days out, so the weekday is unambiguous on its own and
fits a 340pt popover row and a small widget. Settings keeps its longer form —
it is a reference surface with room, not a glance.

This lands as one shared helper (`WeeklyReset.short(_:now:)` in WhipKit) rather
than two copies of a date format, because two copies is how the popover and the
widget drift into disagreeing about the same instant.

### Rejected

- **Put the reset under the ring caption** ("Week / Thu 13:11"). Crowds the
  header, and the caption is the window's *name* — overloading it with an
  instant makes the two rings asymmetric for no gain.
- **A relative time ("in 3 days")**. Vague exactly where precision is cheap, and
  it churns every refresh.
- **Relabel the existing row to "5-hour resets"**. Considered; rejected as churn.
  The row sits in a group already scoped to the 5-hour window ("Tokens this
  window"), and "Week resets" beneath it disambiguates by contrast.
- **Show the weekly reset only when the week is nearly spent.** The horizon is
  what makes the percentage legible; hiding it until things are urgent removes
  it precisely when the user was meant to be pacing.

## Spec

### `Sources/WhipKit/UsageSnapshot.swift`

```swift
/// Short form of the weekly reset, or nil when there is none.
/// Carries its weekday unless it falls today — a bare "13:11" for an instant
/// three days out reads as this afternoon.
func weeklyResetText(now: Date = .now) -> String?
```

- Nil when `officialWeeklyResetAt` is nil.
- Today → `13:11` (`date: .omitted, time: .shortened`).
- Otherwise → `Thu 13:11` (abbreviated weekday + shortened time).
- Lives on the snapshot, next to `menuBarText()`, which is the existing
  precedent for "a string more than one surface renders".

### `Sources/Whip/UsagePopoverView.swift`

- After the existing `Resets` row, when `weeklyResetText()` is non-nil:
  `MetricRow("Week resets", text, "calendar")`.
- `calendar`, not `timer`: two identical icons on adjacent rows makes them
  harder to tell apart, not easier, and the distinction is precisely the point.
- No change to the header, the rings, or any other row.

### `Sources/WhipWidget/WhipWidget.swift`

- Under the `quota(_:)` line, when both `weeklyFraction` and `weeklyResetText()`
  are present: `Text("Week \(pct)% · \(reset)")`, `.caption`, secondary.
- Omitted entirely when either is absent — an account with no weekly window must
  not get an empty row (same rule the popover's `Resets` row already follows:
  "hidden rather than dashed").
- `.systemSmall` is the tight case; the line is ~15 characters at `.caption` and
  fits within the existing padding. Verified by render, not by arithmetic.

### `scripts/ui-preview/main.swift`

The existing fixtures set `officialWeeklyResetAt` for the working, weekly and
resting states, so those renders cover the new rows without new fixtures. The
`noQuota` and `rolledOver` fixtures cover the absent case.

## Acceptance criteria

- [ ] Popover shows a "Week resets" row whenever Claude Code has reported a
      weekly window, directly under "Resets".
- [ ] That row shows `13:11` when the reset is today and `Thu 13:11` otherwise.
- [ ] The row is absent — not dashed, not empty — for a no-plan-quota account
      and for any state with no weekly reading.
- [ ] Widget shows `Week 58% · Thu 13:11` and does not clip at `.systemSmall`.
- [ ] Widget omits the line entirely with no weekly window.
- [ ] The popover's height change is reflected in re-rendered README screenshots,
      both appearances.
- [ ] `make test` passes, with new cases covering `weeklyResetText` today vs.
      another day vs. nil.

## Risks / open questions

- Weekday abbreviation is locale-dependent, which is correct, but a long
  abbreviation in some locales could widen the row. The popover row is a
  `HStack` with a `Spacer`, so it truncates rather than overflowing; the widget
  line is the tighter one and is the reason it gets rendered and looked at.
- One more row makes the popover taller. It was already comfortable at 608px;
  worth confirming the resting and no-quota variants still balance.
