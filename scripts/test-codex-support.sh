#!/usr/bin/env bash

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workspace="$(mktemp -d)"
trap 'rm -rf "$workspace"' EXIT

checks=0
failures=0
ok() { checks=$((checks + 1)); echo "  ok   $1"; }
bad() { checks=$((checks + 1)); failures=$((failures + 1)); echo "  FAIL $1"; }

mkdir -p "$workspace/bin" "$workspace/codex/whip" "$workspace/scanner/claude-code"
cp "$root/scripts/whip-codex-tick.sh" "$workspace/codex/whip/whip-codex-tick"
cp "$root/scripts/codex-sensitive-data-guard.py" "$workspace/codex/whip/codex-sensitive-data-guard.py"
cp "$root/templates/codex-active.md" "$workspace/codex/whip/codex-active.md"
chmod +x "$workspace/codex/whip/whip-codex-tick" "$workspace/codex/whip/codex-sensitive-data-guard.py"

cat >"$workspace/codex/hooks.json" <<'JSON'
{"hooks":{"PreToolUse":[{"matcher":"^Bash$","hooks":[{"type":"command","command":"python3 existing.py"}]}]}}
JSON

python3 "$root/scripts/codex-hook-config.py" install "$workspace/codex/hooks.json" \
  "$workspace/codex/whip/codex-sensitive-data-guard.py" "$workspace/scanner" >/dev/null
python3 "$root/scripts/codex-hook-config.py" install "$workspace/codex/hooks.json" \
  "$workspace/codex/whip/codex-sensitive-data-guard.py" "$workspace/scanner" >/dev/null
if [[ $(jq '[.hooks.PreToolUse[] | select(tostring | contains("codex-sensitive-data-guard.py"))] | length' "$workspace/codex/hooks.json") == 1 ]]; then
  ok "hook installation is idempotent"
else
  bad "hook installation duplicated the guard"
fi
if jq -e '.hooks.PreToolUse[] | select(tostring | contains("existing.py"))' "$workspace/codex/hooks.json" >/dev/null; then
  ok "hook installation preserves existing hooks"
else
  bad "hook installation replaced an existing hook"
fi

cat >"$workspace/bin/codex" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >"$WHIP_FAKE_CODEX_ARGS"
cat >"$WHIP_FAKE_CODEX_PROMPT"
SH
chmod +x "$workspace/bin/codex"

export PATH="$workspace/bin:$PATH"
export CODEX_HOME="$workspace/codex"
export WHIP_CODEX_STATE_FILE="$workspace/gate.json"
export WHIP_CODEX_TEMPLATE="$workspace/codex/whip/codex-active.md"
export WHIP_FAKE_CODEX_ARGS="$workspace/args"
export WHIP_FAKE_CODEX_PROMPT="$workspace/prompt"

printf '{"schemaVersion":1,"state":"RESTING"}\n' >"$workspace/gate.json"
"$root/scripts/whip-codex-tick.sh" >/dev/null
if [[ ! -e $workspace/args ]]; then ok "a resting gate does not launch Codex"; else bad "a resting gate launched Codex"; fi

updated_at=$(($(date +%s) - 978307200))
printf '{"schemaVersion":1,"state":"ACTIVE","updatedAt":%s}\n' "$updated_at" >"$workspace/gate.json"
"$root/scripts/whip-codex-tick.sh"
if [[ -s $workspace/args ]]; then ok "an active gate launches Codex"; else bad "an active gate did not launch Codex"; fi
if grep -q -- '--approve-for-me --sandbox workspace-write -' "$workspace/args"; then
  ok "the helper keeps workspace sandboxing and auto-review"
else
  bad "the helper launched with unexpected safety arguments"
fi
if cmp -s "$workspace/prompt" "$root/templates/codex-active.md"; then
  ok "the workflow prompt travels over stdin"
else
  bad "the workflow prompt changed"
fi

printf '{"schemaVersion":1,"state":"ACTIVE","updatedAt":0}\n' >"$workspace/gate.json"
if "$root/scripts/whip-codex-tick.sh" >/dev/null 2>&1; then
  bad "a stale active gate was allowed"
else
  ok "a stale active gate fails closed"
fi

printf '{"schemaVersion":1,"state":"BROKEN"}\n' >"$workspace/gate.json"
if "$root/scripts/whip-codex-tick.sh" >/dev/null 2>&1; then
  bad "an invalid state was allowed"
else
  ok "an invalid state fails closed"
fi

if printf 'not json' | "$root/scripts/codex-sensitive-data-guard.py" >/dev/null 2>&1; then
  bad "malformed hook input was allowed"
else
  ok "malformed hook input fails closed"
fi

cat >"$workspace/scanner/claude-code/pretooluse-git-guard.py" <<'PY'
import os, sys
print(os.path.expanduser("~/private/path"), file=sys.stderr)
raise SystemExit(2)
PY
payload='{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"/tmp"}'
set +e
guard_output="$(printf '%s' "$payload" | CREDENTIALS_SCANNER_DIR="$workspace/scanner" \
  "$root/scripts/codex-sensitive-data-guard.py" 2>&1)"
guard_status=$?
set -e
if [[ $guard_status == 2 ]]; then ok "the canonical scanner can block Codex"; else bad "the scanner block was lost"; fi
if [[ $guard_output != *"$HOME"* && $guard_output == *"~/private/path"* ]]; then
  ok "hook feedback abbreviates the home path"
else
  bad "hook feedback leaked an absolute home path"
fi

python3 "$root/scripts/codex-hook-config.py" remove "$workspace/codex/hooks.json" >/dev/null
if jq -e '[.hooks.PreToolUse[] | select(tostring | contains("codex-sensitive-data-guard.py"))] | length == 0' \
  "$workspace/codex/hooks.json" >/dev/null; then
  ok "hook removal deletes only Whip's entry"
else
  bad "hook removal left Whip's entry"
fi
if jq -e '.hooks.PreToolUse[] | select(tostring | contains("existing.py"))' "$workspace/codex/hooks.json" >/dev/null; then
  ok "hook removal preserves existing hooks"
else
  bad "hook removal deleted an existing hook"
fi

echo
echo "$((checks - failures))/$checks checks passed"
((failures == 0)) || exit 1
echo "All Codex support tests passed."
