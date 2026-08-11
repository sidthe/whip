# Troubleshooting

## The quota says "Last seen 7h ago" and won't update

Working as intended, and the message is the diagnosis: the statusline bridge
only runs while a Claude Code session is alive. Between sessions the file
freezes and Whip refuses to present the frozen number as current.

Send one Claude message. The figure refreshes within seconds.

If it never refreshes while Claude *is* running:

```bash
# 1. Is the bridge wired up?
jq '.statusLine' ~/.claude/settings.json

# 2. Is settings.json valid at all? Invalid JSON makes Claude Code silently
#    ignore the entire file — including your hooks.
jq -e . ~/.claude/settings.json >/dev/null && echo valid || echo INVALID

# 3. Is the bridge executable and does jq exist?
test -x ~/.claude/whip-statusline.sh && echo executable || echo "not executable"
command -v jq >/dev/null && echo "jq present" || echo "jq MISSING — brew install jq"

# 4. Does the bridge work when fed a payload by hand?
echo '{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":9999999999}}}' \
  | ~/.claude/whip-statusline.sh
```

That last command should print `5h: 42%` and write `~/.claude/whip-rate-limits.json`.

## Whip says the window "has rolled over" and shows no percentage

Claude Code keeps reporting the previous 5-hour window for a while after a new
one starts — observed at 75 minutes. The capture is seconds old, so freshness
cannot catch it; the giveaway is that the reset instant it arrives with has
already passed. Rather than print that percentage as if it described now, Whip
withholds it and says what it is waiting for. The loop keeps working throughout.

It clears itself on the first reading of the new window. Nothing to do.

## Whip is resting and the percentage is gone

Also intended. Whip rested because the window was spent, Claude stopped, and
with no session running nothing refreshes the reading. The percentage is
withheld once it is more than 15 minutes old — but the *rest* continues, because
usage cannot have fallen inside a window that is still running. The popover says
what it is holding: "5-hour quota was at 100% 20m ago — resting until 19:49".

Work resumes by itself at that time. To override sooner, turn off **Manage the
loop file** in Settings, or give the repository its own `.claude/loop.md`.

## Whip says "No plan quota" and never shows a percentage

Also working as intended. Claude Code publishes 5-hour and weekly windows only
for Claude plan accounts; a session billed through the Anthropic API has none,
so there is no percentage to show and no window for Whip to guard. The loop
keeps working until you turn it off.

To confirm which one Whip thinks you are:

```bash
jq '.quota_source' ~/.claude/whip-rate-limits.json   # "subscription" or "none"
```

If that says `none` and you *are* on a plan, the usual cause is an
`ANTHROPIC_API_KEY` or `ANTHROPIC_AUTH_TOKEN` exported in the shell Claude Code
was started from — in which case Claude Code really is billing that key, and
Whip is right. Check with:

```bash
env | grep -c -E '^(ANTHROPIC_API_KEY|ANTHROPIC_AUTH_TOKEN)='
```

## The loop file isn't changing

```bash
head -6 ~/.claude/loop.md              # what does it currently say?
log show --last 1h --predicate 'subsystem == "com.sidthe.Whip"' --info
```

Then check, in order:

- **Is Whip running?** It is a menu-bar app with no Dock icon. Look for the mark
  in the menu bar. If it is not running, nothing maintains the file.
- **Is management switched off?** Settings → *Manage `~/.claude/loop.md`*.
- **Does the repository have its own file?** Claude Code reads
  `<cwd>/.claude/loop.md` first and only falls back to the global one. A
  project-level file silently wins.
- **Is the file writable?** `ls -l ~/.claude/loop.md`.

## Claude keeps working after I paused it

A tick already in flight cannot be interrupted by changing a file — it finishes.
The pause applies from the *next* tick.

If it persists beyond one tick, check that the loop is reading the file you
think it is (the project-level override above).

## Whip rested the loop and never woke it up

If Whip is quit or the Mac reboots while the file says resting, nothing is left
to rewrite it. The resting file therefore tells Claude to ignore it once the
stated reset time has passed, so a loop recovers on its own — but the app should
be running for the quota to be tracked at all.

Enable **Launch at login** in Settings.

## "Whip would like to access data from other apps"

You are building with an App Group configured. Reaching into
`~/Library/Group Containers` trips that macOS prompt, and it reappears whenever
the code signature changes — every build, in development.

This is expected during development and is not a bug: the grant is tied to the
code signature, and every rebuild produces a new one. An installed signed build
prompts once.

The group is on by default because the widget cannot read anything without it.
Clear `WHIP_APP_GROUP` in `project.yml` and both files under `Supporting/` to
trade the widget away and never see the prompt. See
[configuration](configuration.md).

## The widget shows nothing, or "Failed to load widget"

**Do not run the `WhipWidget` scheme directly.** Xcode launches its WidgetKit
Simulator, which is not a supported host for a macOS widget and typically fails
with `WidgetDocument.Error error 5`. Run the **Whip** scheme instead, then add
the widget from the gallery: right-click the desktop (or open Notification
Centre) → Edit Widgets → Whip.

**The build must be signed.** An unsigned build gets an ad-hoc signature with no
entitlements, which means:

- the App Group is stripped, so the widget can read nothing the app writes, and
- WidgetKit never registers the extension, so it does not appear in the gallery
  at all.

Check what you have:

```bash
codesign -d --entitlements - "/Applications/Whip.app/Contents/PlugIns/Whip Widget.appex"
pluginkit -mAvvv -p com.apple.widgetkit-extension | grep -i whip
```

The first should list `com.apple.security.application-groups`; the second should
find the extension. If the entitlements are empty or nothing is registered,
rebuild with a signing identity — `./scripts/install.sh` picks one up
automatically, and says which it used.

You need an Apple Development identity for this. Open Xcode → Settings →
Accounts and sign in; a free Apple ID is enough. Without one the app still works
fully — only the widget is unavailable.

**The app must have been launched from where it is installed.** Widget
registration happens through LaunchServices, so a bundle sitting in DerivedData
is not discovered. Install it to `/Applications` and open it once.

## The build fails with "future Xcode project file format"

Your Xcode is older than the project format XcodeGen emits. Install Xcode 16.3
or newer and point the command line tools at it:

```bash
sudo xcode-select -s /Applications/Xcode.app
```

## Resetting everything

```bash
./scripts/uninstall.sh    # app, bridge, setting, state, loop file
```

`~/.claude/projects` and your repositories are never touched.


## An old version keeps starting

Check which build is running: **Settings → About**. It shows the version, and —
when the running copy is not the one in Applications — where it actually is.

If an old build starts at login, the cause is a stale login item. Whip's
"Start Whip at login" registers *whatever bundle is running*, so a development
build that was launched from `.build/` or from Xcode can leave a permanent entry
pointing into a build directory. Once that directory is deleted the entry has no
icon and no developer name, and Whip cannot remove it — `SMAppService` can only
unregister the bundle that is running.

Remove them by hand:

**System Settings → General → Login Items → Open at Login.** Delete every Whip
entry except the one for `/Applications/Whip.app`, then confirm in Settings →
About that the version is the one you installed.

Builds from 0.3.0 onwards refuse to register a login item unless they are
running from Applications, so this cannot accumulate again.
