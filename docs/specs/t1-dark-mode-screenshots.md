# T1 — README screenshots are invisible on GitHub dark

## Problem

Every screenshot in `README.md` is rendered with a **transparent** background:

```
docs/assets/screenshot-popover.png        hasAlpha: yes
docs/assets/screenshot-popover-weekly.png hasAlpha: yes
docs/assets/screenshot-popover-resting.png hasAlpha: yes
docs/assets/screenshot-popover-no-quota.png hasAlpha: yes
docs/assets/screenshot-settings.png       hasAlpha: yes
docs/assets/screenshot-widget.png         hasAlpha: yes
```

The views were rendered under the light appearance, so their text is near-black
and their chrome is drawn with low-contrast greys — but nothing was drawn behind
them. A reader on GitHub with dark mode on therefore sees near-black text
composited straight onto GitHub's near-black page: the two coloured quota rings
survive, everything else disappears. The README's central "here is what Whip
looks like" moment reads as two floating arcs.

This is roughly half of GitHub's traffic, and it hits the one artefact whose
whole job is to be looked at.

Cause: `scripts/ui-preview/main.swift` draws the popover and settings views
through `NSHostingView.cacheDisplay(in:to:)` without a backing colour. The three
widget renders already work around it locally with
`.background(Color(nsColor: .windowBackgroundColor))` — the workaround was never
generalised, and the README-bound renders never got it.

## Concept

Two things are wrong and each needs its own fix.

**1. Opaque background.** The renderer must paint the window background behind
every view before caching the bitmap. Applied inside `render` rather than at
each call site, so a new screenshot cannot be added without it — that omission
is exactly how this bug arrived.

**2. A dark variant per screenshot.** An opaque light card on a dark page is
legible but wrong: Whip is a macOS menu-bar app, its users overwhelmingly run
dark, and the README would be showing an appearance most readers never see. The
renderer sets `NSAppearance(named: .darkAqua)` and emits a second `-dark.png`
for every render, and the README selects between them with `<picture>` +
`prefers-color-scheme` — the pattern the repo already uses for the wordmark at
the top of the file.

### Rejected

- **Flatten the existing PNGs onto white** (`sips`/ImageMagick composite). One
  command, fixes legibility, and leaves the generator still producing broken
  output — the next `make ui` re-introduces the bug. It also can't produce a
  dark variant, since the pixels were rendered light.
- **A light border/padding wrapper in the README.** CSS is stripped by GitHub's
  markdown sanitiser; only `<picture>`/`<img>` attributes survive.
- **Screenshot the running app instead.** Needs Screen Recording permission and
  a real quota state to reproduce, which is precisely why the offscreen
  renderer exists.
- **Dark only, no light variant.** Symmetrical version of the same bug.

## Spec

### `scripts/ui-preview/main.swift`

- `render(_:size:to:)` gains an `appearance: NSAppearance.Name` parameter and,
  before caching, wraps the view in
  `.background(Color(nsColor: .windowBackgroundColor))` and sets that appearance
  on both the window and the hosting view so SwiftUI's semantic colours resolve
  against it.
- `render` and `renderFitting` each write **two** files per call: `<name>.png`
  under `.aqua` and `<name>-dark.png` under `.darkAqua`.
- `renderFitting` measures its fitting height separately per appearance — text
  metrics can differ — so neither variant is clipped or padded.
- The three widget call sites drop their now-redundant local `.background(…)`.

### `README.md`

Each of the six screenshot `<img>` tags becomes:

```html
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/<name>-dark.png">
  <img src="docs/assets/<name>.png" width="…" alt="…">
</picture>
```

`width` and `alt` stay on the `<img>`, unchanged. The four popover shots inside
the comparison table keep their table cells.

### `docs/assets/`

Six new `*-dark.png` files alongside the six existing ones, and all six existing
ones re-rendered so they are opaque.

## Acceptance criteria

- [ ] `sips -g hasAlpha` reports **no** alpha channel, or a fully opaque one, for
      all twelve `docs/assets/screenshot-*.png`.
- [ ] Every `-dark.png` has a dark window background and light text; every
      light-named file has a light background and dark text.
- [ ] `README.md` contains no bare `<img src="docs/assets/screenshot-…">` — each
      is wrapped in a `<picture>` with a dark `<source>`.
- [ ] Rendered README preview at GitHub dark shows every screenshot fully
      legible: percentages, row labels, values, and the "Autonomous Loop" toggle
      are all readable, not just the rings.
- [ ] Same check at GitHub light.
- [ ] `make ui` regenerates all twelve without manual post-processing.
- [ ] `make test` still passes (the renderer is not covered by tests, but it
      compiles the same sources).

## Risks / open questions

- `cacheDisplay(in:to:)` honouring `NSAppearance` on the hosting view is the
  load-bearing assumption. If dark renders come out light, the fallback is
  wrapping each render in `NSAppearance.performAsCurrentDrawingAppearance`.
- Repo weight: twelve PNGs instead of six, roughly +400 KB. Acceptable for the
  README's primary content.
- The popover in the running app sits on a translucent material, not
  `windowBackgroundColor`. The screenshots will therefore be very slightly
  flatter than reality — the same compromise the widget renders already make.
