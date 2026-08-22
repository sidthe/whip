<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/whip-lockup-dark.svg">
    <img src="docs/assets/whip-lockup-light.svg" alt="Whip — Automation, harnessed." width="320">
  </picture>
</p>

<p align="center">
  <strong>Whip decides when your coding agent works and when it rests.</strong><br>
  A macOS menu-bar app that watches Claude Code and Codex quota and switches autonomous work on and off for you.
</p>

<p align="center">
  <a href="https://github.com/sidthe/whip/actions/workflows/tests.yml"><img alt="Tests" src="https://github.com/sidthe/whip/actions/workflows/tests.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-1a73e8"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-202124">
  <img alt="Local privacy boundary" src="https://img.shields.io/badge/privacy-local--only-1e8e3e">
</p>

---

## The problem

You leave Claude Code running on a loop. It burns through your 5-hour quota, hits
the wall, and then keeps waking up every few minutes to discover there is nothing
left — or worse, spends the last of a window you wanted for yourself.

Whip puts a rein on it.

```
  Claude Code ──▶ statusline bridge ──▶ ~/.claude/whip-rate-limits.json
                                                   │
                                                   ▼
                                        ┌──────────────────┐
                                        │       Whip       │──▶ 5-hour < 85%   loop.md = WORKING
                                        │    (menu bar)    │    weekly  < 95%
                                        └──────────────────┘──▶ either spent   loop.md = RESTING
                                                   │                           until that window
                                                   ▼                           actually resets
                                         ~/.claude/loop.md
                                                   │
                                                   ▼
                                   every /loop tick reads this file
```

Whip never starts Claude or runs its loop. The Claude path never touches the
network: it changes one file, and that file changes what the next tick does.
The opt-in Codex support asks the authenticated local Codex process for quota;
Whip itself still opens no network connection.

Codex support reads ChatGPT quota through the local Codex app-server and gates
an explicitly scheduled `whip-codex-tick`. It is disabled by default; Claude
remains enabled for existing installations, and either provider can be turned
on or off independently.

## What it does

- **Watches both windows** — the rolling 5 hours and the week — using Claude
  Code's own figures, captured locally. No estimate stands in for them.
- **Rests before the wall.** At 85% of the 5-hour window, or 95% of the week,
  `~/.claude/loop.md` switches to the resting text before the next tick fires.
- **Restarts by itself** when the window refills. No click, no reminder.
- **Holds the rest through a spent window**, even after Claude goes quiet and
  stops reporting. Usage cannot fall inside a window that is still running, so a
  reading that has aged still governs until the reset instant it named.
- **Never shows a figure it cannot stand behind.** A percentage from a window
  that has ended is withheld, not captioned. So is one that is merely old.
- **Says when there is nothing to guard.** On an API key, Bedrock or Vertex
  there are no windows at all, and Whip tells you that instead of pretending to
  wait for data that is never coming.
- **Hands you the override** — one switch forces resting whatever the quota says.
- **A widget** for loop state and burn rate without opening anything.
- **Separate provider views.** Claude and Codex each have their own status,
  thresholds, autonomous-loop control, popover tab, and widget.
- **No direct network client.** Claude support is entirely local. The Codex
  integration delegates its authenticated quota request to the installed Codex CLI.

## The mark

<img src="docs/assets/whip-mark-running.svg" width="34" align="left" hspace="12">

**Open ring — running free.** There is quota. `~/.claude/loop.md` tells Claude to
work the backlog: unfinished local changes first, then unmet goals, then the
current milestone, then open issues.

<br clear="left">

<img src="docs/assets/whip-mark-paused.svg" width="34" align="left" hspace="12">

**Filled ring — reined in.** The quota is spent, or you flipped the switch. The
file tells Claude to stop the tick immediately and call no tools. The rest lasts
until the window actually refills — not until Whip stops hearing from Claude,
which is the one thing resting guarantees.

<br clear="left">

Same mark, two states, one glance — in the menu bar, in the widget, and in the
loop file itself.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-popover-dark.png">
    <img src="docs/assets/screenshot-popover.png" alt="Whip's menu-bar popover showing quota and loop state" width="340">
  </picture>
</p>

Two dials, two timescales: the rolling 5-hour window and the week. Each carries
its own figure and its own colour for how close *it* is to resting the loop, so
a comfortable five hours beside a week that is nearly gone reads at a glance.

## What it looks like

| The week is going | Resting | Billed through the API |
|:--:|:--:|:--:|
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-popover-weekly-dark.png"><img src="docs/assets/screenshot-popover-weekly.png" width="250" alt="Plenty of the 5-hour window left, 96% of the week gone"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-popover-resting-dark.png"><img src="docs/assets/screenshot-popover-resting.png" width="250" alt="Resting: the 5-hour window spent, resting until it resets"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-popover-no-quota-dark.png"><img src="docs/assets/screenshot-popover-no-quota.png" width="250" alt="No plan quota: one dial marked with an infinity glyph"></picture> |
| Five hours of room and the week nearly gone — the case a row of text gets read past. | The 5-hour window is spent. The week is barely touched, so its dial stays calm. | No windows exist to guard. Whip says so in plain type and leaves the loop running. |

| Settings | Widget |
|:--:|:--:|
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-settings-dark.png"><img src="docs/assets/screenshot-settings.png" width="380" alt="Whip's settings window"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshot-widget-dark.png"><img src="docs/assets/screenshot-widget.png" width="180" alt="The Whip widget showing loop state and quota"></picture> |

## Getting started

**Requirements** — macOS 13+, [Xcode](https://developer.apple.com/xcode/) 16.3+ to
build, plus `xcodegen` and `jq`.

**For the widget, you also need an Apple Development signing identity** — a free
Apple ID is enough (Xcode → Settings → Accounts). The menu-bar app works
without one; the widget does not, because an unsigned build loses the App Group
it reads through and WidgetKit never registers it. `install.sh` finds an
identity itself and tells you which one it is using; with none it warns, builds
unsigned, and carries on. See
[troubleshooting](docs/troubleshooting.md#the-widget-shows-nothing-or-failed-to-load-widget).

```bash
brew install xcodegen jq
git clone https://github.com/sidthe/whip.git
cd whip
./scripts/install.sh
```

That builds Whip, installs it to `/Applications`, installs the statusline bridge
into `~/.claude/`, and adds the one Claude Code setting that connects them. Every
step is idempotent, and it refuses rather than guesses if anything is missing.

Useful flags: `--prefix ~/Applications` to install elsewhere, `--no-statusline`
for the app alone, `--unsigned` to skip signing deliberately, `--dry-run` to see
what it would do.

### Codex support (opt-in)

Codex support requires Codex, plus the canonical
`credentials-scanner` clone. It is deliberately not installed by default:

```bash
CREDENTIALS_SCANNER_DIR=~/Development/projects/credentials-scanner \
  ./scripts/install.sh --codex
```

This installs `~/.codex/whip/whip-codex-tick` and merges one `PreToolUse` Bash
hook into `~/.codex/hooks.json`, after running the scanner's self-tests. Review
and trust that hook on the first Codex launch. Existing hook configuration is
preserved and backed up.

Enable **Codex support** in Whip Settings, then invoke the gate from the external
schedule of your choice, in the repository it should work on:

```bash
cd ~/code/my-project
~/.codex/whip/whip-codex-tick
```

Whip does not create that schedule. A resting tick exits before Codex starts; an
active tick starts exactly one sandboxed `codex exec` turn.

Whip projects only quota percentages, window durations, reset instants, and a
local timestamp from app-server. It does not persist raw protocol messages,
account identifiers, email, auth tokens, session ids, transcript paths, or the
repository path. The execution gate state contains only work/rest state and
times.

The menu popover and Settings use separate **Claude** and **Codex** tabs. Each
provider can be disabled independently. Codex windows use the duration reported
by app-server—so a seven-day allocation is labelled **Weekly**, not “primary.”
The widget gallery offers separate **Whip — Claude** and **Whip — Codex**
widgets instead of mixing both providers into one view.

The publishing hook delegates to the canonical credentials scanner and
abbreviates home paths in feedback. This is defence in depth, not a claim that
arbitrary prose or pixels can be proven free of PII. Strict repositories should
also use `.secretscanpolicy`, installed Git hooks, CI scanning, and manual review.

Then open it:

```bash
open -a Whip
```

Quota figures appear after Claude Code's **next response** — the bridge only runs
while a session is alive. Until then the dials show an em dash and Whip says what
it is waiting for. It never fills the gap with an estimate.

**The quota guard needs a Claude plan.** Claude Code reports 5-hour and weekly
windows only for subscription accounts. If you are billed through the Anthropic
API — an API key, `apiKeyHelper`, Bedrock or Vertex — there are no windows,
Whip says **No plan quota** instead of a percentage, and the loop runs until you
stop it. Everything else still works: the loop file, the switch, the token and
cost figures. See [configuration](docs/configuration.md#accounts-with-no-plan-quota).

<details>
<summary>Prefer to do it by hand?</summary>

```bash
xcodegen generate
open Whip.xcodeproj          # build and run the Whip scheme

cp scripts/whip-statusline.sh ~/.claude/whip-statusline.sh
chmod +x ~/.claude/whip-statusline.sh
```

Then merge this into `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/whip-statusline.sh",
    "refreshInterval": 15
  }
}
```
</details>

## Usage

Once Whip is running there is nothing to drive. It refreshes every 15 seconds and
keeps `~/.claude/loop.md` correct.

**Start a loop in whatever repository you want worked on:**

```bash
cd ~/code/my-project
claude
/loop
```

Claude Code reads `<cwd>/.claude/loop.md` first and falls back to the global one
Whip maintains — so with no per-project file, Whip governs every repository, and
you choose which one is being worked on simply by starting the loop there.

**From the menu bar:**

| Control | What it does |
|---|---|
| **The two dials** | The real figures from Claude Code — the rolling 5-hour window and the week — each shown only while it describes a window that is still running. |
| **Autonomous Loop** switch | Off forces the resting state whatever the quota says. On returns control to the quota. |
| **Reason line** | Why the loop file says what it says: "5-hour quota at 62% — working", "resting until 19:49". |
| **Resets** | When the current 5-hour window refills. Absent rather than dashed when there is no such time. |
| **Refresh** | Re-read immediately instead of waiting out the interval. |

**From Settings:** turn off *Manage `~/.claude/loop.md`* to leave the file alone
entirely, point Whip at a different transcripts directory, start Whip at login,
or hit **Write now**.

### The label contract

Whip decides *whether* the agent works. GitHub decides *what* it works on. A
working tick takes work from three places only — the working tree, an open pull
request, and issues carrying these labels. It reads no roadmap and no goals
document, so it cannot invent work nobody asked for.

**`status:` — exactly one. Where the work is.**

| label | meaning |
|---|---|
| `status:inbox` | filed, not yet scoped. May be specced, must not be built. |
| `status:queued` | scoped and agreed. This is the go-signal. |
| `status:building` | claimed by a tick right now. Set at the start, cleared at the end. |
| `status:review` | built and verified as far as the loop can. Your turn. |
| `status:parked` | deliberately later. Never picked up. |

**`needs:` — zero or more. What the loop wants from you.**

| label | meaning |
|---|---|
| `needs:decision` | a choice that is yours |
| `needs:check` | look at it running |
| `needs:live-run` | only a real publish or import can prove it |
| `needs:access` | a file, export or credential the loop does not have |

**`prio:now`** jumps the queue, and is the only priority label. **`tier:T0`** to
**`tier:T3`** record the tier when the spec is written.

> **The rule: build only `status:queued` issues carrying no `needs:` label.**
> `prio:now` first, then oldest.

**The loop never closes an issue.** Closing is yours, including when the work is
obviously done. A finished tick sets `status:review` + `needs:check` and comments
what shipped and what was actually verified. The loop also never pushes: fixes to
an open PR are committed locally and wait for you.

Create the labels once per repository:

```bash
for l in status:inbox status:queued status:building status:review status:parked \
         needs:decision needs:check needs:live-run needs:access prio:now \
         tier:T0 tier:T1 tier:T2 tier:T3; do
  gh label create "$l" || true
done
```

A repository with none of these labels gets a loop that finishes the working
tree, reports on open PRs, and then idles — which is the intended behaviour, not
a failure.

### When Whip is not sure, it says which kind of not sure

A monitor that guesses is worse than no monitor. Each of these is a distinct
state with its own wording, and none of them is dressed up as a live reading:

| State | What you see | What the loop does |
|---|---|---|
| **Live** | Both dials, with figures | Works, or rests at 85% / 95% |
| **Holding** | No figure, "5-hour quota was at 100% 20m ago — resting until 19:49" | Keeps resting until that window actually resets — usage cannot fall inside a window that is still running |
| **Rolled over** | "The 5-hour window has rolled over — waiting for Claude Code's first reading of the new one" | Works. The finished window's percentage is withheld, not shown as current |
| **No plan quota** | One dial, infinity glyph, "billed through the Anthropic API" | Works. There is no window to guard |
| **Nothing yet** | An em dash and how old the last reading was | Works. Unknown never blocks work |

## Configuration

| What | Where | Default |
|---|---|---|
| Rest threshold, 5-hour | `LoopFileController.fiveHourPauseThreshold` | 85% |
| Rest threshold, weekly | `LoopFileController.weeklyPauseThreshold` | 95% |
| Reading freshness limit | `OfficialRateLimitState.maximumAge` | 900s |
| Longest hold on a stale reading | `LoopFileController.fiveHourHoldLimit` / `weeklyHoldLimit` | 5h / 7d |
| Refresh interval | `UsageStore` | 15s |
| Transcripts directory | Settings | `~/.claude/projects` |
| Start at login | Settings | off |
| Manage the loop file | Settings | on |
| Loop file | not configurable | `~/.claude/loop.md` |

The instructions Claude actually receives are
[`templates/loop-active.md`](templates/loop-active.md) and
[`templates/loop-resting.md`](templates/loop-resting.md). They ship as bundle
resources and are the only copies — edit those to change what a working tick
does.

## Privacy

Whip contains **no direct network client**. Claude transcripts are read from
disk to compute a local estimate and are never copied, summarised or
transmitted. The Claude bridge writes rate-limit metadata only—never prompts or
transcript content. Codex quota is requested through the authenticated local
Codex CLI, then immediately reduced to percentages, window durations, reset
times, and a local timestamp. Raw account/session protocol data is discarded.
State stays in `~/.claude`, `~/.codex/whip`, and the app's own container.

## Documentation

| | |
|---|---|
| [Architecture](docs/architecture.md) | How the two states are chosen and written |
| [Goals](docs/goals.md) | What success means, and the explicit non-goals |
| [Roadmap](docs/roadmap.md) | Milestones, measured against those goals |
| [Troubleshooting](docs/troubleshooting.md) | Stale figures, missing quota, the loop file not changing |
| [Configuration](docs/configuration.md) | Settings, thresholds, accounts with no plan quota, and the App Group trade-off |
| [Specs](docs/specs) | The written concept behind each non-trivial change, including what was rejected |
| [Contributing](CONTRIBUTING.md) | Layout, tests, and the rules worth knowing before changing behaviour |
| [Security](SECURITY.md) | What Whip reads and writes, and how to report a vulnerability |

## Development

```bash
make test     # 189 checks: WhipKit suite + statusline bridge, no Xcode needed
make build    # Release build
make lint     # shellcheck the scripts, exactly as CI does
make check    # the above, plus shellcheck and the secret/PII scan
make ui       # render every screen and state to .build/ui for design review
make hooks    # install the local secret-scan git hooks
make help     # everything else
```

The screenshots in this file come out of `make ui`, which draws the real views
offscreen — every state, including the ones that are hard to reach on purpose,
like a spent window or an account with no quota at all. Each state is rendered
twice, light and dark (`<name>.png` and `<name>-dark.png`), and the README picks
between them with `<picture>`; a screenshot that exists in only one appearance
disappears into half of GitHub's readers.

The suite is an executable target rather than an XCTest bundle, so it runs
without Xcode — which also means `swift test` reports "no tests found". Use
`make test`.

`WhipKit` is the Foundation-only domain layer — every decision and every parse —
packaged so the suite runs with the Swift toolchain alone. The tests read the
real `templates/*.md`, so they fail if the shipped instructions drift from what
they promise, and `scripts/test-statusline.sh` exercises the bash bridge the way
Claude Code does.

Layout and invariants: [docs/architecture.md](docs/architecture.md).

## Licence

MIT — see [LICENSE](LICENSE).

<p align="center">
  <img src="docs/assets/whip-mark.svg" width="28"><br>
  <sub><strong>Whip</strong> · Automation, harnessed.</sub>
</p>
