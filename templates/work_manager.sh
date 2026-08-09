#!/usr/bin/env bash
#
# Whip queue manager — decides whether there is work to do, without spending a
# single token. Installed by Whip, or copied here by hand; either way this is
# the only copy, so the app and the README cannot drift apart.
#
# Prints "STATUS: <status>" then optional "key: value" lines, publishes
# .whip_queue_state.json for the menu bar, and always exits 0. A non-zero exit
# would read as a broken tick rather than as "nothing to do", and the loop
# would start reasoning about the harness instead of the work.

set -uo pipefail

BUDGET_5H_PCT="${BUDGET_5H_PCT:-90}"
BUDGET_7D_PCT="${BUDGET_7D_PCT:-95}"
RATE_LIMIT_STALE_SECS="${RATE_LIMIT_STALE_SECS:-900}"
SKIP_LABELS="${SKIP_LABELS:-agent:blocked,agent:wip,tracking}"
SKIP_ISSUES="${SKIP_ISSUES:-}"

# Whip's statusline bridge writes whip-rate-limits.json. Installs carrying the
# pre-rename script still write claude-loop-monitor-rate-limits.json.
if [[ -z ${RATE_LIMIT_FILE:-} ]]; then
  for candidate in "$HOME/.claude/whip-rate-limits.json" \
                   "$HOME/.claude/claude-loop-monitor-rate-limits.json"; do
    [[ -r $candidate ]] && RATE_LIMIT_FILE=$candidate && break
  done
  RATE_LIMIT_FILE="${RATE_LIMIT_FILE:-$HOME/.claude/whip-rate-limits.json}"
fi

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 0

state_file=".whip_queue_state.json"

# Publish the status where Whip can read it, then print it. Whip shows this in
# the menu bar without making any network request of its own.
publish() {
  local status=$1 detail=${2:-}
  if command -v jq >/dev/null 2>&1; then
    jq -n --arg s "$status" --arg d "$detail" --argjson t "$(date +%s)" \
      '{status:$s, updated_at:$t, detail:$d}' >"$state_file.tmp" 2>/dev/null &&
      mv "$state_file.tmp" "$state_file"
  fi
  echo "STATUS: $status"
  [[ -n $detail ]] && echo "$detail"
  return 0
}

human_duration() {
  local secs=$1 h m
  ((secs < 0)) && secs=0
  h=$((secs / 3600))
  m=$(((secs % 3600) / 60))
  if ((h > 0)); then printf '%dh %dm' "$h" "$m"; else printf '%dm' "$m"; fi
}

now=$(date +%s)

# ---------------------------------------------------------------------------
# 1. Whip's circuit breaker.
#
# Checked before anything else, so switching Autonomous Loop off in the menu
# bar stops the queue immediately and unconditionally. Whip writes the reset
# instant into the file, so there is nothing to guess.
# ---------------------------------------------------------------------------
if [[ -f .rate_limit_lock ]]; then
  unlock=$(tr -dc '0-9' <.rate_limit_lock)
  if [[ $unlock =~ ^[0-9]+$ ]] && ((now < unlock)); then
    publish RATE_LIMITED "resumes_in: $(human_duration $((unlock - now)))"
    exit 0
  fi
  rm -f .rate_limit_lock
fi

# ---------------------------------------------------------------------------
# 2. Usage windows.
#
# The figures come from Claude Code itself via the statusline bridge, carrying
# exact reset instants. The bridge only refreshes while a session is alive, so
# a stale file means "unknown" and must fall through to real work: treating
# stale as exhausted is a deadlock, since nothing running is what makes it stale.
# ---------------------------------------------------------------------------
if [[ -r $RATE_LIMIT_FILE ]] && command -v jq >/dev/null 2>&1; then
  captured_at=$(jq -r '.captured_at // empty' "$RATE_LIMIT_FILE" 2>/dev/null)

  if [[ -n $captured_at ]] && ((now - captured_at <= RATE_LIMIT_STALE_SECS)); then
    while IFS=$'\t' read -r window used resets_at; do
      [[ -z ${used:-} || -z ${resets_at:-} ]] && continue

      case $window in
      five_hour) threshold=$BUDGET_5H_PCT ;;
      *) threshold=$BUDGET_7D_PCT ;;
      esac

      used_int=${used%%.*}
      [[ -z $used_int ]] && continue

      if ((used_int >= threshold)) && ((resets_at > now)); then
        publish BUDGET_EXHAUSTED "window: ${window/_/ } at ${used_int}% (threshold ${threshold}%), resets in $(human_duration $((resets_at - now)))"
        exit 0
      fi
    done < <(jq -r '
      [
        ["five_hour", .five_hour_used_percentage, .five_hour_resets_at],
        ["seven_day", .seven_day_used_percentage, .seven_day_resets_at]
      ][] | @tsv' "$RATE_LIMIT_FILE" 2>/dev/null)
  fi
fi

# ---------------------------------------------------------------------------
# 3. Unfinished local work.
#
# --porcelain rather than `git diff-index --quiet HEAD --`, which ignores
# untracked files: a feature made entirely of new files would otherwise read as
# a clean tree and the loop would start something else on top of it.
# ---------------------------------------------------------------------------
if ! git rev-parse --git-dir >/dev/null 2>&1; then
  publish IDLE "note: not a git repository"
  exit 0
fi

# Whip's own runtime files are not work. Without this the state file written a
# moment ago reads as an uncommitted change, the project reports
# LOCAL_WORK_PENDING on every tick, and the issue queue is never reached.
changes=$(git status --porcelain 2>/dev/null |
  grep -v -e ' \.whip_queue_state\.json$' -e ' \.rate_limit_lock$' \
          -e '\.whip_queue_state\.json$' -e '\.rate_limit_lock$')
if [[ -n $changes ]]; then
  count=$(echo "$changes" | wc -l | tr -d ' ')
  publish LOCAL_WORK_PENDING "branch: $(git rev-parse --abbrev-ref HEAD 2>/dev/null), $count change(s)"
  echo "$changes" | head -40
  ((count > 40)) && echo "  … and $((count - 40)) more"
  exit 0
fi

# ---------------------------------------------------------------------------
# 4. The issue queue.
#
# Oldest first, so it drains FIFO instead of re-picking whatever was filed most
# recently on every tick and starving everything behind it.
# ---------------------------------------------------------------------------
if ! command -v gh >/dev/null 2>&1; then
  publish IDLE "note: gh CLI not installed — issue queue not checked"
  exit 0
fi

if ! gh auth status >/dev/null 2>&1; then
  publish IDLE "note: gh CLI not authenticated — issue queue not checked"
  exit 0
fi

if ! issues=$(gh issue list --state open --limit 100 --json number,title,labels 2>/dev/null); then
  publish IDLE "note: could not reach GitHub — will retry next tick"
  exit 0
fi

if [[ -z $issues || $issues == "[]" ]]; then
  publish IDLE "note: no open issues"
  exit 0
fi

next=$(jq -r \
  --arg skip_labels "$SKIP_LABELS" \
  --arg skip_issues "$SKIP_ISSUES" '
  ($skip_labels | split(",") | map(select(length > 0))) as $bad_labels
  | ($skip_issues | split(",") | map(select(length > 0) | tonumber)) as $bad_numbers
  | map(select(
      (.number as $n | $bad_numbers | index($n) | not)
      and ([.labels[].name] | any(. as $l | $bad_labels | index($l)) | not)
    ))
  | sort_by(.number)
  | .[0]
  | if . == null then empty
    else "\(.number)\t\(.title)\t\([.labels[].name] | join(", "))"
    end' <<<"$issues" 2>/dev/null)

if [[ -n $next ]]; then
  IFS=$'\t' read -r number title labels <<<"$next"
  publish GITHUB_ISSUE_AVAILABLE "issue: #$number — $title"
  echo "labels: ${labels:-none}"
  exit 0
fi

publish IDLE "note: all open issues are skipped or claimed"
exit 0
