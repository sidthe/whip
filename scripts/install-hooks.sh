#!/usr/bin/env bash
#
# Install the local secret/PII scan hooks.
#
# .git/hooks is not cloned, so a fresh clone has no local gate — only the CI
# job. CONTRIBUTING promises three layers; this is what delivers two of them.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scanner="$repo_root/.github/secret-scan.py"
hooks="$repo_root/.git/hooks"

[[ -f $scanner ]] || {
  echo "error: $scanner is missing" >&2
  exit 1
}
[[ -d $repo_root/.git ]] || {
  echo "error: not a git repository" >&2
  exit 1
}

mkdir -p "$hooks"
for stage in pre-commit pre-push; do
  cat >"$hooks/$stage" <<HOOK
#!/usr/bin/env bash
# Installed by scripts/install-hooks.sh
exec python3 "\$(git rev-parse --show-toplevel)/.github/secret-scan.py" --staged
HOOK
  chmod +x "$hooks/$stage"
  echo "installed .git/hooks/$stage"
done

echo
echo "Verify with:  python3 .github/secret-scan.py --tracked"
