#!/usr/bin/env bash
#
# Whip's statusline bridge.
#
# Claude Code invokes this with one statusline JSON document on stdin. It
# captures ONLY rate-limit metadata — never prompts, never transcript content —
# and prints a short status line for the terminal.
#
# Install:
#   cp scripts/whip-statusline.sh ~/.claude/whip-statusline.sh
#   chmod +x ~/.claude/whip-statusline.sh
# then set statusLine.command to it in ~/.claude/settings.json.
#
# Chaining: set WHIP_INNER_STATUSLINE to another command and its output is
# appended, so Whip can sit alongside an existing status line instead of
# replacing it.

set -uo pipefail

state_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
state_file="$state_dir/whip-rate-limits.json"

input="$(cat)"

# Claude Code treats a non-zero statusline command as failed. Every early exit
# below is therefore a success exit: a missing weekly window, or no jq, must not
# make the bridge look broken and get removed — that would silently disable the
# entire quota guard.
emit_and_exit() {
  if [[ -n ${WHIP_INNER_STATUSLINE:-} ]]; then
    local inner
    inner="$(printf '%s' "$input" | eval "$WHIP_INNER_STATUSLINE" 2>/dev/null)" || inner=""
    [[ -n $inner ]] && printf ' · %s' "$inner"
  fi
  printf '\n'
  exit 0
}

if ! command -v jq >/dev/null 2>&1; then
  printf 'whip: jq not found (brew install jq)'
  emit_and_exit
fi

now="$(date +%s)"

# Replaces the state file atomically. The payload is built before any temp file
# exists, so a jq failure cannot leave a zero-byte file behind — there were once
# a new uniquely-named one per invocation, roughly four a minute, forever.
write_state() {
  local payload=$1 temp_file
  [[ -n $payload ]] || return 1
  mkdir -p "$state_dir" || return 1
  temp_file="$(mktemp "$state_dir/.whip-rate-limits.XXXXXX")" || return 1
  if printf '%s\n' "$payload" >"$temp_file" && [[ -s $temp_file ]]; then
    mv "$temp_file" "$state_file" && return 0
  fi
  rm -f "$temp_file"
  return 1
}

if printf '%s' "$input" | jq -e '
      .rate_limits.five_hour.used_percentage != null
      and (.rate_limits.five_hour.used_percentage | type) == "number"
      and .rate_limits.five_hour.resets_at != null
      and (.rate_limits.five_hour.resets_at | type) == "number"
    ' >/dev/null 2>&1; then

  incoming="$(printf '%s' "$input" | jq -c --argjson now "$now" '{
    five_hour_used_percentage: .rate_limits.five_hour.used_percentage,
    five_hour_resets_at: .rate_limits.five_hour.resets_at,
    seven_day_used_percentage: (.rate_limits.seven_day.used_percentage // null),
    seven_day_resets_at: (.rate_limits.seven_day.resets_at // null),
    captured_at: $now,
    quota_source: "subscription"
  }' 2>/dev/null)"

  # Never let an older window overwrite a newer one.
  #
  # Every Claude Code session runs this bridge, and a session can report the
  # rate limits it last knew — the previous window's figures, stamped with the
  # current time. Two sessions then take turns overwriting the file and the
  # reading alternates between windows (observed: 96% for a window that ended
  # at 10:10, alternating with 69% for the live one). Freshness cannot catch
  # it, because both writes are seconds old.
  #
  # The window identifies itself: five_hour_resets_at only moves forward. An
  # older reset means an older window, so that payload is dropped. Within one
  # window usage only grows, so the higher figure wins — a guard whose job is
  # to stop before exhaustion must not be talked down by a lagging session.
  #
  # A no-quota heartbeat carries no reset instant, so it counts as reset 0 and
  # this same rule lets a real reading replace it.
  if [[ -n $incoming ]]; then
    merged="$incoming"
    if [[ -r $state_file ]]; then
      merged="$(jq -c -n --argjson new "$incoming" --slurpfile old "$state_file" '
        ($old[0] // {}) as $previous
        | (($previous.five_hour_resets_at // 0)) as $previousReset
        | (($new.five_hour_resets_at // 0)) as $newReset
        | if $newReset > $previousReset then $new
          elif $newReset < $previousReset then empty
          else $new
            | .five_hour_used_percentage =
                ([$new.five_hour_used_percentage, $previous.five_hour_used_percentage]
                 | map(select(. != null)) | max)
            | .seven_day_used_percentage =
                ([$new.seven_day_used_percentage, $previous.seven_day_used_percentage]
                 | map(select(. != null)) | max)
          end' 2>/dev/null)"
    fi
    write_state "$merged"
  fi

else

  # No rate limits in the payload. Claude Code documents them as present "for
  # subscribers after first API response", so their absence has two meanings:
  # a subscriber whose first response has not landed yet, and a session billed
  # through the Anthropic API, which has no windows at all and never will.
  #
  # Whip has to tell those apart, because the second one is not a fault and must
  # not be reported as one. Two signals, either sufficient:
  #
  #   1. The environment names an API billing mode. This bridge is a child of
  #      Claude Code, so it sees the variables Claude Code was started with.
  #      Immediate, but only covers the modes it enumerates.
  #   2. context_window.current_usage is non-null exactly when at least one API
  #      response has landed. Non-null with no rate_limits means this session
  #      has no subscription windows — true for proxies via ANTHROPIC_BASE_URL
  #      and for any auth mode invented later.
  no_quota=""

  # "0" and "false" are how these two are switched off, and an exported-but-off
  # variable must not read as a billing mode.
  enabled() { [[ -n ${1:-} && $1 != 0 && $1 != false ]]; }

  if [[ -n ${ANTHROPIC_API_KEY:-} ]] ||
    [[ -n ${ANTHROPIC_AUTH_TOKEN:-} ]] ||
    enabled "${CLAUDE_CODE_USE_BEDROCK:-}" ||
    enabled "${CLAUDE_CODE_USE_VERTEX:-}"; then
    no_quota=1
  elif [[ -r "$state_dir/settings.json" ]] &&
    jq -e '.apiKeyHelper != null' "$state_dir/settings.json" >/dev/null 2>&1; then
    no_quota=1
  elif printf '%s' "$input" | jq -e '.context_window.current_usage != null' >/dev/null 2>&1; then
    no_quota=1
  fi

  # A real reading always outranks this one. A subscriber running one API-keyed
  # session alongside a plan session must keep their percentages: the guard can
  # survive being told nothing, but not being told there is nothing to guard.
  # Past 900s the app stops treating a reading as live anyway, so overwriting a
  # state that old costs nothing.
  if [[ -n $no_quota && -r $state_file ]] &&
    jq -e --argjson now "$now" '
        (.quota_source // "subscription") == "subscription"
        and ($now - (.captured_at // 0)) <= 900
      ' "$state_file" >/dev/null 2>&1; then
    no_quota=""
  fi

  if [[ -n $no_quota ]]; then
    write_state "$(jq -c -n --argjson now "$now" '{quota_source: "none", captured_at: $now}')"
  fi
fi

five_hour="$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)"
week="$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)"

[[ -n $five_hour ]] && printf '5h: %.0f%%' "$five_hour"
[[ -n $week ]] && printf ' · 7d: %.0f%%' "$week"

emit_and_exit
