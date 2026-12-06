#!/usr/bin/env python3
"""dshctl - trợ thủ cho app DeepSeek Harness của Quantum Shell.

Quản lý server `dsh web` (Web UI của DeepSeek Harness) theo CỔNG, không theo file PID:
server chạy nền (setsid) nên sống tiếp sau khi đóng cửa sổ app, và có thể do người dùng
khởi động tay trong terminal - vì vậy muốn biết "đang chạy hay không" thì hỏi cổng.

Lệnh:
  dshctl.py status [--port N]              -> JSON {running, port, pid, workspace, dsh, log}
  dshctl.py start  [--port N] [--workspace W] [--dsh PATH]
                                           -> khởi động nền, chờ cổng mở, JSON kết quả
  dshctl.py stop   [--port N]              -> SIGTERM tiến trình đang nghe cổng, JSON kết quả
  dshctl.py set-workspace --workspace W    -> ghi ~/.config/quantum/dsh.json
  dshctl.py log [--lines N]                -> in N dòng cuối của log server
  dshctl.py clear-log                      -> làm rỗng log server

Mọi lệnh đều in JSON ra stdout (trừ `log`), lỗi cũng là JSON {"ok": false, "error": ...},
để phía QML chỉ cần JSON.parse. Không dùng thư viện ngoài.
"""

import argparse
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.parse

HOME = os.path.expanduser("~")
CONF_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"), "quantum")
STATE_DIR = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"), "quantum")
CONF_PATH = os.path.join(CONF_DIR, "dsh.json")
DEFAULT_LOG = os.path.join(STATE_DIR, "dsh-web.log")
DEFAULT_WORKSPACE = os.path.join(HOME, "Documents", "deepseek-harness")
DEFAULT_PORT = 3080
URL_STATE = os.path.join(STATE_DIR, "dsh-url.json")
LOG_ROTATE = 2 * 1024 * 1024   # 2 MB


def expand(path: str) -> str:
    """`~`, `~/x` -> đường dẫn tuyệt đối; giữ nguyên phần còn lại."""
    p = os.path.expanduser(str(path).strip())
    return os.path.abspath(p) if p else p


def port_open(port: int, timeout: float = 0.35) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        try:
            s.connect(("127.0.0.1", port))
            return True
        except OSError:
            return False


def listener_pids(port: int):
    """PID đang LISTEN trên cổng (nhờ `ss -p`). Rỗng nếu không đủ quyền xem tiến trình."""
    pids = set()
    ss = shutil.which("ss")
    if not ss:
        return pids
    try:
        out = subprocess.run([ss, "-ltnpH", "sport = :%d" % port],
                             capture_output=True, text=True, timeout=5).stdout
        pids.update(int(m) for m in re.findall(r"pid=(\d+)", out))
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    return pids


def dsh_web_pids(port: int):
    """Dự phòng khi `ss -p` không lộ PID: quét /proc tìm tiến trình `dsh … web …`."""
    want = str(port)
    found = set()
    try:
        names = os.listdir("/proc")
    except OSError:
        return found
    for name in names:
        if not name.isdigit():
            continue
        try:
            with open("/proc/%s/cmdline" % name, "rb") as fh:
                argv = [a.decode("utf-8", "replace") for a in fh.read().split(b"\0") if a]
        except OSError:
            continue
        if not argv:
            continue
        joined = " ".join(argv)
        if "dshctl" in joined or "dsh" not in joined:
            continue
        # `node …/dsh web --port 3080` hoặc `dsh web`
        if not re.search(r"(^|/)dsh\b", joined) or " web" not in " " + joined:
            continue
        if "--port" in argv:
            if want not in argv:
                continue
        elif port != DEFAULT_PORT:      # không ghi --port: dsh web dùng cổng mặc định
            continue
        found.add(int(name))
    return found


def resolve_dsh(explicit: str = "") -> str:
    if explicit:
        return expand(explicit)
    for cand in (shutil.which("dsh"), os.path.join(HOME, ".local", "bin", "dsh"),
                 "/usr/local/bin/dsh", "/usr/bin/dsh"):
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return ""


def read_url_state():
    try:
        with open(URL_STATE, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_url_state(port: int, pid, url: str) -> None:
    """Nhớ URL có launch token của server do app khởi động (token đổi mỗi lần chạy)."""
    try:
        os.makedirs(STATE_DIR, exist_ok=True)
        with open(URL_STATE, "w", encoding="utf-8") as fh:
            json.dump({"port": port, "pid": pid, "url": url}, fh)
            fh.write("\n")
    except OSError:
        pass


def last_authenticated_url(log: str, port: int, since: int = 0) -> str:
    """Dòng `dsh web: http://…:PORT/?token=…` cuối cùng TRONG PHẦN LOG MỚI.

    `since` là kích thước log trước khi khởi động: token đổi mỗi lần chạy nên
    không được đọc token cũ của lần trước (nó sẽ 401).
    """
    try:
        with open(log, "r", encoding="utf-8", errors="replace") as fh:
            fh.seek(0, os.SEEK_END)
            size = fh.tell()
            fh.seek(max(since, size - 65536))
            data = fh.read()
    except OSError:
        return ""
    best = ""
    for line in data.splitlines():
        idx = line.find("dsh web: ")
        if idx < 0:
            continue
        candidate = line[idx + len("dsh web: "):].strip().split()[0]
        try:
            parsed = urllib.parse.urlsplit(candidate)
        except ValueError:
            continue
        if parsed.port == port and parsed.scheme in ("http", "https"):
            best = candidate
    return best


def read_cfg():
    try:
        with open(CONF_PATH, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def cfg_port(cfg, fallback: int) -> int:
    p = cfg.get("port")
    return p if isinstance(p, int) and 1 <= p <= 65535 else fallback


def status(port: int) -> dict:
    open_ = port_open(port)
    pids = sorted(listener_pids(port)) if open_ else []
    if open_ and not pids:
        pids = sorted(dsh_web_pids(port))
    cfg = read_cfg()
    url = ""
    if open_:
        st = read_url_state()
        if st.get("port") == port and (not pids or st.get("pid") in pids):
            url = st.get("url") or ""
    return {
        "ok": True,
        "running": open_,
        "url": url,
        "port": port,
        "pid": pids[0] if pids else None,
        "pids": pids,
        "workspace": expand(cfg.get("workspace") or DEFAULT_WORKSPACE),
        "dsh": resolve_dsh(cfg.get("dsh") or ""),
        "log": expand(cfg.get("log") or DEFAULT_LOG),
    }


def start(port: int, workspace: str, dsh: str, log: str) -> dict:
    if port_open(port):
        out = status(port)
        out.update({"ok": True, "started": False, "reason": "already-running"})
        return out

    ws = expand(workspace or DEFAULT_WORKSPACE)
    if not os.path.isdir(ws):
        return {"ok": False, "error": "workspace-missing", "detail": "Thư mục làm việc không tồn tại: " + ws}

    exe = resolve_dsh(dsh)
    if not exe or not os.path.isfile(exe):
        return {"ok": False, "error": "dsh-not-found",
                "detail": "Không tìm thấy lệnh dsh (npm i -g @deepseek-ai/dsh)."}

    os.makedirs(os.path.dirname(log), exist_ok=True)
    try:
        log_offset = os.path.getsize(log) if os.path.exists(log) else 0
    except OSError:
        log_offset = 0
    try:
        if os.path.exists(log) and os.path.getsize(log) > LOG_ROTATE:
            os.replace(log, log + ".1")
        fh = open(log, "ab")
    except OSError as exc:
        return {"ok": False, "error": "log-unwritable", "detail": str(exc)}

    env = dict(os.environ)
    env.setdefault("NO_COLOR", "1")
    try:
        proc = subprocess.Popen(
            [exe, "web", "--port", str(port), "--no-open"],  # app tự mở đúng URL có token
            cwd=ws, env=env, stdin=subprocess.DEVNULL, stdout=fh, stderr=subprocess.STDOUT,
            start_new_session=True, close_fds=True,
        )
    except OSError as exc:
        fh.close()
        return {"ok": False, "error": "spawn-failed", "detail": str(exc)}
    fh.close()

    deadline = time.time() + 25
    while time.time() < deadline:
        if port_open(port):
            break
        if proc.poll() is not None:      # thoát sớm (thiếu profile, lỗi cấu hình…)
            time.sleep(0.2)
            if port_open(port):
                break
            return {"ok": False, "error": "exited", "pid": proc.pid, "exit": proc.returncode,
                    "detail": "dsh web thoát khi khởi động - xem nhật ký.", "log": log}
        time.sleep(0.25)

    running = port_open(port)
    out = status(port)
    out.update({"ok": True, "started": running, "pid": out.get("pid") or proc.pid,
                "workspace": ws, "log": log})
    # URL có token được in ngay sau khi cổng mở; chờ thêm một nhịp nếu chưa thấy.
    url = ""
    announce_deadline = time.time() + 5
    while time.time() < announce_deadline:
        url = last_authenticated_url(log, port, log_offset)
        if url:
            break
        time.sleep(0.2)
    if url:
        out["url"] = url
        save_url_state(port, out.get("pid") or proc.pid, url)
    if not running:
        out.update({"ok": False, "error": "timeout", "detail": "dsh web không mở cổng %d sau 25s." % port})
    return out


def stop(port: int) -> dict:
    pids = sorted(listener_pids(port))
    if not pids:
        pids = sorted(dsh_web_pids(port))
    if not pids:
        return {"ok": False, "error": "not-running", "running": port_open(port), "port": port}
    killed = []
    for pid in pids:
        try:
            os.kill(pid, signal.SIGTERM)
            killed.append(pid)
        except OSError:
            pass
    deadline = time.time() + 8
    while time.time() < deadline and port_open(port):
        time.sleep(0.2)
    if port_open(port):
        for pid in pids:
            try:
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
        time.sleep(0.3)
    if not port_open(port):
        st = read_url_state()
        if st.get("port") == port:
            try:
                os.remove(URL_STATE)
            except OSError:
                pass
    return {"ok": True, "running": port_open(port), "port": port, "pids": killed}


def set_workspace(workspace: str) -> dict:
    ws = expand(workspace)
    if not ws:
        return {"ok": False, "error": "empty"}
    if not os.path.isdir(ws):
        return {"ok": False, "error": "workspace-missing", "detail": ws}
    cfg = read_cfg()
    cfg["workspace"] = ws
    os.makedirs(CONF_DIR, exist_ok=True)
    tmp = CONF_PATH + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(cfg, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    os.replace(tmp, CONF_PATH)
    return {"ok": True, "workspace": ws}


def clear_log(log: str) -> dict:
    try:
        open(log, "w").close()
    except OSError as exc:
        return {"ok": False, "error": "log-unwritable", "detail": str(exc)}
    return {"ok": True, "log": log}


def tail(path: str, lines: int) -> str:
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            data = fh.readlines()
    except OSError:
        return ""
    return "".join(data[-lines:])


def main() -> int:
    ap = argparse.ArgumentParser(description="Điều khiển server DeepSeek Harness (dsh web).")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("status")
    p.add_argument("--port", type=int, default=None)

    p = sub.add_parser("start")
    p.add_argument("--port", type=int, default=None)
    p.add_argument("--workspace", default="")
    p.add_argument("--dsh", default="")
    p.add_argument("--log", default="")

    p = sub.add_parser("stop")
    p.add_argument("--port", type=int, default=None)

    p = sub.add_parser("set-workspace")
    p.add_argument("--workspace", required=True)

    p = sub.add_parser("log")
    p.add_argument("--lines", type=int, default=200)

    sub.add_parser("clear-log")

    args = ap.parse_args()
    cfg = read_cfg()
    explicit_port = getattr(args, "port", None)
    port = explicit_port if explicit_port is not None else cfg_port(cfg, DEFAULT_PORT)
    if not isinstance(port, int) or not 1 <= port <= 65535:
        print(json.dumps({"ok": False, "error": "bad-port", "port": port}))
        return 2

    try:
        if args.cmd == "status":
            out = status(port)
        elif args.cmd == "start":
            out = start(port, args.workspace or cfg.get("workspace") or DEFAULT_WORKSPACE,
                        args.dsh or cfg.get("dsh") or "", args.log or expand(cfg.get("log") or DEFAULT_LOG))
        elif args.cmd == "stop":
            out = stop(port)
        elif args.cmd == "set-workspace":
            out = set_workspace(args.workspace)
        elif args.cmd == "log":
            sys.stdout.write(tail(expand(cfg.get("log") or DEFAULT_LOG), args.lines))
            return 0
        elif args.cmd == "clear-log":
            out = clear_log(expand(cfg.get("log") or DEFAULT_LOG))
        else:
            out = {"ok": False, "error": "bad-command"}
    except Exception as exc:                      # không để QML nhận stderr rỗng
        out = {"ok": False, "error": "exception", "detail": "%s: %s" % (type(exc).__name__, exc)}
    print(json.dumps(out, ensure_ascii=False))
    return 0 if out.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
