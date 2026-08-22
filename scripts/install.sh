#!/usr/bin/env bash
#
# Build Whip and install it, the statusline bridge, and the Claude Code
# setting that connects them.
#
#   ./scripts/install.sh                 build, install to /Applications, wire up
#   ./scripts/install.sh --prefix ~/Applications
#   ./scripts/install.sh --no-statusline just the app
#   ./scripts/install.sh --codex        install the opt-in Codex preview gate
#   ./scripts/install.sh --unsigned      skip code signing (the widget will not work)
#   ./scripts/install.sh --dry-run       print what would happen
#
# Every step is idempotent: running it twice changes nothing the second time.

set -euo pipefail

PREFIX="/Applications"
INSTALL_STATUSLINE=1
DRY_RUN=0
SIGNED=1
INSTALL_CODEX=0
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
CREDENTIALS_SCANNER_DIR="${CREDENTIALS_SCANNER_DIR:-}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

while [[ $# -gt 0 ]]; do
  case $1 in
  --prefix)
    PREFIX="${2:?--prefix needs a path}"
    shift 2
    ;;
  --no-statusline)
    INSTALL_STATUSLINE=0
    shift
    ;;
  --unsigned)
    SIGNED=0
    shift
    ;;
  --codex)
    INSTALL_CODEX=1
    shift
    ;;
  --dry-run)
    DRY_RUN=1
    shift
    ;;
  -h | --help)
    sed -n '3,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  *)
    echo "unknown option: $1" >&2
    exit 2
    ;;
  esac
done

say() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}
run() {
  if ((DRY_RUN)); then
    printf '  would run: %s\n' "$*"
  else
    "$@"
  fi
}

# ---------------------------------------------------------------------------
# Prerequisites
# ---------------------------------------------------------------------------
say "Checking prerequisites"

[[ $(uname -s) == Darwin ]] || die "Whip is a macOS app; this is $(uname -s)."

macos_major=$(sw_vers -productVersion | cut -d. -f1)
((macos_major >= 13)) || die "macOS 13 or newer is required (found $(sw_vers -productVersion))."

command -v xcodebuild >/dev/null 2>&1 ||
  die "xcodebuild not found. Install Xcode 16.3+ from the App Store, then run:
       sudo xcode-select -s /Applications/Xcode.app"

if ! xcodebuild -version >/dev/null 2>&1; then
  die "xcodebuild is present but not usable. Command Line Tools alone cannot build
       an app bundle. Install full Xcode, then:
       sudo xcode-select -s /Applications/Xcode.app"
fi

command -v xcodegen >/dev/null 2>&1 ||
  die "xcodegen not found. Install it with:  brew install xcodegen"

command -v jq >/dev/null 2>&1 ||
  warn "jq not found. The statusline bridge needs it:  brew install jq"

if ((INSTALL_CODEX)); then
  command -v codex >/dev/null 2>&1 || die "Codex is not installed or is not on PATH"
  [[ -n $CREDENTIALS_SCANNER_DIR ]] ||
    die "Codex automation requires a separately provisioned publishing guard; it is not part of the public installation."
  [[ -f $CREDENTIALS_SCANNER_DIR/secret_scan.py ]] ||
    die "the configured Codex publishing guard is unavailable"
  [[ -f $CREDENTIALS_SCANNER_DIR/claude-code/pretooluse-git-guard.py ]] ||
    die "the credentials scanner's PreToolUse guard is missing"
  if ((!DRY_RUN)); then
    "$CREDENTIALS_SCANNER_DIR/install.sh" --self-test
  else
    echo "  would verify the canonical credentials scanner"
  fi
fi

echo "  macOS $(sw_vers -productVersion)"
echo "  $(xcodebuild -version | head -1)"
echo "  xcodegen $(xcodegen --version 2>&1 | tr -d '\n')"

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
say "Generating the Xcode project"
run xcodegen generate --quiet

# The widget extension needs a real signature.
#
# An unsigned build gets an ad-hoc signature with NO entitlements, so the App
# Group is stripped, the widget cannot read anything the app writes, and
# WidgetKit will not register the extension at all — it never appears in the
# gallery. The app itself works fine either way.
team=""
if ((SIGNED)); then
  identity="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Apple Develop")" || identity=""
  if [[ -n $identity ]]; then
    cn="$(sed -n 's/.*"\(.*\)".*/\1/p' <<<"$identity")"
    # The team id is the certificate's OU, not the value in parentheses after
    # the name in the common name. That parenthesised value is the certificate
    # id, and the two differ. Using it asks Xcode for a team that does not
    # exist — "No Account for Team ..." — while the real team, the one holding
    # the provisioning profiles, is the OU.
    team="$(
      security find-certificate -c "$cn" -p 2>/dev/null |
        openssl x509 -noout -subject 2>/dev/null |
        tr '/,' '\n' |
        sed -n 's/^[[:space:]]*OU[[:space:]]*=[[:space:]]*//p' |
        head -1
    )"
    echo "  signing as: $cn"
    if [[ -n $team ]]; then
      echo "  team: $team"
    else
      warn "Could not read the team id from the signing certificate. Building
       unsigned — the app will work, but the widget cannot be registered."
      SIGNED=0
    fi
  else
    warn "No Apple Development identity found. Building unsigned — the app will
       work, but there is no App Group without a team id, so the widget shows a
       placeholder. Nothing prompts for permission either. Open Xcode, sign in
       under Settings → Accounts, then re-run this script."
    SIGNED=0
  fi
fi

say "Building Whip (Release)"
build_dir="$repo_root/.build/xcode"
if ((SIGNED)); then
  # The group id is passed rather than left to project.yml's default, which
  # derives it from DEVELOPMENT_TEAM. Passing it keeps the two paths symmetric
  # with the unsigned one below, where there is no team and the default would
  # expand to a leading dot — an identifier no app can own.
  run xcodebuild build \
    -project Whip.xcodeproj \
    -scheme Whip \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath "$build_dir" \
    -allowProvisioningUpdates \
    CODE_SIGN_STYLE=Automatic \
    DEVELOPMENT_TEAM="$team" \
    WHIP_APP_GROUP="$team.group.com.sidthe.Whip" \
    -quiet
else
  # Empty on purpose. With no team there can be no valid group identifier, so
  # the app is built without one at all: it falls back to its own Application
  # Support directory, the widget shows a placeholder, and no permission
  # prompt can occur. Better than asking for a container that cannot work.
  run xcodebuild build \
    -project Whip.xcodeproj \
    -scheme Whip \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath "$build_dir" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGN_IDENTITY="" \
    WHIP_APP_GROUP="" \
    -quiet
fi

app="$build_dir/Build/Products/Release/Whip.app"
if ((DRY_RUN)); then
  echo "  would install: $app"
else
  [[ -d $app ]] || die "build finished but $app is missing"
  # A bundle that compiled without its templates cannot write a loop file, and
  # the failure would only appear at runtime.
  for template in loop-active.md loop-resting.md codex-active.md; do
    [[ -f "$app/Contents/Resources/$template" ]] ||
      die "$template is missing from the built app — the resources build phase is broken"
  done
fi

# ---------------------------------------------------------------------------
# Codex preview (explicit opt-in)
# ---------------------------------------------------------------------------
if ((INSTALL_CODEX)); then
  say "Installing the Codex preview gate"
  codex_whip="$CODEX_DIR/whip"
  run mkdir -p "$codex_whip"
  run cp scripts/whip-codex-tick.sh "$codex_whip/whip-codex-tick"
  run cp scripts/codex-sensitive-data-guard.py "$codex_whip/codex-sensitive-data-guard.py"
  run cp templates/codex-active.md "$codex_whip/codex-active.md"
  run chmod +x "$codex_whip/whip-codex-tick" "$codex_whip/codex-sensitive-data-guard.py"

  hooks="$CODEX_DIR/hooks.json"
  if ((DRY_RUN)); then
    echo "  would merge the mandatory publishing guard into $hooks"
  else
    python3 scripts/codex-hook-config.py install "$hooks" \
      "$codex_whip/codex-sensitive-data-guard.py" "$CREDENTIALS_SCANNER_DIR"
  fi
  echo "  installed $codex_whip/whip-codex-tick"
fi

# ---------------------------------------------------------------------------
# Install the app
# ---------------------------------------------------------------------------
say "Installing to $PREFIX"
destination="$PREFIX/Whip.app"

if [[ -d $destination ]]; then
  # Quit a running copy, or the replacement silently leaves the old one resident.
  if pgrep -x Whip >/dev/null 2>&1; then
    say "Quitting the running copy"
    run osascript -e 'quit app "Whip"' 2>/dev/null || true
    run sleep 1
  fi
  run rm -rf "$destination"
fi

run mkdir -p "$PREFIX"
run cp -R "$app" "$destination"
echo "  installed $destination"

# ---------------------------------------------------------------------------
# Statusline bridge
# ---------------------------------------------------------------------------
if ((INSTALL_STATUSLINE)); then
  say "Installing the statusline bridge"
  run mkdir -p "$CLAUDE_DIR"
  run cp scripts/whip-statusline.sh "$CLAUDE_DIR/whip-statusline.sh"
  run chmod +x "$CLAUDE_DIR/whip-statusline.sh"
  echo "  installed $CLAUDE_DIR/whip-statusline.sh"

  settings="$CLAUDE_DIR/settings.json"
  say "Wiring it into $settings"

  if ((DRY_RUN)); then
    echo "  would merge statusLine into $settings"
  elif ! command -v python3 >/dev/null 2>&1; then
    warn "python3 not found; add this to $settings by hand:
    \"statusLine\": { \"type\": \"command\", \"command\": \"~/.claude/whip-statusline.sh\", \"refreshInterval\": 15 }"
  else
    python3 - "$settings" <<'PYTHON'
import json, os, shutil, sys

path = sys.argv[1]
desired = {
    "type": "command",
    "command": "~/.claude/whip-statusline.sh",
    "refreshInterval": 15,
}

settings = {}
if os.path.exists(path):
    try:
        with open(path) as handle:
            settings = json.load(handle)
    except (json.JSONDecodeError, OSError) as error:
        # Never overwrite a file we could not parse: a malformed settings.json
        # makes Claude Code ignore every setting in it, and clobbering the
        # user's hooks would be a far worse outcome than not installing.
        print(f"  settings.json could not be parsed ({error}).")
        print("  Not touching it. Fix the JSON, then add:")
        print(f'    "statusLine": {json.dumps(desired)}')
        sys.exit(0)

existing = settings.get("statusLine")
if existing == desired:
    print("  already configured")
    sys.exit(0)

if existing and existing.get("command") != desired["command"]:
    print(f"  replacing an existing statusLine: {existing.get('command')}")

if os.path.exists(path):
    shutil.copy2(path, path + ".whip-backup")
    print(f"  backed up to {os.path.basename(path)}.whip-backup")

settings["statusLine"] = desired
os.makedirs(os.path.dirname(path), exist_ok=True)
temporary = path + ".whip-tmp"
with open(temporary, "w") as handle:
    json.dump(settings, handle, indent=2)
    handle.write("\n")
os.replace(temporary, path)
print("  statusLine configured")
PYTHON
  fi
fi

# ---------------------------------------------------------------------------
say "Done"
cat <<EOF

  Open Whip from $PREFIX, or:   open -a Whip

  The widget: right-click the desktop (or open Notification Centre) → Edit
  Widgets → Whip. It appears only once the app has been launched at least once
  from $PREFIX. Running the WhipWidget scheme directly in Xcode is not a
  supported path and fails with "Failed to load widget".

  The quota figures appear after Claude Code's next response — the bridge only
  runs while a session is alive. Until then Whip shows a local estimate and says
  so rather than pretending the number is current.

  Whip then maintains ~/.claude/loop.md. Start a loop in any repository with
  /loop and it will read that file.

  Uninstall with:  ./scripts/uninstall.sh
EOF
