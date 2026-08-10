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

## Running the tests

```bash
swift run WhipCoreTests
```

`WhipCore` is the Foundation-only decision layer: loop-state selection,
telemetry reading, settings decoding. It is a Swift package so the suite runs
with the Swift toolchain alone — no Xcode, no XCTest bundle. The tests read the
real `templates/*.md`, so they fail if the shipped instructions drift.

Anything importing SwiftUI, AppKit or WidgetKit stays out of `WhipCore` and is
covered by building the app, which CI does on every push.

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

A scanner runs as a pre-commit hook, a pre-push hook and a CI job. Do not
bypass it with `--no-verify`. Use `example.com` addresses and obviously fake
values in tests and fixtures.

## Pull requests

Keep one change per pull request, explain what you rejected and why, and say
what you actually verified — including anything you could not. "It compiles" is
not verification.
