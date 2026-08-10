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

    incoming="$(printf '%s' "$input" | jq -c '{
      five_hour_used_percentage: .rate_limits.five_hour.used_percentage,
      five_hour_resets_at: .rate_limits.five_hour.resets_at,
      seven_day_used_percentage: (.rate_limits.seven_day.used_percentage // null),
      seven_day_resets_at: (.rate_limits.seven_day.resets_at // null),
      captured_at: (now | floor)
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

      if [[ -n $merged ]]; then
        printf '%s\n' "$merged" >"$temp_file"
        [[ -s $temp_file ]] && mv "$temp_file" "$state_file" && trap - EXIT
      fi
    fi
  fi
fi

five_hour="$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)"
week="$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)"

[[ -n $five_hour ]] && printf '5h: %.0f%%' "$five_hour"
[[ -n $week ]] && printf ' · 7d: %.0f%%' "$week"

emit_and_exit
