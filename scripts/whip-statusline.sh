#!/bin/bash
# Claude Code invokes this script with one statusline JSON document on stdin.
# It writes only rate-limit metadata locally; no prompts or transcript content.
set -euo pipefail

state_dir="$HOME/.claude"
state_file="$state_dir/whip-rate-limits.json"
input="$(cat)"

if printf '%s' "$input" | jq -e '.rate_limits.five_hour.used_percentage != null and .rate_limits.five_hour.resets_at != null' >/dev/null; then
  mkdir -p "$state_dir"
  temp_file="$(mktemp "$state_dir/.whip-rate-limits.XXXXXX")"
  printf '%s' "$input" | jq '{
    five_hour_used_percentage: .rate_limits.five_hour.used_percentage,
    five_hour_resets_at: .rate_limits.five_hour.resets_at,
    seven_day_used_percentage: .rate_limits.seven_day.used_percentage,
    seven_day_resets_at: .rate_limits.seven_day.resets_at,
    captured_at: (now | floor)
  }' > "$temp_file"
  mv "$temp_file" "$state_file"
fi

five_hour="$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty')"
week="$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty')"
[ -n "$five_hour" ] && printf '5h: %.0f%%' "$five_hour"
[ -n "$week" ] && printf ' · 7d: %.0f%%' "$week"
