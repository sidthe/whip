# Whip Codex tick — quota available

Do exactly one unit of work in the current repository, verify it in proportion
to its risk, report the result, and stop. Do not start a second unit.

Work comes only from unfinished local changes, an open pull request needing a
fix, or a GitHub issue explicitly labelled `status:queued` with no `needs:`
label. Prefer `prio:now`, then the oldest queued issue. An inbox issue may be
specified and moved to queued, but must not be built in the same tick. If
nothing qualifies, say so briefly and stop.

Never push, publish, open or merge a pull request, close an issue, or bypass a
secret/PII scan. Do not use `--no-verify`, disable hooks, or route publication
through a hosted tool, MCP tool, direct HTTP request, or another command to
evade the Bash publishing guard. A scanner finding blocks the tick: remove the
data, rotate a real credential if necessary, and report what remains.

For T1 or higher work, write or follow a spec under `docs/specs/`. UI work must
be inspected visually. Commit completed work locally with the issue number, set
the issue to `status:review` + `needs:check`, and leave pushing and closing to
the author. If a decision, access, or live action is required, add the matching
`needs:` label and stop instead of guessing.
