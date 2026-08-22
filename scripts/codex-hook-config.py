#!/usr/bin/env python3
"""Atomically add or remove Whip's exact Codex hook entry."""

from __future__ import annotations

import json
import os
import shlex
import shutil
import sys


MARKER = "codex-sensitive-data-guard.py"


def load(path: str) -> dict:
    if not os.path.exists(path):
        return {}
    with open(path) as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise ValueError("hooks.json must contain an object")
    return value


def write(path: str, value: dict) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path):
        shutil.copy2(path, path + ".whip-backup")
    temporary = path + ".whip-tmp"
    with open(temporary, "w") as handle:
        json.dump(value, handle, indent=2)
        handle.write("\n")
    os.replace(temporary, path)


def groups(settings: dict) -> list:
    hooks = settings.setdefault("hooks", {})
    if not isinstance(hooks, dict):
        raise ValueError("hooks must be an object")
    pre = hooks.setdefault("PreToolUse", [])
    if not isinstance(pre, list):
        raise ValueError("hooks.PreToolUse must be an array")
    return pre


def install(path: str, adapter: str, scanner: str) -> None:
    settings = load(path)
    pre = groups(settings)
    pre[:] = [entry for entry in pre if MARKER not in json.dumps(entry)]
    command = (
        f"CREDENTIALS_SCANNER_DIR={shlex.quote(scanner)} "
        f"python3 {shlex.quote(adapter)}"
    )
    pre.append({
        "description": "Whip mandatory secret/PII publishing gate",
        "matcher": "^Bash$",
        "hooks": [{
            "type": "command",
            "command": command,
            "timeout": 60,
            "statusMessage": "Scanning for secrets and PII",
        }],
    })
    write(path, settings)


def remove(path: str) -> bool:
    settings = load(path)
    pre = groups(settings)
    kept = [entry for entry in pre if MARKER not in json.dumps(entry)]
    if len(kept) == len(pre):
        return False
    pre[:] = kept
    write(path, settings)
    return True


def main() -> int:
    try:
        if len(sys.argv) == 5 and sys.argv[1] == "install":
            install(sys.argv[2], sys.argv[3], sys.argv[4])
            print("Codex publishing guard configured; review and trust it on first Codex launch")
            return 0
        if len(sys.argv) == 3 and sys.argv[1] == "remove":
            changed = remove(sys.argv[2])
            print("Codex publishing guard removed" if changed else "no Whip Codex hook to remove")
            return 0
    except (OSError, ValueError, json.JSONDecodeError) as error:
        # A parse error may include a line/column, never file contents. Keep the
        # path out of this message because it can contain the account username.
        print(f"Codex hook configuration refused: {type(error).__name__}", file=sys.stderr)
        return 1
    print("usage: codex-hook-config.py install HOOKS ADAPTER SCANNER | remove HOOKS", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
