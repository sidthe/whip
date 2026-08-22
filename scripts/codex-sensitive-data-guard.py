#!/usr/bin/env python3
"""Codex adapter for the canonical credentials-scanner PreToolUse guard.

This file owns no detection rules. It validates Codex's hook envelope, delegates
to credentials-scanner, and removes the local home path from feedback before it
can enter a model transcript or report.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys


def block(message: str) -> int:
    print(message, file=sys.stderr)
    return 2


def main() -> int:
    raw = sys.stdin.buffer.read()
    try:
        payload = json.loads(raw)
    except (json.JSONDecodeError, UnicodeDecodeError):
        return block("BLOCKED: malformed Codex hook input; publication cannot be verified.")

    if payload.get("tool_name") != "Bash" or not isinstance(payload.get("tool_input"), dict):
        return block("BLOCKED: unsupported Codex hook input; publication cannot be verified.")
    if not isinstance(payload["tool_input"].get("command"), str):
        return block("BLOCKED: missing Bash command; publication cannot be verified.")

    scanner_root = os.environ.get(
        "CREDENTIALS_SCANNER_DIR",
        os.path.expanduser("~/Development/projects/credentials-scanner"),
    )
    guard = os.path.join(scanner_root, "claude-code", "pretooluse-git-guard.py")
    if not os.path.isfile(guard):
        return block(
            "BLOCKED: the canonical credentials scanner is unavailable; publication cannot be verified."
        )

    result = subprocess.run(
        [sys.executable, guard], input=raw, capture_output=True, check=False
    )
    home = os.path.expanduser("~")
    stdout = result.stdout.decode("utf-8", errors="replace").replace(home, "~")
    stderr = result.stderr.decode("utf-8", errors="replace").replace(home, "~")
    if stdout:
        sys.stdout.write(stdout)
    if stderr:
        sys.stderr.write(stderr)
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
