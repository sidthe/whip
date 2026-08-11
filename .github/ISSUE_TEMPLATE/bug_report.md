---
name: Bug report
about: Something Whip does wrong
labels: bug
---

**What happened, and what did you expect instead?**

**Whip's state when it happened**
- Loop state shown in the popover (Working / Resting / Not managed):
- Quota reading, and whether it was captioned as stale:
- macOS version:
- Whip version (menu bar → Settings, or the tag you built):

**The loop file**
```
head -6 ~/.claude/loop.md
```

**Logs** — Whip logs every loop-state transition:
```
log show --last 30m --predicate 'subsystem == "com.sidthe.Whip"' --info
```

**Anything else**
