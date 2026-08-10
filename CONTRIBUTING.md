# Contributing

## Getting set up

Xcode 16.3 or newer — XcodeGen emits the current project format and earlier
Xcode versions cannot open it.

```bash
brew install xcodegen
xcodegen generate
open Whip.xcodeproj
```

The `.xcodeproj` is generated from `project.yml` and is not committed. Change
targets, bundle identifiers or build settings in `project.yml` and regenerate —
edits made in Xcode's project editor will be lost.

The two schemes, **Whip** and **WhipWidget**, are generated from `project.yml`
as well. If the scheme dropdown ever shows only one of them, the project is
stale: regenerate and reopen it. Do not recreate the scheme in Xcode — the next
`xcodegen generate` decides what exists.

## Running the tests

```bash
make test        # WhipKit suite + the statusline bridge
make check       # the above, plus the secret/PII scan
```

`WhipKit` is the Foundation-only domain layer: loop-state selection, telemetry
reading, transcript scanning, settings. It is a Swift package so the suite runs
with the Swift toolchain alone — no Xcode, no XCTest bundle. The tests read the
real `templates/*.md`, so they fail if the shipped instructions drift.

Half the product is bash, and its failure modes are silent, so
`scripts/test-statusline.sh` exercises the bridge the way Claude Code does —
every input shape must exit 0, because a non-zero exit makes Claude Code treat
the statusline as broken.

Anything importing SwiftUI, AppKit or WidgetKit stays out of `WhipKit`; CI
enforces that with a grep, and covers the UI layer by building the app.

## Layout

| | |
|---|---|
| `Sources/WhipKit` | Foundation-only domain layer. Everything decidable lives here, and everything here is testable. |
| `Sources/Whip` | SwiftUI + AppKit. The menu bar, popover and settings. No decisions. |
| `Sources/WhipWidget` | The WidgetKit extension. |
| `templates/` | What Claude actually reads. Bundle resources, and the only copies. |
| `scripts/` | Install, uninstall, the statusline bridge, the icon generator. |

## Things worth knowing before changing behaviour

**Unknown quota must never rest.** Missing or stale telemetry always yields the
working state. The bridge only runs while a Claude session is alive, so "no
data" is the normal condition between sessions — resting on it would mean the
loop can never restart itself.

**Never present an unaged number as current.** Every reading carries
`capturedAt`, and anything older than `OfficialRateLimitState.maximumAge` is
reported as stale, not shown as live.

**Whip writes one file outside its own container:** `~/.claude/loop.md`. It must
not write into a repository the user is working on. That was an earlier design
and it put app-specific files into codebases that had nothing to do with it.

**The two loop templates are the product.** `templates/loop-active.md` and
`templates/loop-resting.md` are what Claude actually reads, and they ship as
bundle resources — they are the only copies. Do not duplicate their text into
Swift.

## No secrets, no personal data

A scanner runs as a CI job on every push, and as local git hooks once you
install them — `.git/hooks` is not cloned, so a fresh checkout has CI only:

```bash
./scripts/install-hooks.sh
```

Do not bypass it with `--no-verify`. Use `example.com` addresses and obviously
fake values in tests and fixtures.

## Pull requests

Keep one change per pull request, explain what you rejected and why, and say
what you actually verified — including anything you could not. "It compiles" is
not verification.
