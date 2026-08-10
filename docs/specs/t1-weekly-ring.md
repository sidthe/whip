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

**Revised after the first build shipped.** It went out as two concentric rings,
and seeing it in place settled the question the spec had guessed at: there is
room in a 340pt popover for two dials side by side at full size, and side by
side is better. Each dial then carries its own figure in its own middle. Nested,
only the outer one could — the inner arc had to be read against a number that
was not its own, which is exactly the confusion the feature exists to remove.

So: two rings, side by side, each with its percentage in the centre and its
window named underneath. The caption is what makes the pair legible now that
radius no longer encodes the timescale. Colour keeps meaning what it always
meant: how close *that* window is to resting the loop. The weekly ring is calm
until 95%, where it turns to the resting colour, as the 5-hour one does at 85%.

The two quota rows go with the change. Each ring now prints its own figure, and
"62% used" two centimetres under a ring reading 62% is the same number twice.

### Approaches rejected

- **Two concentric rings** — what shipped first, and superseded above.
- **One ring, two arcs on the same circle** (split around the circumference).
  Ambiguous: a partial arc already means "this fraction used", so two of them on
  one circle invites reading them as one total.
- **Swapping the ring to weekly when weekly is the tighter constraint.** The
  element would silently change meaning, and the centre figure with it.
- **A bar chart or sparkline.** More precise, and wrong for a glance surface
  where the question is "how much is left", not "how did it get here".

## Spec

`UsageRing` becomes one dial, used twice:

```swift
UsageRing(fraction: Double?, caption: String, tint: Color,
          unlimited: Bool = false, accessibilityWindow: String)
```

- **Geometry** — 54pt across with a 6pt stroke, track in `.quaternary`, the
  figure in the centre, the caption ("5-hour", "Week") beneath in `.caption2`
  secondary.
- **Centre** — the window's own percentage, an em dash when there is no reading,
  the infinity glyph when there is no plan quota.
- **5-hour tint** — the loop's colour, as before: green working, blue at or
  above 85% and still working, red resting, grey unmanaged.
- **Weekly tint** — `Brand.primary` below 95%, `Brand.paused` at or above it. It
  does not follow `loopState`: a loop resting on the 5-hour window must not
  paint the week red when the week is barely touched.
- **Weekly dial** — drawn only when a weekly fraction is present.
- **No plan quota** — one dial, complete and green with the infinity glyph, and
  **no caption**: naming a 5-hour window under a ring that means "no limit"
  contradicts it.
- **Accessibility** — one label per dial, naming its own window: "62 percent of
  the 5-hour window used".
- **The 5-hour and weekly rows are removed** from the popover, now that each
  figure is printed inside its own dial. The reset row stays; it is the only
  place the popover states a time.

## Acceptance criteria

1. With both figures present, two dials are drawn side by side, each showing its
   own percentage in its own centre.
2. With no weekly figure, exactly one dial is drawn.
3. A weekly figure at or above 95% draws the weekly dial in the resting colour
   while the loop is still working on a comfortable 5-hour window.
4. A loop resting on the 5-hour window does not tint the weekly dial red.
5. In the no-plan-quota state there is one dial, complete and green with the
   infinity glyph and no caption.
6. Each dial's accessibility label names the window it describes.
7. Verified by screenshot in at least: both windows healthy, weekly nearly gone,
   5-hour spent, and no plan quota.

## Risks / open questions

- **The header is now the popover's widest fixed element.** Two 54pt dials, the
  gaps and the title come to roughly 210pt of 308pt usable. A third window, if
  Claude Code ever reports one, does not fit this layout.
- **The percentages left the rows.** Anyone who read them there has to read the
  dials instead. The figures are identical and one glance closer; the loss is
  that they no longer sit in a scannable column with the token and cost figures.
- **The widget keeps no ring at all** — giving the glance surface a second
  figure it has no room to label is a separate question.
