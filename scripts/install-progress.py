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
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")

pkgs = {}     # nombre -> {"pct": int, "state": str}
order = []
total = 0
last = 0.0


def name_of(fname):
    m = VER.match(fname)
    return m.group(1) if m else fname


def put(name):
    if name not in pkgs:
        pkgs[name] = {"pct": 0, "state": "queued"}
        order.append(name)
    return pkgs[name]


def feed(line):
    global total
    line = ANSI.sub("", line).strip()
    if not line:
        return
    m = STEP.search(line)
    if m:
        total = max(total, int(m.group(2)))
        # el paso anterior ya terminó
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
    data = {
        "active": active,
        "total": n,
        "done": done,
        "percent": int(100 * done / n) if n else 0,
        "packages": [dict(name=k, **pkgs[k]) for k in order],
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
        if pkgs[k]["state"] in ("installing", "queued", "downloading"):
            pkgs[k]["state"] = "done"
            pkgs[k]["pct"] = 100
    write(False)


if __name__ == "__main__":
    main()
