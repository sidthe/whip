# T1 — The weekly window in the ring

**Tier: T1.** One component, one surface: the ring in the menu-bar popover. No
new data, no decision changes, no file formats.

## Problem

The popover's ring shows the 5-hour window only. The weekly window is already
captured, already governs the loop at its own threshold (95%), and is already
listed as a row — but the one element people actually look at ignores it.

That matters most in the case the rows read past: a comfortable 5-hour figure
and a weekly window nearly gone. The ring says "plenty", and the number that is
about to stop the loop for days is a line of text underneath.

## Concept

Two concentric rings, activity-ring style: the outer one the 5-hour window, the
inner one the week. The centre keeps the 5-hour percentage, because that is the
figure that governs minute to minute and the one the menu bar echoes.

Radius carries the timescale — bigger ring, shorter window — and the existing
rows carry the labels. Colour keeps meaning what it already means: how close
*that* window is to resting the loop. So the weekly ring is calm until 95%,
where it turns to the resting colour, exactly as the outer one does at 85%.

### Approaches rejected

- **A second, separate ring beside the first.** Doubles the header's width in a
  340pt popover and reads as two unrelated dials rather than one budget seen at
  two timescales.
- **One ring, two arcs on the same circle** (split around the circumference).
  Ambiguous: a partial arc already means "this fraction used", so two of them on
  one circle invites reading them as one total.
- **Swapping the ring to weekly when weekly is the tighter constraint.** The
  element would silently change meaning, and the centre figure with it.
- **A bar chart or sparkline.** More precise, and wrong for a glance surface
  where the question is "how much is left", not "how did it get here".

## Spec

`UsageRing` gains a second, optional fraction:

```swift
UsageRing(used: Double?, weekly: Double?, state: LoopState, unlimited: Bool = false)
```

- **Outer ring** — 5-hour. Geometry and tint exactly as today, at 60pt with a
  7pt stroke (was 54/7).
- **Inner ring** — weekly, at 44pt with a 5pt stroke, drawn only when a weekly
  fraction is present. Track in `.quaternary` like the outer one.
- **Inner tint** — `Brand.primary` below the weekly threshold, `Brand.paused` at
  or above it. It does not follow `loopState`: a loop resting on the 5-hour
  window must not paint the weekly ring red when the week is barely touched.
- **Centre** — unchanged: the 5-hour percentage, an em dash when there is none,
  the infinity glyph when there is no plan quota.
- **No plan quota** — no weekly ring; that state has no windows at all.
- **Accessibility** — one label covering both: "62 percent of the 5-hour window
  used, 36 percent of the weekly window used", omitting the second clause when
  there is no weekly figure.

Nothing else moves. The weekly row stays, because the ring shows a proportion
and the row carries the reset date.

## Acceptance criteria

1. With both figures present, two rings are drawn, the outer one longer for a
   higher 5-hour figure and the inner one for a higher weekly figure.
2. With no weekly figure, exactly one ring is drawn and the header is the same
   size as with two.
3. A weekly figure at or above 95% draws the inner ring in the resting colour
   while the loop is still working on a comfortable 5-hour window.
4. A loop resting on the 5-hour window does not tint the weekly ring red.
5. In the no-plan-quota state the ring is unchanged from today: complete, green,
   infinity glyph, no inner ring.
6. The accessibility label names both figures.
7. Verified by screenshot in at least: both windows healthy, weekly nearly gone,
   5-hour spent, and no plan quota.

## Risks / open questions

- **Two rings in 60pt is close to the limit of what reads at a glance.** If the
  inner ring is hard to distinguish at small sizes, the fallback is dropping the
  centre figure rather than shrinking the rings further.
- **The widget keeps one ring** — it has no ring at all today, and giving the
  glance surface a second figure it cannot label is a separate question.
