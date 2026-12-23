#!/usr/bin/env python3
# Bộ lọc cho lệnh cài đặt (paru / pacman): đọc stdin, in y nguyên ra stdout (terminal vẫn
# thấy như cũ) và ghi tiến trình từng gói vào ~/.local/state/quantum/install-progress.json.
# Thanh «Cập nhật phần mềm» trong Cài đặt đọc file này (modules/personalize/InstallProgress.qml).
# Không bao giờ làm lỗi lệnh chính: mọi lỗi ghi file đều bị bỏ qua.
import codecs
import json
import os
import re
import sys
import time

STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "quantum")
OUT = os.path.join(STATE, "install-progress.json")
STEP = re.compile(r"\((\d+)/(\d+)\)\s+(upgrading|installing|reinstalling|removing)\s+(\S+)")
DL = re.compile(r"^(\S+?)\.pkg\.tar\.\S+\s.*?(\d{1,3})%")
VER = re.compile(r"^(.+)-[^-]+-[^-]+-[^-]+$")   # bỏ phần phiên bản: nombre-ver-rel-arch
ANSI = re.compile(r"\x1b(\[[0-9;?<>=]*[ -/]*[@-~]|[()][A-Z0-9]|\][^\x07\x1b]*(\x07|\x1b\\)|[=>78])")
# curl: «  6 92.93M   6 5.59M  0 ...» -> cột thứ 3 là % đã nhận
CURL = re.compile(r"^(\d{1,3})\s+\S+\s+(\d{1,3})\s+\S+\s+\d+\s+\d+\s+\S+\s+\d+")
CURL_HEAD = re.compile(r"^(%\s+Total|Dload\s+Upload|\*\*\s+Resuming)")
MAKING = re.compile(r"^==>\s+Making package:\s+(\S+)")
GROUP = re.compile(r"^(?:Packages|Aur|Repo|Repository|AUR)\s*\((\d+)\)\s+(.*)$")
BUILD = re.compile(r"^==>\s+(Validating|Extracting|Starting|Entering fakeroot|Creating|Finished|Tidying|Checking)", re.I)

LOG_MAX = 14
BAR = re.compile(r"(\[[#\-.o ]{5,}\]|\d+(\.\d+)?\s*[KMG]i?B/s|^\s*%\s+Total|^\s*\d+\s+\d+\s+\d+)")
log = []      # các dòng gần nhất (đã bỏ mã màu) để popup hiện từng bước
log_bar = False

pkgs = {}     # name -> {"pct": int, "state": str}
order = []
total = 0
last = 0.0


def name_of(fname):
    m = VER.match(fname)
    return m.group(1) if m else fname


cur = ""   # gói AUR đang build


def cur_set(name):
    global cur
    cur = name


def put(name):
    if name not in pkgs:
        pkgs[name] = {"pct": 0, "state": "queued"}
        order.append(name)
    return pkgs[name]


def add_log(line):
    # dòng thanh tải (cập nhật liên tục) ghi đè dòng thanh trước, không làm tràn log
    global log_bar
    text = line[:140]
    is_bar = bool(BAR.search(line)) or text.startswith("↓")
    if is_bar and log_bar and log:
        log[-1] = text
    else:
        log.append(text)
        del log[:-LOG_MAX]
    log_bar = is_bar


def feed(line):
    global total
    line = ANSI.sub("", line).strip()
    if not line:
        return
    if CURL_HEAD.search(line):
        return
    m = CURL.search(line)
    if m and cur:
        p = put(cur)
        p["pct"] = min(80, int(int(m.group(2)) * 0.8))   # tải ≈ 80% công việc, phần còn lại là build + cài
        p["state"] = "downloading"
        add_log("↓ " + cur + " " + m.group(2) + "%")
        return
    add_log(line)
    m = MAKING.search(line)
    if m:
        cur_set(m.group(1))
        p = put(cur)
        p["state"] = "downloading"
        return
    if cur and BUILD.search(line):
        p = put(cur)
        if p["state"] != "done":
            p["pct"] = max(p["pct"], 85)
            p["state"] = "building"
        return
    m = GROUP.search(line)
    if m:
        for tok in m.group(2).split():
            put(re.sub(r"-[^-]+-[^-]+$", "", tok))
        return
    m = STEP.search(line)
    if m:
        total = max(total, int(m.group(2)))
        # the previous step already finished
        for k in order:
            if pkgs[k]["state"] == "installing":
                pkgs[k]["state"] = "done"
        p = put(m.group(4))
        p["pct"], p["state"] = 100, "installing"
        return
    m = DL.search(line)
    if m:
        p = put(name_of(m.group(1)))
        p["pct"] = int(m.group(2))
        p["state"] = "downloading" if p["pct"] < 100 else "queued"


def write(active):
    n = max(total, len(pkgs))
    done = sum(1 for p in pkgs.values() if p["state"] == "done")
    # % tổng = trung bình % từng gói (gói đang cài tính 90%, xong tính 100%); chỉ chạm 100 khi lệnh kết thúc
    acc = sum(100 if p["state"] == "done" else min(p["pct"], 90 if p["state"] == "installing" else 99)
              for p in pkgs.values())
    pct = 100 if (not active and n and done == n) else (min(99, int(acc / n)) if n else 0)
    data = {
        "active": active,
        "total": n,
        "done": done,
        "percent": pct,
        "packages": [dict(name=k, **pkgs[k]) for k in order],
        "log": log,
    }
    try:
        os.makedirs(STATE, exist_ok=True)
        tmp = OUT + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        os.replace(tmp, OUT)
    except OSError:
        pass


def main():
    global last
    dec = codecs.getincrementaldecoder("utf-8")(errors="replace")
    tail = ""
    write(True)
    while True:
        try:
            b = os.read(0, 4096)
        except OSError:
            break
        if not b:
            break
        try:
            sys.stdout.buffer.write(b)
            sys.stdout.buffer.flush()
        except OSError:
            pass
        tail += dec.decode(b)
        parts = re.split(r"[\r\n]", tail)
        tail = parts.pop()
        for line in parts:
            feed(line)
        if time.monotonic() - last > 0.2:
            write(True)
            last = time.monotonic()
    feed(tail)
    # Cuối lệnh: mọi gói đã cài thì đánh dấu xong
    for k in order:
        if pkgs[k]["state"] in ("installing", "queued", "downloading", "building"):
            pkgs[k]["state"] = "done"
            pkgs[k]["pct"] = 100
    write(False)


if __name__ == "__main__":
    main()
