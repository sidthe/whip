#!/usr/bin/env bash
#
# Exercises the statusline bridge the way Claude Code does.
#
# Half the product is bash, and its failure modes are silent: a non-zero exit
# makes Claude Code treat the bridge as broken, the user removes it, and the
# whole quota guard stops. None of that shows up in a Swift test.

set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/whip-statusline.sh"
workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT
export CLAUDE_CONFIG_DIR="$workspace"

# The bridge reads these to recognise an API-billed session. Whoever runs the
# suite may have one exported, which would silently change what is being tested.
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX

failures=0
checks=0

expect_success() {
  local name=$1 payload=$2
  checks=$((checks + 1))
  local output status
  output="$(printf '%s' "$payload" | "$script")" && status=0 || status=$?
  if ((status == 0)); then
    echo "  ok   $name (exit 0)"
  else
    echo "  FAIL $name exited $status — Claude Code treats that as a broken statusline"
    failures=$((failures + 1))
  fi
  printf '%s' "$output" >/dev/null
}

contains() {
  local name=$1 payload=$2 needle=$3
  checks=$((checks + 1))
  local output
  output="$(printf '%s' "$payload" | "$script" || true)"
  if [[ $output == *"$needle"* ]]; then
    echo "  ok   $name"
  else
    echo "  FAIL $name — expected '$needle' in '$output'"
    failures=$((failures + 1))
  fi
}

full='{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1900000000},"seven_day":{"used_percentage":11,"resets_at":1900000000}}}'
no_weekly='{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1900000000}}}'

echo "statusline bridge"
expect_success "both windows present" "$full"
expect_success "no weekly window — the common case" "$no_weekly"
expect_success "unrelated json" '{"foo":1}'
expect_success "not json at all" 'not json'
expect_success "empty input" ''
contains "renders the 5-hour figure" "$full" "5h: 42%"
contains "renders the weekly figure" "$full" "7d: 11%"

checks=$((checks + 1))
if [[ -f "$workspace/whip-rate-limits.json" ]] &&
  [[ "$(jq -r '.five_hour_used_percentage' "$workspace/whip-rate-limits.json")" == "42" ]]; then
  echo "  ok   captures rate-limit metadata to disk"
else
  echo "  FAIL did not write whip-rate-limits.json"
  failures=$((failures + 1))
fi

# Only the five projected fields — never prompts, never transcript content.
checks=$((checks + 1))
keys="$(jq -r 'keys | join(",")' "$workspace/whip-rate-limits.json")"
if [[ $keys == "captured_at,five_hour_resets_at,five_hour_used_percentage,quota_source,seven_day_resets_at,seven_day_used_percentage" ]]; then
  echo "  ok   captures only rate-limit fields"
else
  echo "  FAIL unexpected keys: $keys"
  failures=$((failures + 1))
fi

checks=$((checks + 1))
residue="$(find "$workspace" -name '.whip-rate-limits.*' | wc -l | tr -d ' ')"
if [[ $residue == "0" ]]; then
  echo "  ok   leaves no temporary files behind"
else
  echo "  FAIL $residue temporary file(s) left in the config directory"
  failures=$((failures + 1))
fi

# Two Claude Code sessions both run this bridge, and one can report the window
# it last knew — the previous window's figures stamped with the current time.
# That made the stored reading alternate between windows.
echo
echo "window monotonicity"
rm -f "$workspace/whip-rate-limits.json"
current='{"rate_limits":{"five_hour":{"used_percentage":69,"resets_at":1786376400}}}'
previous='{"rate_limits":{"five_hour":{"used_percentage":96,"resets_at":1786356600}}}'

stored() { jq -r "$1" "$workspace/whip-rate-limits.json"; }
expect_stored() {
  local name=$1 expression=$2 want=$3
  checks=$((checks + 1))
  local got
  got="$(stored "$expression")"
  if [[ $got == "$want" ]]; then
    echo "  ok   $name"
  else
    echo "  FAIL $name — got $got, want $want"
    failures=$((failures + 1))
  fi
}

printf '%s' "$current" | "$script" >/dev/null
expect_stored "the live window is stored" '.five_hour_used_percentage' '69'

printf '%s' "$previous" | "$script" >/dev/null
expect_stored "an older window cannot overwrite a newer one" '.five_hour_used_percentage' '69'
expect_stored "and its reset instant is not adopted either" '.five_hour_resets_at' '1786376400'

printf '%s' '{"rate_limits":{"five_hour":{"used_percentage":75,"resets_at":1786376400}}}' | "$script" >/dev/null
expect_stored "usage rising within the window is taken" '.five_hour_used_percentage' '75'

printf '%s' '{"rate_limits":{"five_hour":{"used_percentage":52,"resets_at":1786376400}}}' | "$script" >/dev/null
expect_stored "a lagging session cannot talk usage back down" '.five_hour_used_percentage' '75'

printf '%s' '{"rate_limits":{"five_hour":{"used_percentage":5,"resets_at":1786394400}}}' | "$script" >/dev/null
expect_stored "a genuinely new window replaces the old one" '.five_hour_used_percentage' '5'

# Claude Code sends rate_limits only to subscribers, and only after the first
# API response. Absence therefore means either "not yet" or "never" — and the
# app renders a red fault for the first, so the bridge has to tell them apart.
echo
echo "sessions with no plan quota"
rm -f "$workspace/whip-rate-limits.json"

# current_usage null: an API response has not landed, so absence proves nothing.
expect_no_file() {
  local name=$1
  checks=$((checks + 1))
  if [[ -f "$workspace/whip-rate-limits.json" ]]; then
    echo "  FAIL $name — wrote $(cat "$workspace/whip-rate-limits.json")"
    failures=$((failures + 1))
  else
    echo "  ok   $name"
  fi
}

printf '%s' '{"context_window":{"current_usage":null}}' | "$script" >/dev/null
expect_no_file "a subscriber's first call is not labelled no-quota"

printf '%s' '{"context_window":{"current_usage":{"input_tokens":10}}}' | "$script" >/dev/null
expect_stored "a response with no rate limits records no plan quota" '.quota_source' 'none'
expect_stored "and records nothing else but the capture time" \
  '[keys[]] | join(",")' 'captured_at,quota_source'

rm -f "$workspace/whip-rate-limits.json"
printf '%s' '{"context_window":{"current_usage":null}}' |
  ANTHROPIC_API_KEY=placeholder-not-a-real-key "$script" >/dev/null
expect_stored "an API key is recognised on the first call" '.quota_source' 'none'

rm -f "$workspace/whip-rate-limits.json"
printf '%s' '{"context_window":{"current_usage":null}}' |
  CLAUDE_CODE_USE_BEDROCK=1 "$script" >/dev/null
expect_stored "so is Bedrock" '.quota_source' 'none'

rm -f "$workspace/whip-rate-limits.json"
printf '%s' '{"context_window":{"current_usage":null}}' |
  CLAUDE_CODE_USE_BEDROCK=0 "$script" >/dev/null
expect_no_file "but an explicitly disabled one is not a billing mode"

# The guard survives being told nothing. It does not survive being told there is
# nothing to guard, so a live subscription reading always outranks a heartbeat.
rm -f "$workspace/whip-rate-limits.json"
printf '%s' "$full" | "$script" >/dev/null
printf '%s' '{"context_window":{"current_usage":{"input_tokens":10}}}' | "$script" >/dev/null
expect_stored "no-quota cannot overwrite a fresh subscription reading" '.five_hour_used_percentage' '42'

# Past the app's 900s freshness limit that reading is not live anyway.
jq -c '.captured_at -= 1000' "$workspace/whip-rate-limits.json" >"$workspace/aged.json"
mv "$workspace/aged.json" "$workspace/whip-rate-limits.json"
printf '%s' '{"context_window":{"current_usage":{"input_tokens":10}}}' | "$script" >/dev/null
expect_stored "but it does replace a stale one" '.quota_source' 'none'

printf '%s' "$full" | "$script" >/dev/null
expect_stored "and a real reading always replaces no-quota" '.five_hour_used_percentage' '42'
expect_stored "restoring the subscription marker with it" '.quota_source' 'subscription'

checks=$((checks + 1))
residue="$(find "$workspace" -name '.whip-rate-limits.*' | wc -l | tr -d ' ')"
if [[ $residue == "0" ]]; then
  echo "  ok   still leaves no temporary files behind"
else
  echo "  FAIL $residue temporary file(s) left in the config directory"
  failures=$((failures + 1))
fi

echo
echo "$((checks - failures))/$checks checks passed"
((failures == 0)) || exit 1
echo "All statusline tests passed."
