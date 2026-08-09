Run `./work_manager.sh` and parse its output strictly.

- `RATE_LIMITED`, `BACKOFF`, or `IDLE`: stop immediately. Do not run further commands; wait for the next `/loop` cycle.
- `LOCAL_WORK_PENDING`: inspect `git diff`, finish the work, run relevant tests, and commit it.
- `GITHUB_ISSUE_AVAILABLE`: read the issue data printed by the script, implement it, test it, and commit with the issue number.

Circuit-breaker guardrail: if a tool/API/test error persists, do not retry the same action. Run:

```bash
date -v+1H +%s > .rate_limit_lock
```

Then end the cycle immediately. Start the loop in a persistent terminal session with `/loop 15m`.
