# T1 — Settings shows which build is running, and won't register a throwaway one at login

## Problem

A user reinstalled from a clean checkout at 0.3.0 and reported still getting the
old version. They were right, and Whip gave them no way to find out.

Their machine had five registered copies of `Whip.app` — `/Applications`, two
Xcode `DerivedData` builds (one under the project's former name), and the
`Debug`/`Release` products under `.build/`. Three had login items, two of which
were **enabled** and pointed at development builds:

```
2.com.arcea.Whip  -> ~/Library/Developer/Xcode/DerivedData/Whip-…/Debug/Whip.app
2.Whip            -> ~/Development/projects/whip/.build/…/Release/Whip.app
```

So an old build launched at every login, regardless of what was in
`/Applications`. The second entry had no icon and no developer name in System
Settings, because it pointed at an unsigned build in a directory that `make`
deletes — a login item for an app that no longer exists.

Two distinct defects.

**1. Whip never says which build it is.** Nothing in the popover, Settings or
the menu bar carries a version. Faced with "am I running the new one?", the
honest answer available to the user was to inspect `Info.plist` by hand. An app
whose whole job is to tell you the truth about state should be able to say what
it is.

**2. Whip lets any build register itself at login, including a disposable
one.** `SMAppService.mainApp.register()` registers *whatever bundle is
running*. `make run` opens `.build/…/Release/Whip.app`; toggling "Start Whip at
login" there permanently registers a path that the next `make` deletes. The
toggle looks identical wherever it is used, and the consequence — a permanent
login item pointing into a build directory — is invisible until something like
this investigation.

The user's machine is now clean, but nothing stops it happening again the next
time anyone runs a development build and flips a switch that looks harmless.

## Concept

**Say the version, and refuse the bad registration.**

For (1): a **Version** row in Settings showing `CFBundleShortVersionString` and
`CFBundleVersion`, plus — only when the running bundle is *not* in
`/Applications` — where it is running from. The location is the part that
actually resolves this class of confusion: two builds can share a version
string, and the useful question is not "what version" but "which copy".

For (2): the launch-at-login toggle is disabled when the running bundle is not
installed in an Applications directory, with a caption saying why. Not a
warning after the fact — the toggle simply cannot create the mess.

### Where the version goes

Settings, in a new **About** section at the bottom, rather than the popover. The
popover is a glance surface with a fixed 340pt width and a footer already
carrying four controls; a version there is noise on every open, for a question
asked twice a year. Settings is where someone goes *when* they are asking it.

### Rejected

- **Version in the popover footer.** Crowds the one surface that must stay
  scannable, to answer a rare question.
- **Version in the menu bar.** The menu bar has one number and it is the quota.
- **A full About window.** A macOS accessory app has no app menu, so there is no
  conventional place to open one from, and it would be a window carrying one
  fact.
- **Auto-unregistering stale login items at launch.** Tempting — Whip could
  detect a login item pointing elsewhere and remove it. Rejected: `SMAppService`
  can only unregister the bundle that is running, so Whip cannot remove another
  copy's registration even in principle, and faking it through `sfltool` means
  shelling out to an undocumented tool with a system-wide blast radius.
- **Refusing to run entirely outside `/Applications`.** Hostile to development,
  which is the only way anyone runs Whip today.

## Spec

### `Sources/WhipKit/BuildInfo.swift` (new)

```swift
enum BuildInfo {
    static var version: String        // "0.3.0"
    static var build: String          // "1"
    static var displayVersion: String // "0.3.0 (1)"
    static var bundleURL: URL
    static var isInstalled: Bool      // bundle sits in an Applications directory
    static var locationNote: String?  // nil when installed
}
```

- `version`/`build` read `CFBundleShortVersionString` and `CFBundleVersion`,
  each falling back to `"—"` rather than crashing or printing "Unknown".
- `isInstalled` is true when the bundle path is under `/Applications` or
  `~/Applications`. Checked by path prefix on the standardised URL, not by
  string matching a name.
- `locationNote` is nil when installed, and otherwise the home-relative
  directory holding the bundle — reusing `abbreviatingHomeDirectory()`, so the
  account name never reaches the screen. This is the rule the repo already
  follows for the loop file and transcripts paths.

### `Sources/Whip/SettingsView.swift`

- New **About** section, last in the `Form`:
  - `LabeledContent("Version", BuildInfo.displayVersion)`, monospaced digits.
  - When `BuildInfo.locationNote` is non-nil, a second row naming the location,
    captioned: this build is not the installed one.
- The launch-at-login toggle gains `.disabled(!BuildInfo.isInstalled)` and, when
  disabled, a caption: registering a development build at login would point the
  login item at a directory that `make` deletes.

### `Sources/Whip/LaunchAtLogin.swift`

- `set(_:)` returns early without calling `register()` when
  `!BuildInfo.isInstalled`, setting `failure` to the same explanation. The view
  disables the control, but the guard belongs with the operation — a disabled
  control is a UI state, not an invariant.

### `scripts/ui-preview/main.swift`

- The existing settings fixtures pick this up for free. The renderer is not an
  installed bundle, so `locationNote` is non-nil there and the "not installed"
  presentation gets rendered and looked at by default — which is the state most
  likely to be wrong and least likely to be seen.

## Acceptance criteria

- [ ] Settings shows `0.3.0 (1)` for the installed build.
- [ ] A build run from `.build/` shows the version *and* a home-relative
      location, and no absolute path containing the account name.
- [ ] The launch-at-login toggle is disabled for a non-installed build, with a
      caption saying why.
- [ ] Toggling it on a non-installed build creates no login item even if the
      control is reached programmatically.
- [ ] The installed build's toggle still works, on and off.
- [ ] `make ui` renders both presentations, both appearances.
- [ ] `make test` passes, with cases for `displayVersion` fallbacks and
      `isInstalled` for installed, home-installed and build-directory paths.

## Risks / open questions

- `BuildInfo.isInstalled` treats `~/Applications` as installed, which is a real
  install location — but a login item there is as durable as one in
  `/Applications`, so it is correct.
- Someone who deliberately runs Whip from elsewhere (a symlinked bundle, a
  custom `--prefix`) loses the login-item toggle. `install.sh --prefix` accepts
  any path, so this is reachable. Accepted: the failure it prevents is silent
  and permanent, and the workaround — install to `/Applications` — is the
  documented path.
- This does not remove login items already registered by earlier builds. Nothing
  in-process can; they are removed in System Settings → General → Login Items.
  Worth a line in `docs/troubleshooting.md`.
