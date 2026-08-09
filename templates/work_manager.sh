#!/bin/bash
# Whip's local state manager. Install this as ./work_manager.sh in an
# automation project and run: chmod +x work_manager.sh
set -euo pipefail

state_file=".whip_queue_state.json"

publish_status() {
    local status="$1"
    local issue="${2:-null}"
    local temp_file="${state_file}.tmp"
    jq -n --arg status "$status" --argjson issue "$issue" --argjson updated_at "$(date +%s)" \
        '{status: $status, issue: $issue, updated_at: $updated_at}' > "$temp_file"
    mv "$temp_file" "$state_file"
    echo "STATUS: $status"
}

# 1. Enforce Whip's pause / backoff window.
if [[ -f .rate_limit_lock ]]; then
    unlock_time="$(tr -dc '0-9' < .rate_limit_lock)"
    if [[ "$unlock_time" =~ ^[0-9]+$ ]] && (( $(date +%s) < unlock_time )); then
        publish_status "RATE_LIMITED"
        exit 0
    fi
    rm -f .rate_limit_lock
fi

# 2. Never start new remote work while the current checkout has uncommitted work.
if ! git diff-index --quiet HEAD --; then
    publish_status "LOCAL_WORK_PENDING"
    exit 0
fi

# 3. Poll GitHub locally. Claude is invoked only after actual work is found.
if ! next_issue="$(gh issue list --state open --limit 1 --json number,title,body --jq '.[0]')"; then
    # Avoid retry loops when GitHub/the network is unavailable.
    date -v+1H +%s > .rate_limit_lock
    publish_status "BACKOFF"
    exit 0
fi

if [[ "$next_issue" != "null" && -n "$next_issue" ]]; then
    issue_summary="$(printf '%s' "$next_issue" | jq '{number, title}')"
    publish_status "GITHUB_ISSUE_AVAILABLE" "$issue_summary"
    echo "Issue Data: $next_issue"
    exit 0
fi

publish_status "IDLE"
