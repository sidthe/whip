# Security

## Reporting a vulnerability

Open a [private security advisory](https://github.com/sidthe/whip/security/advisories/new).
Please do not open a public issue for a vulnerability.

Expect an acknowledgement within a week. Whip is maintained by one person in
their spare time, so please be patient with fixes.

## What Whip touches

Understanding the blast radius matters more than a policy statement, so:

| | |
|---|---|
| **Network** | None. Whip makes no requests of any kind. There is no telemetry, no update check, no crash reporter. |
| **Reads** | `~/.claude/whip-rate-limits.json` and, for the local cost estimate, `*.jsonl` transcripts under the configured Claude projects directory (`~/.claude/projects` by default). |
| **Writes** | `~/.claude/loop.md`, its own preferences, and a small snapshot in its Application Support or App Group container. |
| **Never writes** | Anything inside a repository you are working on. |

Transcript content is parsed for token counts only. It is never copied,
summarised, logged or transmitted.

## Sandboxing

Whip ships **unsandboxed**. It needs to read `~/.claude/projects` and write
`~/.claude/loop.md`, and both are outside a sandbox container. The hardened
runtime is enabled.

If you would rather run it sandboxed, you would need to add the App Sandbox
entitlement and replace both paths with security-scoped bookmarks chosen by the
user. That is a reasonable contribution; it is not the default because it turns
first run into two file pickers.

## The loop file is executable intent

`~/.claude/loop.md` is read by Claude Code and shapes what an autonomous agent
does. Anyone who can write that file can influence your agent. It lives in your
home directory with your permissions — treat write access to `~/.claude` as
equivalent to write access to whatever your agent can reach.

The shipped instructions in `templates/` deliberately forbid pushing, opening
pull requests, force-pushing, and touching credentials. If you edit them, keep
those guards.
