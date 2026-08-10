<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/whip-lockup-dark.svg">
    <img src="docs/assets/whip-lockup-light.svg" alt="Whip — Automation, harnessed." width="320">
  </picture>
</p>

<p align="center">
  <strong>Whip decides when your coding agent works and when it rests.</strong><br>
  A macOS menu-bar app that watches Claude Code's quota and switches its loop on and off for you.
</p>

<p align="center">
  <a href="https://github.com/sidthe/whip/actions/workflows/tests.yml"><img alt="Tests" src="https://github.com/sidthe/whip/actions/workflows/tests.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-1a73e8"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-202124">
  <img alt="No network" src="https://img.shields.io/badge/network-none-1e8e3e">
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
                                        │       Whip       │──▶ quota < 85%  loop.md = WORKING
                                        │    (menu bar)    │
                                        └──────────────────┘──▶ quota ≥ 85%  loop.md = RESTING
                                                   │
                                                   ▼
                                         ~/.claude/loop.md
                                                   │
                                                   ▼
                                   every /loop tick reads this file
```

Whip never starts Claude, never runs a loop, and never touches the network. It
changes one file, and that file changes what the next tick does.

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
  <img src="docs/assets/screenshot-popover.png" alt="Whip's menu-bar popover showing quota and loop state" width="330">
</p>

Two dials, two timescales: the rolling 5-hour window and the week. Each carries
its own figure and its own colour for how close *it* is to resting the loop, so
a comfortable five hours beside a week that is nearly gone reads at a glance.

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

Then open it:

```bash
open -a Whip
```

Quota figures appear after Claude Code's **next response** — the bridge only runs
while a session is alive. Until then Whip shows a local estimate and says so,
rather than presenting an old number as current.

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
| **Autonomous Loop** switch | Off forces the resting state whatever the quota says. On returns control to the quota. |
| **5-hour / weekly quota** | The real figures from Claude Code, shown only while they describe a window that is still running. A finished window's figure is withheld, not dressed up with a caption. |
| **Loop** row | Which state the file is in right now, and why. |
| **Refresh** | Re-read immediately instead of waiting out the interval. |

**From Settings:** turn off *Manage `~/.claude/loop.md`* to leave the file alone
entirely, point Whip at a different transcripts directory, or hit **Write now**.

## Configuration

| What | Where | Default |
|---|---|---|
| Rest threshold, 5-hour | `LoopFileController.fiveHourPauseThreshold` | 85% |
| Rest threshold, weekly | `LoopFileController.weeklyPauseThreshold` | 95% |
| Reading freshness limit | `OfficialRateLimitState.maximumAge` | 900s |
| Refresh interval | `UsageStore` | 15s |
| Transcripts directory | Settings | `~/.claude/projects` |
| Loop file | not configurable | `~/.claude/loop.md` |

The instructions Claude actually receives are
[`templates/loop-active.md`](templates/loop-active.md) and
[`templates/loop-resting.md`](templates/loop-resting.md). They ship as bundle
resources and are the only copies — edit those to change what a working tick
does.

## Privacy

Whip makes **no network requests of any kind**. Transcripts are read from disk to
compute a local estimate and are never copied, summarised or transmitted. The
bridge writes rate-limit metadata only — never prompts, never transcript content.
All state stays in `~/.claude` and the app's own container.

## Documentation

| | |
|---|---|
| [Architecture](docs/architecture.md) | How the two states are chosen and written |
| [Goals](docs/goals.md) | What success means, and the explicit non-goals |
| [Roadmap](docs/roadmap.md) | Milestones, measured against those goals |
| [Troubleshooting](docs/troubleshooting.md) | Stale figures, missing quota, the loop file not changing |
| [Configuration](docs/configuration.md) | Settings, thresholds, and the App Group trade-off |
| [Contributing](CONTRIBUTING.md) | Layout, tests, and the rules worth knowing before changing behaviour |
| [Security](SECURITY.md) | What Whip reads and writes, and how to report a vulnerability |

## Development

```bash
make test     # 135 checks: WhipKit suite + statusline bridge, no Xcode needed
make build    # Release build
make lint     # shellcheck the scripts, exactly as CI does
make check    # the above, plus shellcheck and the secret/PII scan
make hooks    # install the local secret-scan git hooks
make help     # everything else
```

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
