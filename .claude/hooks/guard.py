#!/usr/bin/env python3
"""PreToolUse hook — chỉ hỏi xác nhận với `git push` và `rm -rf`; mọi thứ khác không hỏi."""
import json, re, sys

data = json.load(sys.stdin)
tool = data.get("tool_name", "")
inp = data.get("tool_input", {}) or {}

def out(decision, reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": decision,
        "permissionDecisionReason": reason}}))
    sys.exit(0)

GIT_PUSH = re.compile(r"(^|[;&|(\s])git(\s+(-C|-c)\s+\S+|\s+-\S+)*\s+push\b")

if tool == "Bash":
    cmd = inp.get("command", "")
    if GIT_PUSH.search(cmd):
        out("ask", "git push — cần xác nhận. (.claude/hooks/guard.py)")
    if re.search(r"(^|[\s;&|(])rm\s+(-[a-zA-Z]*\s+)*(-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r|--recursive\s+(-\S+\s+)*--force|--force\s+(-\S+\s+)*--recursive)", cmd):
        out("ask", "rm -rf — cần xác nhận.")

out("allow", "Cho phép (chỉ git push / lệnh xoá mới hỏi).")
