#!/usr/bin/env bash
#
# Remove Whip and everything it installed.
#
#   ./scripts/uninstall.sh              remove the app, bridge and setting
#   ./scripts/uninstall.sh --remove-loop  also delete ~/.claude/loop.md
#   ./scripts/uninstall.sh --codex       also remove the Codex preview gate
#   ./scripts/uninstall.sh --dry-run
#
# Deliberately does not touch ~/.claude/projects or any repository.

set -euo pipefail

PREFIX="/Applications"
REMOVE_LOOP=0
DRY_RUN=0
REMOVE_CODEX=0
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"

while [[ $# -gt 0 ]]; do
  case $1 in
  --prefix)
    PREFIX="${2:?--prefix needs a path}"
    shift 2
    ;;
  --remove-loop)
    REMOVE_LOOP=1
    shift
    ;;
  --dry-run)
    DRY_RUN=1
    shift
    ;;
  --codex)
    REMOVE_CODEX=1
    shift
    ;;
  -h | --help)
    sed -n '3,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  *)
    echo "unknown option: $1" >&2
    exit 2
    ;;
  esac
done

say() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
run() {
  if ((DRY_RUN)); then printf '  would run: %s\n' "$*"; else "$@"; fi
}
remove() {
  if [[ -e $1 || -L $1 ]]; then
    run rm -rf "$1"
    echo "  removed $1"
  fi
}

if pgrep -x Whip >/dev/null 2>&1; then
  say "Quitting Whip"
  run osascript -e 'quit app "Whip"' 2>/dev/null || true
  run sleep 1
fi

say "Removing the app"
remove "$PREFIX/Whip.app"

say "Removing the statusline bridge"
remove "$CLAUDE_DIR/whip-statusline.sh"
remove "$CLAUDE_DIR/whip-rate-limits.json"

say "Removing the statusLine setting"
settings="$CLAUDE_DIR/settings.json"
if [[ -f $settings ]] && command -v python3 >/dev/null 2>&1 && ((!DRY_RUN)); then
  python3 - "$settings" <<'PYTHON'
import json, os, shutil, sys

path = sys.argv[1]
try:
    with open(path) as handle:
        settings = json.load(handle)
except (json.JSONDecodeError, OSError) as error:
    print(f"  settings.json could not be parsed ({error}); leaving it alone")
    sys.exit(0)

statusline = settings.get("statusLine") or {}
if "whip-statusline" not in str(statusline.get("command", "")):
    print("  no Whip statusLine to remove")
    sys.exit(0)

shutil.copy2(path, path + ".whip-backup")
del settings["statusLine"]
temporary = path + ".whip-tmp"
with open(temporary, "w") as handle:
    json.dump(settings, handle, indent=2)
    handle.write("\n")
os.replace(temporary, path)
print("  statusLine removed (backup alongside)")
PYTHON
else
  echo "  skipped"
fi

say "Removing application state"
remove "$HOME/Library/Application Support/Whip"
# The group container is team-prefixed, and the team id is not known here, so
# every container matching the suffix is removed rather than one exact path.
for container in "$HOME/Library/Group Containers/"*group.com.sidthe.Whip; do
  [[ -e $container ]] && remove "$container"
done

if ((DRY_RUN)); then
  echo "  would run: defaults delete com.sidthe.Whip"
else
  defaults delete com.sidthe.Whip 2>/dev/null && echo "  removed preferences" || true
fi

if ((REMOVE_CODEX)); then
  say "Removing the Codex preview gate"
  remove "$CODEX_DIR/whip/whip-codex-tick"
  remove "$CODEX_DIR/whip/codex-sensitive-data-guard.py"
  remove "$CODEX_DIR/whip/codex-active.md"

  hooks="$CODEX_DIR/hooks.json"
  if [[ -f $hooks ]] && command -v python3 >/dev/null 2>&1 && ((!DRY_RUN)); then
    python3 scripts/codex-hook-config.py remove "$hooks"
  elif ((DRY_RUN)); then
    echo "  would remove Whip's exact PreToolUse entry from $hooks"
  fi
else
  say "Leaving the Codex preview gate in place (--codex to remove it)"
fi

# Opt-in, because the file may be one the user wrote themselves — and even a
# Whip-written one is harmless to leave behind.
if ((REMOVE_LOOP)); then
  say "Removing the loop file"
  remove "$CLAUDE_DIR/loop.md"
else
  say "Leaving $CLAUDE_DIR/loop.md in place (--remove-loop to delete it)"
fi

say "Done"
echo "  ~/.claude/projects and your repositories were not touched."
