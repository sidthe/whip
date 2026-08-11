# T1 — Drop the back-compatibility baggage 0.4.0 does not owe anyone

## Problem

0.1.0 through 0.3.0 shipped in two days and nobody ran them. Whip nonetheless
carries code and documentation whose only purpose is to serve users of those
releases:

- `MonitorSettings.load()` folds two version-specific price keys forward
  (`claude-sonnet-4` → `claude-sonnet`, `claude-opus-4` → `claude-opus`) from a
  settings blob nobody has.
- `docs/troubleshooting.md` explains how to remove stale login items by hand — a
  situation only reachable by a build older than 0.4.0, which refuses to create
  one.
- `docs/configuration.md` and `MonitorSettings` justify current behaviour by
  what earlier versions did.
- `docs/roadmap.md` opens its "Next" section with a paragraph of news about work
  finished days ago.

None of it is wrong. All of it is weight: a reader has to determine that a
migration is dead before ignoring it, and instructions for an impossible state
teach a reader that the docs describe a different program than the one they have.
Compatibility code is also the kind that never gets deleted — every month it
survives makes it look more load-bearing.

**0.4.0 is the first release with a user.** Nothing before it is owed anything.

## Concept

Delete what exists only for pre-0.4.0 installs. Keep what happens to mention
history while explaining something still true.

The distinction that decides each case: **does removing this lose a reason?**

- A migration for a blob nobody has loses nothing — delete.
- Instructions for a state that can no longer occur lose nothing — delete.
- `SnapshotStore`'s comment about the permission prompt reads as history but is
  the reason the App Group is opt-in and team-prefixed. Deleting it invites
  someone to undo the fix. **Keep.**
- `MILESTONES.md`'s M1/M2 retrospectives are the record that criterion 5 went
  unmet for two milestones. That is the document's job. **Keep.**

### Rejected

- **Deleting the 0.1.0–0.3.0 changelog entries, tags and GitHub releases.** The
  most literal reading of "0.4.0 is the real first release", and out of scope
  here: those tags are published, deleting them breaks any clone that fetched
  them, and a changelog that omits releases which demonstrably exist is less
  honest than one that includes them. Raised separately — it is the user's call,
  not a cleanup.
- **Removing `MonitorSettings.init(from:)`'s per-field fallback.** It reads like
  back-compat and is not: it stops one unrecognised or renamed key reverting
  every other setting, which is a property worth having at any version. Only its
  comment, which dates itself to 0.3.0, changes.

## Spec

### `Sources/WhipKit/MonitorSettings.swift`

- Delete the legacy price-key fold-forward loop in `load()`. `load()` becomes
  decode-or-defaults, with no post-processing.
- Reword the `pauseThresholds` decode comment: the per-field fallback exists so
  an unknown or missing key cannot revert unrelated settings, not because 0.3.0
  added a key.

### `Tests/main.swift`

- Delete the case asserting the legacy keys fold forward.
- Rename the "a 0.2.0 settings blob…" case to describe the property it actually
  tests: a settings object missing a key decodes with that key's default and
  keeps the rest.
- Update `expectedChecks`.

### `docs/troubleshooting.md`

- Delete the manual login-item removal instructions.
- Keep a short note that Settings → About names the running build and its
  location — still true, still useful to anyone running a build from `.build/`,
  and not about any past version.

### `docs/configuration.md`

- Delete "Whip shipped that way through 0.2.0." The paragraph's point is why the
  team-id prefix is load-bearing; the historical aside adds nothing.

### `docs/roadmap.md`

- Delete the "Done since this list was written" paragraph and the publication-audit
  anecdote that follows it. Both are finished work reported as news in a
  forward-looking document.

## Acceptance criteria

- [ ] No code path in `Sources/` exists solely to read data written by a version
      before 0.4.0.
- [ ] No document instructs the reader to repair a state only a pre-0.4.0 build
      could create.
- [ ] `make test` passes with `expectedChecks` updated to the new total.
- [ ] Settings still loads correctly from an existing blob, and a blob missing a
      key still decodes with that key's default and keeps the rest — the
      property the deleted test's neighbour covers.
- [ ] `MILESTONES.md` and `SnapshotStore`'s rationale comments are untouched.

## Risks / open questions

- Anyone who did install 0.1–0.3 and customised a price under the old key silently
  gets the default price for that model. The cost estimate is explicitly
  non-load-bearing — it "affects nothing but the cost figure, never the loop" —
  and the population is zero.
- **Open:** whether to delete the 0.1.0–0.3.0 tags, GitHub releases and changelog
  entries so 0.4.0 is the first release in the record as well as in practice.
  Destructive and published; not done here.
