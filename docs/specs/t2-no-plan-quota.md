# T2 — Sessions with no plan quota (API key, Bedrock, Vertex)

**Tier: T2.** It spans the statusline bridge (bash), the state-file format,
`WhipKit`'s reading/decision layer, and three UI surfaces (menu bar, popover,
Settings, widget). It changes what a persisted file means, so it is not
contained to one module.

## Problem

Whip assumes every user is on a Claude subscription with a 5-hour and a weekly
window. Anyone billing through the Anthropic API — an API key, `apiKeyHelper`,
Bedrock or Vertex — has neither. For them Whip is permanently wrong on screen:

- The popover shows a **red** caption, `UsagePopoverView.swift:48`:
  *"No quota data yet — send one Claude message to populate it"*
  (`UsageSnapshot.QuotaAge.missing.caption()`). Sending a message never
  populates it. The advice is unfollowable, and red reads as *broken*.
- Settings repeats the same red line (`SettingsView.swift:122-128`).
- The widget shows *"quota unknown"* and *"quota reading is not current"*
  (`WhipWidget.swift:57,81`).
- The menu bar shows `—`, and the ring an em dash.
- `loop.md` carries the reason *"No quota data — assuming quota is available"*,
  which is guesswork phrasing for a case where the answer is certain.

### Root cause, confirmed

Claude Code's own embedded statusline documentation (binary v2.1.226) states:

> `"rate_limits": { … }` — Optional: **Claude.ai subscription usage limits. Only
> present for subscribers after first API response.**

So for an API-billed session the key never appears, the bridge's `jq -e` guard
at `scripts/whip-statusline.sh:44` never passes, `~/.claude/whip-rate-limits.json`
is never written, `OfficialRateLimitState.read()` returns `.missing`, and every
surface renders the "not configured yet" story forever.

The loop itself is **not** broken: `LoopFileController.decide` with
`official == nil` returns `.active` ("unknown never blocks work", S4). This is a
truthfulness defect, not a scheduling one — but per S3 it is a real one, because
the app is presenting *"we cannot see"* when the fact is *"there is nothing to
see"*.

## Concept

Make "this session has no quota windows" a **recorded fact rather than an
absence**. Absence is ambiguous — it currently means all of: the bridge is not
installed, the bridge is installed but no session has run yet, a subscriber's
first response has not landed, and *this user has no windows at all*. Only the
bridge, standing inside a live session, can tell the last one apart from the
rest, so the bridge is where the distinction has to be made.

### How the bridge knows

The statusline payload carries no auth field (verified against the full field
list in the same embedded docs), so detection uses two signals, both available
to the bridge because it runs as a child of Claude Code and inherits its
environment:

1. **Environment, positive signal** — any of `ANTHROPIC_API_KEY`,
   `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_USE_BEDROCK=1`,
   `CLAUDE_CODE_USE_VERTEX=1` set, or `apiKeyHelper` configured in
   `settings.json`. Cheap and immediate — right on the first statusline call.
2. **Payload inference, the general case** — `context_window.current_usage`
   is non-null exactly when at least one API response has landed. If it is
   non-null *and* `rate_limits` is still absent, this session has no
   subscription windows. This catches proxies via `ANTHROPIC_BASE_URL`,
   enterprise gateways, and any future auth mode, without enumerating them.

Signal 2 alone is sufficient and is what the app must ultimately trust; signal 1
only shortens the wait to zero on the first call. Both are needed: (1) without
(2) misses proxy setups, (2) without (1) leaves the first few seconds of a
session showing the old red text.

### Approaches rejected

- **Read `~/.claude.json` → `oauthAccount.billingType` from the app.** It does
  distinguish (`stripe_subscription` present for subscribers), but it is an
  undocumented private file that also holds the account email address, so
  reading it puts PII on a path that today touches none. It is also
  *per-account*, while billing is *per-session*: a subscriber who exports
  `ANTHROPIC_API_KEY` for one terminal is API-billed there and the file would
  still say subscription. Rejected.
- **Treat prolonged `.missing` as "no quota".** A silence timeout cannot tell an
  API user from someone who has not installed the bridge, and it would take
  minutes to reach a conclusion the bridge knows in one call. Rejected.
- **Ask the user in Settings ("I use an API key").** A setting to declare
  something the machine can observe, which then goes stale when they switch.
  Kept only as a manual override if the detection is ever wrong — not as the
  mechanism.
- **Infer from transcript model rows.** Transcripts record models and tokens,
  never the auth mode. Not available. Rejected.

## Spec

### 1. State file — `~/.claude/whip-rate-limits.json`

Add one optional field, `quota_source`, with values `"subscription"` (default
when absent) and `"none"`. Two shapes:

```jsonc
// subscriber, unchanged apart from the new field
{ "five_hour_used_percentage": 42, "five_hour_resets_at": 1900000000,
  "seven_day_used_percentage": 11, "seven_day_resets_at": 1900000000,
  "captured_at": 1786370000, "quota_source": "subscription" }

// API-billed session: a heartbeat with no percentages
{ "quota_source": "none", "captured_at": 1786370000 }
```

Compatibility is bidirectional and requires no migration: an older app ignores
the unknown key; a newer app treats a file without `quota_source` and with a
five-hour percentage as `"subscription"`.

### 2. Bridge — `scripts/whip-statusline.sh`

- Unchanged path when `rate_limits.five_hour` validates: write as today, plus
  `quota_source: "subscription"`.
- New path: when the payload has **no** valid `five_hour` block **and**
  (env signal 1 **or** `context_window.current_usage != null`), write the
  heartbeat shape above.
- **Merge rule.** A `"none"` write must never overwrite a *fresh*
  `"subscription"` file — a subscriber running one API-keyed session alongside a
  plan session must keep their real percentages, because talking the guard down
  is the one failure S1 cannot absorb. So `"none"` is written only when the
  existing file is missing, already `"none"`, or older than 900s (the app's
  `maximumAge`, past which it is not a live reading anyway). Conversely a
  `"subscription"` write always wins over a `"none"` file, and the existing
  reset-instant monotonicity rule keeps governing subscription-over-subscription.
- Terminal output is unchanged (nothing to print when there are no figures), and
  every path still exits 0.

### 3. `WhipKit`

- `OfficialRateLimitState` parses `quota_source`, defaulting to subscription
  when the key is absent. A `"none"` record has no percentages and no reset, so
  either the type's percentage fields become optional or `Reading` gains a case.
  **As built: the `Reading` case only** — no `quotaSource` field on the struct,
  so no caller can hold a state value and forget to ask.

  ```swift
  enum Reading { case fresh(OfficialRateLimitState)
                 case noQuota(capturedAt: Date)   // new
                 case stale(OfficialRateLimitState)
                 case missing }
  ```
  `noQuota` ages exactly like `fresh`: past `maximumAge` it degrades to
  `.missing`, because "no plan quota" is a fact about a *running* session and an
  hour-old heartbeat proves nothing about now.
- `UsageSnapshot.QuotaAge` gains `case noQuota`. Its `caption()` returns `nil`
  (there is nothing wrong to report); the "no plan quota" wording is a positive
  statement rendered by each surface, not a warning.
- `UsageSnapshot.Provenance` gains `.noQuota`, so Settings and the widget can
  distinguish it without inspecting `quotaAge`.
- `LoopFileController.decide` returns, for `.noQuota`,
  `Decision(state: .active, reason: "No plan quota (API billing) — working")`.
  Thresholds are not consulted; the state is unconditionally `.active`.

### 4. UI

| Surface | Today | After |
|---|---|---|
| Menu bar | `—` beside the mark | mark only, green/running ring; accessibility label "loop working, no plan quota" |
| Popover ring | grey `—` | `∞` glyph, `Brand.running` tint |
| Popover caption | red *"No quota data yet — send one Claude message"* | secondary-grey *"API billing — no plan quota to track. Whip won't rest the loop."* |
| Popover metrics | 5-hour + Weekly rows absent, `Resets: —` | those three rows hidden entirely; Tokens / Messages / Estimated cost remain |
| Settings quota section | red clock-badge label | same secondary line, plus a one-line footer naming the detection ("this session is billed through the Anthropic API") |
| Widget | *"quota unknown"* + *"quota reading is not current"* | *"No plan quota"* headline value, burn rate beneath |

Nothing in this state is rendered in `Brand.paused`. Red is reserved for
"something is wrong that you can fix".

The genuinely-missing case keeps its current red caption unchanged — it is
correct advice for a subscriber whose bridge has not run yet.

### 5. Docs

`README.md` gains a sentence stating Whip's quota guard needs a Claude
subscription and what API users get instead. `docs/configuration.md` documents
`quota_source`. `docs/goals.md` gains the non-goal below.

## Acceptance criteria

1. Given a statusline payload with no `rate_limits` and
   `context_window.current_usage` non-null, the bridge writes a file containing
   `"quota_source":"none"` and exits 0.
2. Given the same payload with `current_usage: null` and no API env var set, the
   bridge writes **nothing** — a subscriber's first call must not be labelled
   "no quota".
3. With `ANTHROPIC_API_KEY` set, criterion 1 holds on the first call, with
   `current_usage: null`.
4. A `"none"` write leaves a `"subscription"` file captured <900s ago
   byte-identical.
5. A `"subscription"` write always replaces a `"none"` file.
6. `OfficialRateLimitState.read()` on a `"none"` file <900s old returns
   `.noQuota`; at >900s it returns `.missing`.
7. `LoopFileController.decide(forcedRest: false, reading: .noQuota)` returns
   `.active`, and `loop.md` reads "No plan quota (API billing) — working".
8. Forced rest still overrides it.
9. No surface renders `Brand.paused` while `quotaAge == .noQuota` — asserted in
   the UI-preview harness and verified by screenshot per rule 3 (menu bar,
   popover, Settings, widget).
10. A state file with no `quota_source` key still parses as a subscription
    reading with today's behaviour, bit for bit.
11. `scripts/test-statusline.sh` covers criteria 1–5; WhipKit tests cover 6–8
    and 10.

## Risks / open questions

- **A subscriber who has exhausted their plan and fallen back to API billing.**
  If Claude Code drops `rate_limits` in that state, Whip would flip to "no plan
  quota — working" at exactly the moment a human would want it resting. Unknown
  behaviour; must be checked against a real exhausted account before shipping.
  Mitigation if true: keep the last fresh subscription reading authoritative
  until its reset instant passes, rather than letting `"none"` supersede it.
- **Should API users get a spend cap?** Cost is the only budget they have, and
  Whip already estimates it — resting the loop above a user-set USD-per-window
  cap is the obvious sequel. Deliberately **out of scope here**: the roadmap's
  open question is whether the local cost estimate deserves to exist at all, and
  building a guard on a number that cannot know the billed rate would be
  building on sand. Fix the lie first; decide the estimate's fate separately.
- **`~/.claude.json` as a corroborating signal** stays rejected while it costs a
  PII read. If detection proves unreliable in the field, the fallback is a
  manual Settings override, not that file.
- **A new non-goal for `docs/goals.md`:** *Whip cannot govern API-billed usage.*
  There is no quota to guard; it reports state honestly and leaves the loop
  running. S1/S2 are unmeasurable for those users, and the criteria should say
  so rather than quietly failing.
