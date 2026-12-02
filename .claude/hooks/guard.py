#!/usr/bin/env python3
"""PreToolUse hook — chỉ hỏi xác nhận với `git push` và `rm -rf`; mọi thứ khác không hỏi.
`git add/commit` vẫn bị chặn trừ khi prompt yêu cầu (git-allow.py).
"""
import json, os, re, shlex, sys, tempfile

data = json.load(sys.stdin)
tool = data.get("tool_name", "")
inp = data.get("tool_input", {}) or {}

def out(decision, reason):
    print(json.dumps({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": decision,
        "permissionDecisionReason": reason}}))
    sys.exit(0)

ENV_FILE = re.compile(r"(^|/)\.env(\.[^/\s]*)?$|(^|/)[^/\s]*\.env$")

GATED = {"add", "commit", "push"}                      # deny trừ khi prompt yêu cầu
READONLY = {"status", "diff", "log", "show", "blame", "grep", "ls-files", "ls-tree",
            "rev-parse", "rev-list", "describe", "shortlog", "cat-file", "diff-tree",
            "show-ref", "name-rev", "merge-base", "for-each-ref", "count-objects",
            "check-ignore", "fetch", "version", "help", "whatchanged", "diff-index",
            "diff-files", "range-diff", "ls-remote", "show-branch", "verify-commit"}
ALWAYS_ASK = {"rebase", "merge", "cherry-pick", "revert", "pull", "am", "filter-branch",
              "filter-repo", "prune", "rm", "send-email", "request-pull", "replace", "bisect"}
GIT_OPTS_WITH_ARG = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path"}
SEPARATORS = set("();|&")

def user_allowed():
    sid = re.sub(r"[^\w-]", "", data.get("session_id") or "nosession")
    try:
        with open(os.path.join(tempfile.gettempdir(), f"claude-git-allow-{sid}.json")) as f:
            return set(json.load(f))
    except Exception:
        return set()

def has(args, *flags):
    return any(a in flags or any(a.startswith(f + "=") for f in flags if f.startswith("--")) for a in args)

def classify(sub, args, allowed):
    """Trả về (decision, reason) với decision ∈ deny/ask/allow/None."""
    if sub == "push":
        return "ask", "git push — cần xác nhận."
    if sub in GATED and sub not in allowed:
        return "deny", (f"git {sub} bị chặn mặc định. Chỉ chạy khi bạn yêu cầu rõ trong prompt "
                        f"(vd: 'commit', 'git add').")
    return None, ""

def analyze(cmd, allowed, depth=0):
    """Trả về (danh sách (decision, reason) của từng lệnh git, chỉ_git_và_an_toàn)."""
    if depth > 3:
        return [], False
    try:
        lexer = shlex.shlex(cmd, posix=True, punctuation_chars=True)
        lexer.whitespace_split = True
        toks = list(lexer)
    except ValueError:
        toks = cmd.split()

    results, only_git, i = [], True, 0
    # tách thành các segment theo toán tử ; && || | &
    segs, cur = [], []
    for t in toks:
        if t and set(t) <= SEPARATORS:
            segs.append(cur); cur = []
        else:
            cur.append(t)
    segs.append(cur)

    for seg in segs:
        if not seg:
            continue
        # bỏ qua gán biến môi trường đầu segment
        k = 0
        while k < len(seg) and re.match(r"^[A-Za-z_]\w*=", seg[k]):
            k += 1
        head = seg[k:]
        # `bash -c '<cmd>'` / `sh -lc` — phân tích đệ quy
        for idx, tok in enumerate(seg):
            if idx > 0 and seg[idx - 1] in ("-c", "-lc") and re.search(r"\bgit\b", tok):
                sub_res, _ = analyze(tok, allowed, depth + 1)
                results += sub_res
        if not head or not (head[0] == "git" or head[0].endswith("/git")):
            only_git = False
            continue
        if any(set(t) & set("<>") and set(t) <= set("<>&0123456789") for t in head):
            only_git = False           # có redirect => không auto-allow
        j = 1
        while j < len(head) and head[j].startswith("-"):
            opt = head[j]; j += 1
            if opt in GIT_OPTS_WITH_ARG:
                j += 1
        if j >= len(head):
            only_git = False
            continue
        results.append(classify(head[j], head[j + 1:], allowed))
    return results, only_git

if tool == "Bash":
    cmd = inp.get("command", "")
    results, only_git = analyze(cmd, user_allowed())
    for want in ("deny", "ask"):
        for dd, why in results:
            if dd == want:
                out(dd, why + " (.claude/hooks/guard.py)")
    if re.search(r"(^|[\s;&|(])rm\s+(-[a-zA-Z]*\s+)*(-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r|--recursive\s+(-\S+\s+)*--force|--force\s+(-\S+\s+)*--recursive)", cmd):
        out("ask", "rm -rf — cần xác nhận.")

sys.exit(0)
