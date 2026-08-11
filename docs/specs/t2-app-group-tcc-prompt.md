# T2 — Whip asks for file permission on every launch

Issue: [#35](https://github.com/sidthe/whip/issues/35)

**Tier: T2.** Spans build configuration (`project.yml`), both entitlement
files, the install script, `SnapshotStore`'s contract and the docs — and it
changes where user data lives. Not T3: no new subsystem, and the fallback path
it relies on already exists and is already tested.

## Problem

Every launch of Whip raises **"Whip would like to access data from other
apps."** Confirmed by the reporter as per-launch, not per-reinstall — so the
signature-churn explanation currently written into the code is not the cause.

`SnapshotStore.containerDirectory()` calls
`containerURL(forSecurityApplicationGroupIdentifier:)`, which touches
`~/Library/Group Containers`. macOS 14+ protects that path behind the
`kTCCServiceSystemPolicyAppData` service. That much `SnapshotStore` already
documents. What it gets wrong is the repetition — it claims the prompt appears
"on every build whose signature has changed, which during development is every
build", which would mean a user who installs once is asked once. That is not
what happens, and the wrong explanation is why this was filed as expected
behaviour rather than as a defect.

Two real causes, both verified on the installed bundle.

**1. The App Group identifier has no Team ID prefix.**

```
project.yml:28   WHIP_APP_GROUP: group.com.<old-prefix>.Whip
```

Whip is **not sandboxed** — neither entitlements file contains
`com.apple.security.app-sandbox`. Apple requires a non-sandboxed macOS app's
App Group identifier to begin with its Team ID. Ours does not. Beside a
correctly-formed third-party container on the same machine:

```
~/Library/Group Containers/<TEAMID>.groups.com.apple.podcasts   team-prefixed
~/Library/Group Containers/group.com.<old-prefix>.Whip                   ours
```

Unprefixed, the container is not recognised as one the app owns, so each access
is judged as reaching into another app's data — which is exactly what the
dialog says. It works once granted, which is why it shipped.

**2. The installed build carries a debug entitlement.**

```
$ codesign -d --entitlements - /Applications/Whip.app
  com.apple.security.get-task-allow => true
```

`install.sh` builds Release but signs with an automatic *development* identity,
and Xcode injects `get-task-allow` with it. TCC will not hold a grant for a
debuggable binary: a process that can be attached to cannot be trusted to
remain the thing that was granted access. This is what makes the prompt recur
per launch rather than per signature.

## Concept

Fix both causes. Either alone leaves the prompt: an unprefixed group keeps
raising the dialog, and a prefixed group whose grant cannot persist keeps
raising it too.

### The bundle identifier is renamed at the same time

`com.<old-prefix>.*` carries the maintainer's surname, and it is the prefix of the App
Group this spec is already rewriting. Renaming it later would mean charging
users a second identity change — a second permission prompt and a second
settings reset — for something that can be folded into this one. So the whole
prefix moves to `com.sidthe` here:

| | Before | After |
|---|---|---|
| App | `com.<old-prefix>.Whip` | `com.sidthe.Whip` |
| Widget | `com.<old-prefix>.Whip.Widget` | `com.sidthe.Whip.Widget` |
| Log subsystem | `com.<old-prefix>.Whip` | `com.sidthe.Whip` |
| App Group | `group.com.<old-prefix>.Whip` | `$(DEVELOPMENT_TEAM).group.com.sidthe.Whip` |

`LICENSE` keeps the maintainer's name, which is what an MIT copyright line is
for and is not affected by this.

**A bundle identifier is an identity, and changing it discards what was keyed
to it.** `UserDefaults.standard` is that identity's domain, so every stored
setting is left behind: both thresholds, the transcripts path, the price table,
the forced-rest switch, the first-run marker.

**No migration is written for this, deliberately.** A first draft of this spec
carried one — copy the owned keys from the old suite on first launch, once,
behind a marker. It was removed for three reasons:

- **It buys almost nothing.** The first public release was 2026-08-10, one day
  before this change. The thresholds it would most protect are themselves
  unreleased. The realistic loss for a real user is a customised transcripts
  path or price table, and one extra first-run adoption prompt.
- **It costs permanently.** ~70 lines plus tests, meaningful for exactly one
  version transition and dead weight forever after — and migration code is
  precisely the kind that is never deleted.
- **It reintroduces what the rename removes.** The migration must name the old
  identifier in a tracked, public file, which is the string this rename exists
  to stop baking into the app's identity.

The cost is stated in `CHANGELOG.md` instead: 0.3.0 resets settings, and anyone
who had customised them should re-check them once. A one-line note beats a
permanent code path for a one-day-old release.

`uninstall.sh` does not name the old identifiers either. It was drafted that way
— a script cleaning up files earlier versions put on disk is a defensible place
for them — but 0.1 and 0.2 have a single known user, whose machine is cleaned up
by hand once. Carrying the strings forever to serve nobody is the same trade the
migration lost.

### The group identifier becomes a build-time value

The Team ID is not ours to hard-code — it differs per contributor, and putting
one developer's team into a tracked file makes every other clone fail to build.
So `WHIP_APP_GROUP` is derived rather than literal:

```
WHIP_APP_GROUP: $(DEVELOPMENT_TEAM).group.com.sidthe.Whip
```

Both entitlement files stop hard-coding the string and use `$(WHIP_APP_GROUP)`,
which Xcode expands in entitlements plists. The identifier then lives in exactly
one place, which is what `project.yml`'s comment already claimed and the two
`.entitlements` files quietly contradicted.

### The empty-team case must produce no group at all, not a broken one

`install.sh --unsigned`, and any build with no `DEVELOPMENT_TEAM`, expands the
above to `.group.com.sidthe.Whip` — a leading dot, and not a valid identifier.
Left alone, `Info.plist` would advertise it, `SnapshotStore` would ask for it,
and the app would be back to prompting for a container it can never own.

So `install.sh` passes `WHIP_APP_GROUP` explicitly instead of relying on the
default:

| Path | `WHIP_APP_GROUP` |
|---|---|
| signed (team known) | `$team.group.com.sidthe.Whip` |
| `--unsigned`, or no team found | *empty* |

Empty is already a supported, tested state: `SnapshotStore.appGroupIdentifier`
trims and returns nil, `containerDirectory()` falls back to Application
Support, and no prompt can occur. This is the existing opt-out, now reached
automatically by the builds that cannot use a group rather than left to produce
an invalid one.

### Dropping the debug entitlement

`CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` on the Release configuration. That is
the setting that controls `get-task-allow` injection; nothing else in the build
wants it. The cost is that a Release build cannot be attached to by a debugger,
which is correct for a build being installed into `/Applications`.

### Rejected

- **Hard-code the maintainer's Team ID.** Every other contributor's build
  breaks, and it puts an account identifier into a public tracked file.
- **Sandbox the app.** The proper fix in Apple's terms, and not viable: Whip
  reads `~/.claude`, which the sandbox blocks without a user-selected-file
  entitlement and a folder picker at first run. That is a different, larger
  change to how quota is read.
- **Drop the App Group entirely.** Removes the prompt completely and is already
  the documented escape hatch, but trades the widget away permanently — a
  sandboxed extension has its own container and cannot read Application
  Support. Kept as the opt-out, not adopted as the default.
- **Share the snapshot some other way** (Darwin notifications, a shared
  keychain item, `NSUserDefaults` suite). All either need the same group
  container underneath or cannot carry the payload.
- **Ship a `.pkg` with a stable Developer ID signature.** Would make the grant
  persist properly, but requires a paid distribution certificate and does
  nothing for anyone building from source, which is everyone today.

## Spec

### `project.yml`

- `WHIP_APP_GROUP: $(DEVELOPMENT_TEAM).group.com.sidthe.Whip`, with its comment
  rewritten: the prompt is a consequence of a *non-team-prefixed* group for a
  non-sandboxed app, and setting this to `""` remains the opt-out.
- Release configuration gains `CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` for both
  targets.

### `Supporting/Whip.entitlements`, `Supporting/WhipWidget.entitlements`

- The literal `group.com.<old-prefix>.Whip` becomes `$(WHIP_APP_GROUP)` in both.
- The comment in `Whip.entitlements` is updated to point at `project.yml` as the
  single definition, rather than describing a value it no longer contains.

### The bundle rename, file by file

`project.yml` (`bundleIdPrefix`, both `PRODUCT_BUNDLE_IDENTIFIER`),
`Sources/WhipKit/Logging.swift` (subsystem), both `.entitlements`,
`scripts/uninstall.sh` (container path and `defaults delete`, both old and new),
`docs/configuration.md`, `docs/troubleshooting.md`, and
`.github/ISSUE_TEMPLATE/bug_report.md` (the `log show` predicate users are asked
to paste).

### `scripts/install.sh`

- Signed path passes `WHIP_APP_GROUP="$team.group.com.sidthe.Whip"`.
- Unsigned path passes `WHIP_APP_GROUP=""`.
- The existing warning for "no signing identity found" gains a sentence: without
  a team there is no App Group, so the widget shows a placeholder — which is
  what already happens, now stated rather than discovered.

### `Sources/WhipKit/SnapshotStore.swift`

- The doc comment's claim about signature churn is replaced with the real
  cause. This is the one file a future reader will consult before touching any
  of this, and it currently teaches the wrong lesson.

### `docs/configuration.md`

- The table at line 100 lists `group.com.<old-prefix>.Whip` and "once per signature".
  Both are now wrong. Replaced with the team-prefixed form and "once".

### Migration

None. The snapshot is rewritten every refresh, so the new container populates
within one interval and nothing is carried across. Settings reset — see above.

The old containers and preferences domain are left on disk by this change and
are not removed by any script. Nothing reads them, they are inert, and the one
machine that has them is cleaned up by hand.

## Acceptance criteria

- [ ] After a fresh `make install` and a single grant, Whip launches repeatedly
      with no prompt. Verified across at least three launches, including one
      after a reboot.
- [ ] `codesign -d --entitlements -` on the installed app shows the
      team-prefixed group and **no** `get-task-allow`.
- [ ] `~/Library/Group Containers/<TEAM>.group.com.sidthe.Whip` exists and
      contains `usage-snapshot.json`.
- [ ] The widget still reads what the app writes.
- [ ] A contributor with a different Team ID builds and installs without editing
      any tracked file.
- [ ] `install.sh --unsigned` builds, installs, never prompts, and the app falls
      back to Application Support — confirmed by the snapshot appearing there.
- [ ] `make test` passes.
- [ ] No tracked file contains a literal Team ID.
- [ ] No tracked file outside `LICENSE` contains the old `com.arcea` prefix.
- [ ] Upgrading resets settings to defaults, and `CHANGELOG.md` says so.
- [ ] `uninstall.sh` removes the current container and preferences domain, and
      names no former identifier.

## Risks / open questions

- **`CODE_SIGN_INJECT_BASE_ENTITLEMENTS: NO` with automatic provisioning is the
  uncertain step.** A development provisioning profile may still require
  `get-task-allow`, in which case signing fails outright rather than producing a
  cleaner binary. If it does, the fallback is to accept the entitlement and
  verify whether the team prefix alone is enough — cause 1 may dominate.
- **Whether the prefix alone fixes it is not yet proven.** TCC's decision cannot
  be observed directly (`TCC.db` is SIP-protected), so this is reasoned from
  Apple's documented requirement rather than measured. The verification step is
  therefore empirical: install, grant once, relaunch repeatedly, and watch
  `log stream --predicate 'subsystem == "com.apple.TCC"'`.
- **Existing users are prompted once more** after upgrading, because the
  container path changes. Acceptable, and worth a line in the changelog so it
  does not read as the bug persisting.
- The reporter's grant history for the old identifier stays in TCC and cannot be
  cleaned up from here; `tccutil reset SystemPolicyAppData com.<old-prefix>.Whip` is
  the manual escape hatch if the state is confusing during testing.
