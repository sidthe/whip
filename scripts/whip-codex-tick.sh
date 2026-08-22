#!/usr/bin/env bash
# Run one Codex tick only when Whip's minimal gate state permits it.

set -euo pipefail

codex_home="${CODEX_HOME:-$HOME/.codex}"
state_file="${WHIP_CODEX_STATE_FILE:-$HOME/Library/Application Support/Whip/codex-gate.json}"
template="${WHIP_CODEX_TEMPLATE:-$codex_home/whip/codex-active.md}"
hook_config="$codex_home/hooks.json"
guard="$codex_home/whip/codex-sensitive-data-guard.py"

fail() { printf 'whip: %s\n' "$1" >&2; exit 2; }

command -v jq >/dev/null 2>&1 || fail "jq is required"
command -v codex >/dev/null 2>&1 || fail "Codex is not installed"
[[ -r $state_file ]] || fail "Codex gate state is missing; open Whip and refresh"
[[ -r $template ]] || fail "Codex work template is missing; reinstall Whip's Codex preview"
[[ -x $guard ]] || fail "the mandatory sensitive-data guard is missing"
[[ -r $hook_config ]] || fail "the mandatory Codex hook configuration is missing"

# Refuse autonomous execution if the exact guard installed with this helper is
# no longer configured. Codex itself still owns hook trust; this check prevents
# a silently removed configuration from turning into an unguarded run.
jq -e '
  [.hooks.PreToolUse[]?.hooks[]?.command // empty]
  | any(contains("codex-sensitive-data-guard.py"))
' "$hook_config" >/dev/null 2>&1 || fail "the mandatory Codex publishing guard is not configured"

schema="$(jq -r '.schemaVersion // empty' "$state_file" 2>/dev/null)"
state="$(jq -r '.state // empty' "$state_file" 2>/dev/null)"
[[ $schema == 1 ]] || fail "Codex gate state has an unsupported format"

case $state in
RESTING)
  reset="$(jq -r '.resetAt // empty' "$state_file")"
  if [[ -n $reset ]]; then
    printf 'Whip: Codex is resting until its quota resets.\n'
  else
    printf 'Whip: Codex is resting.\n'
  fi
  exit 0
  ;;
ACTIVE)
  updated="$(jq -er '.updatedAt | numbers' "$state_file" 2>/dev/null)" ||
    fail "Codex ACTIVE gate has no valid freshness timestamp"
  unix_now="$(date +%s)"
  jq -en --argjson updated "$updated" --argjson now "$unix_now" '
    (($now - 978307200) - $updated) as $age
    | $age >= -60 and $age <= 900
  ' >/dev/null || fail "Codex ACTIVE gate is stale; open Whip and refresh"
  ;;
*)
  fail "Codex gate state is invalid"
  ;;
esac

# Prompt over stdin avoids putting workflow text in the process list. `-C` is
# deliberately omitted: Codex inherits the caller's working directory, so the
# user's home path is not copied into arguments or Whip logs.
exec codex exec --approve-for-me --sandbox workspace-write - <"$template"
