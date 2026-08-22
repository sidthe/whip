# T3 — Codex support preview

## Problem

Whip understands one agent and one quota vocabulary. Claude Code supplies two
subscription windows through a status-line bridge and reads Whip's decision
from `~/.claude/loop.md`. Codex has independent quota windows and no equivalent
global loop file, so pretending it is another Claude session would mix quota,
state, and control paths.

Adding an authenticated Codex client also creates a privacy boundary. App-server
responses can contain account and session metadata that Whip does not need, and
an autonomous agent can publish repository content unless the existing
credentials-scanner gate runs before every supported publishing command.

## Concept

Keep Claude's proven path intact and add Codex beside it as a separate provider.
Whip reads only Codex's quota window fields from the local `codex app-server`
protocol, makes an independent work/rest decision, and exposes that decision to
a small execution gate. An external schedule invokes the gate; Whip still does
not create schedules or become an agent runtime.

The Codex path is a preview. It is disabled by default, never edits live Codex
configuration without an explicit installer flag, and can be removed without
changing Claude behavior or persisted Claude settings.

The credentials scanner remains canonical. Whip may install a Codex hook that
invokes its existing PreToolUse guard, but must not fork the scanner or duplicate
its rules. Missing, malformed, or unavailable security enforcement blocks a
publishing command rather than allowing it.

### Rejected

- **Merge Claude and Codex quota.** The windows are independent; resting both
  because one provider is spent wastes the other provider's allowance.
- **Scrape Codex UI or auth files.** App-server exposes typed quota data and owns
  authentication. Reading tokens or UI strings adds risk and breaks easily.
- **Manage ChatGPT Scheduled tasks.** The CLI has no supported Scheduled
  management interface. Whip uses an execution gate that any scheduler can run.
- **Make Whip a full Codex client.** Starting threads and handling approvals,
  streamed turns, and recovery would turn a quota guard into another agent UI.
- **Claim complete PII detection.** The canonical scanner explicitly cannot
  classify arbitrary prose or pixels. High-confidence scanning, forbidden-path
  policy, constrained publish paths, and manual review remain defence in depth.

## Spec

### Provider state

- Claude and Codex have independent enabled, forced-rest, quota, threshold,
  freshness, reason, and reset state.
- Existing Claude settings decode unchanged.
- Codex support defaults off after upgrade.
- The menu bar follows the selected provider. The popover and Settings use
  provider tabs, and WidgetKit exposes independently addable Claude and Codex
  widgets. No surface combines their percentages or invents an aggregate state.

### Codex quota reader

- Launch `codex app-server --stdio`, initialize its JSONL protocol, and request
  `account/rateLimits/read` in a short-lived, bounded subprocess.
- Resolve the CLI from the inherited `PATH` and standard installation locations
  without invoking a login shell or exposing its absolute path in an error.
- Prefer `rateLimitsByLimitId.codex`; fall back to the legacy `rateLimits` view.
- Name windows from `windowDurationMins` (for example, Weekly) rather than
  treating protocol position as a product timescale.
- Project only `usedPercent`, `windowDurationMins`, `resetsAt`, and a
  local capture timestamp into Whip values.
- Do not persist or log raw protocol messages, account identifiers, email,
  tokens, session identifiers, transcript paths, or absolute home paths.
- Treat missing Codex, unsupported auth, protocol failure, and stale telemetry
  as explicit states. Unknown quota permits work; a threshold-crossing reading
  holds rest until its named window resets.
- Isolate the experimental protocol behind one repository and fixture-test decoding.

### Codex execution gate

- Install a `whip-codex-tick` helper only when requested.
- The helper reads a minimal state file containing no repository or account
  identity. Resting exits successfully before starting Codex. Active invokes
  one `codex exec` turn in the caller's working directory with the bundled
  Codex work template.
- It does not schedule itself, bypass approvals, disable sandboxing, or weaken
  hooks. A missing or invalid state file fails safe by refusing autonomous work.
- An `ACTIVE` decision older than 15 minutes fails safe. Disabling the preview
  persists `RESTING` before the setting changes.

### Sensitive-data boundary

- Codex PreToolUse invokes the canonical credentials-scanner command guard for
  Bash publishing calls. Hook configuration is installed only by an explicit
  flag and backed up atomically.
- The hook must cover Codex's payload shape and block `--no-verify` and equivalent
  bypasses.
- Repository Git hooks and CI remain required; the agent hook is not described
  as a complete enforcement boundary.
- Strict repositories use `.secretscanpolicy` for databases, exports, images,
  documents, logs, archives, and other opaque artifacts.
- Hook and app errors abbreviate home paths and redact findings. Tests assert
  that fixtures, logs, state files, snapshots, and UI strings contain no email,
  account id, token, session id, transcript path, or developer username.
- Hosted tools and unrecognized write-capable MCP tools are outside a Bash-only
  hook. The preview template forbids them for publication; supported GitHub MCP
  write tools must be denied or routed through the scanner before release.

### Installation and rollback

- Default installation behavior remains Claude-only.
- Codex flags are additive and idempotent. Dry-run performs no writes.
- Installer tests use temporary `CODEX_HOME` and home directories; development
  never changes the user's live `~/.codex` files.
- Uninstall removes only files and exact hook entries Whip installed, restoring
  backups where applicable.

## Acceptance criteria

- All existing Claude tests pass without changed expectations except where the
  UI deliberately labels the provider.
- Codex windows decode, receive duration-derived labels, display, age, rest,
  hold, and reset independently in fixture tests.
- API-key/unsupported and missing-Codex states never masquerade as current
  subscription quota.
- A resting gate never launches Codex; an active gate launches exactly one turn.
- The gate refuses malformed, missing, or stale active state and cannot pass a
  hook-bypass flag.
- The canonical scanner's full suite passes, plus Codex hook payload and
  redacted-output tests.
- No fixture or generated artifact contains real-looking PII or credentials.
- Swift domain tests, status-line tests, installer tests, release build, widget
  build, and visual inspection pass.
- `main` remains at its original commit throughout preview development.

## Risks

- App-server is experimental and can change between Codex releases. Version and
  protocol failures must degrade visibly without affecting Claude.
- A persistent subprocess can outlive UI refreshes. Cancellation, EOF, and app
  termination need deterministic cleanup.
- A scanner cannot prove arbitrary content is non-sensitive. Release still
  requires a manual privacy review and an audit of tracked files and history.
