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

if printf '%s' "$input" | jq -e '
      .rate_limits.five_hour.used_percentage != null
      and (.rate_limits.five_hour.used_percentage | type) == "number"
      and .rate_limits.five_hour.resets_at != null
      and (.rate_limits.five_hour.resets_at | type) == "number"
    ' >/dev/null 2>&1; then

  mkdir -p "$state_dir"
  temp_file="$(mktemp "$state_dir/.whip-rate-limits.XXXXXX")" || temp_file=""

  if [[ -n $temp_file ]]; then
    # Without this, a jq failure between mktemp and mv leaves a zero-byte file
    # behind — a new uniquely-named one on every invocation, roughly four a
    # minute, forever.
    trap 'rm -f "$temp_file"' EXIT

    if printf '%s' "$input" | jq '{
      five_hour_used_percentage: .rate_limits.five_hour.used_percentage,
      five_hour_resets_at: .rate_limits.five_hour.resets_at,
      seven_day_used_percentage: (.rate_limits.seven_day.used_percentage // null),
      seven_day_resets_at: (.rate_limits.seven_day.resets_at // null),
      captured_at: (now | floor)
    }' >"$temp_file" 2>/dev/null && [[ -s $temp_file ]]; then
      mv "$temp_file" "$state_file" && trap - EXIT
    fi
  fi
fi

five_hour="$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)"
week="$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)"

[[ -n $five_hour ]] && printf '5h: %.0f%%' "$five_hour"
[[ -n $week ]] && printf ' · 7d: %.0f%%' "$week"

emit_and_exit
