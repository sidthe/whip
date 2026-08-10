#!/usr/bin/env bash
#
# Render Whip's views to PNGs for design review, without running the app.
#
#   ./scripts/render-ui.sh [output-directory]

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output="${1:-$repo_root/.build/ui}"
: "${DEVELOPER_DIR:=/Applications/Xcode.app/Contents/Developer}"
export DEVELOPER_DIR

sdk="$(xcrun --show-sdk-path)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# WhipApp.swift carries @main, which collides with the renderer's own entry
# point, so it is the one file left out.
sources=("$repo_root"/Sources/WhipKit/*.swift)
for file in "$repo_root"/Sources/Whip/*.swift; do
  [[ $(basename "$file") == "WhipApp.swift" ]] || sources+=("$file")
done

# The widget's view is worth rendering too — it is the surface most often
# glanced at and least often run, and the one whose wrong states nobody sees.
# Its file declares the WidgetBundle entry point, so @main is stripped from the
# copy compiled here; nothing else about the view changes.
sed 's/^@main$//' "$repo_root/Sources/WhipWidget/WhipWidget.swift" >"$work/WhipWidget.swift"
sources+=("$work/WhipWidget.swift")

swiftc -sdk "$sdk" -target arm64-apple-macos13.0 \
  "${sources[@]}" "$repo_root/scripts/ui-preview/main.swift" \
  -o "$work/render-ui"

"$work/render-ui" "$output"
echo "rendered into $output"
