#!/usr/bin/env python3
"""Quantum VPS: cầu nối terminal (pty + giả lập VT/xterm tối giản) cho trang Terminal của dashboard.
  term.py <local|user@host> <port> <identity> <cols> <rows> <dark|light>
Chạy ssh (hoặc $SHELL với máy local) trong một pty thật: chương trình toàn màn hình (htop, vim, nano, less), Ctrl+C,
câu hỏi mật khẩu của sudo / passphrase của key đều chạy như terminal bình thường. Không cần thư viện ngoài.

Stdin (QML gửi, mỗi dòng một JSON):
  {"t":"text","d":"…"}         byte gõ vào (đã gồm \\r, \\x7f, ký tự Ctrl…)
  {"t":"key","k":"up","m":0}   phím đặc biệt (up/down/left/right/home/end/pgup/pgdn/ins/del/backtab/f1..f12), m: 1 shift 2 alt 4 ctrl
  {"t":"paste","d":"…"}        dán (bọc bracketed paste nếu chương trình bật)
  {"t":"resize","c":80,"r":24}
Stdout (mỗi dòng một JSON):
  {"t":"size","c","r"}                              kích thước màn hình (QML đặt lại số dòng)
  {"t":"upd","sb":[html…],"l":{"row":html},"cx","cy","cv","alt","title"?}   dòng trôi khỏi màn hình + dòng đã đổi
  {"t":"bell"} · {"t":"exit","code":n}
"""
import codecs
import fcntl
import importlib.util
import json
import os
import pty
import re
import select
import signal
import struct
import sys
import termios
import time
import unicodedata

PAL_DARK = ["#1d1f21", "#ff5f57", "#5af78e", "#f3f99d", "#57c7ff", "#ff6ac1", "#9aedfe", "#d0d0d0",
            "#686868", "#ff6e67", "#5ffa68", "#fffc67", "#6871ff", "#ff77ff", "#60fdff", "#ffffff"]
PAL_LIGHT = ["#000000", "#c91b00", "#00a600", "#a68b00", "#0037da", "#b4009e", "#0097a7", "#8a8a8a",
             "#555555", "#e74856", "#16a83a", "#b58900", "#3b78ff", "#c13bb7", "#00a8b5", "#3a3a3a"]
DEC_GFX = dict(zip("`abcdefghijklmnopqrstuvwxyz{|}~",
                   "◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·"))
KEYS = {"up": "A", "down": "B", "right": "C", "left": "D", "home": "H", "end": "F"}
TILDE = {"ins": 2, "del": 3, "pgup": 5, "pgdn": 6, "f5": 15, "f6": 17, "f7": 18, "f8": 19,
         "f9": 20, "f10": 21, "f11": 23, "f12": 24}
SS3 = {"f1": "P", "f2": "Q", "f3": "R", "f4": "S"}
# thuộc tính ô: (fg, bg, bold, dim, italic, underline, reverse, strike); fg/bg: None | 0..255 | "#rrggbb"
A0 = (None, None, False, False, False, False, False, False)
PRINTABLE = re.compile(r"[^\x00-\x1f\x7f-\x9f]+")


def color_hex(c, pal):
    if c is None or isinstance(c, str):
        return c
    if c < 16:
        return pal[c]
    if c < 232:
        c -= 16
        v = [0, 95, 135, 175, 215, 255]
        return "#%02x%02x%02x" % (v[c // 36], v[(c // 6) % 6], v[c % 6])
    g = 8 + (c - 232) * 10
    return "#%02x%02x%02x" % (g, g, g)


def mix(a, b, t):
    pa = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    pb = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#%02x%02x%02x" % tuple(round(x + (y - x) * t) for x, y in zip(pa, pb))


def esc_html(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace(" ", "&nbsp;")


def char_width(ch):
    o = ord(ch)
    if o < 0x300:
        return 1
    if unicodedata.combining(ch) or unicodedata.category(ch) in ("Mn", "Me", "Cf"):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


class Screen:
    SB_BATCH = 2000

    def __init__(self, cols, rows, dark, write):
        self.cols, self.rows = cols, rows
        self.pal = PAL_DARK if dark else PAL_LIGHT
        self.dfg = "#ececee" if dark else "#1d1d1f"
        self.dbg = "#0e0e10" if dark else "#ffffff"
        self.write = write              # gửi trả lời (DA, DSR) về chương trình
        self.reset()

    # ------------------------------------------------------------------ trạng thái
    def reset(self):
        self.main = [self.blank_row() for _ in range(self.rows)]
        self.altbuf = None
        self.buf = self.main
        self.cx = self.cy = 0
        self.attr = A0
        self.saved = (0, 0, A0, False)
        self.top, self.bot = 0, self.rows - 1
        self.wrap_pending = False
        self.autowrap = True
        self.cv = True
        self.app_cursor = False
        self.insert = False
        self.origin = False
        self.bracketed = False
        self.g = ["B", "B"]
        self.gl = 0
        self.tabs = set(range(0, self.cols, 8))
        self.title = None
        self.dirty = set(range(self.rows))
        self.sb_out = []
        self.bell = False
        self.last_ch = " "
        self.state = "ground"
        self.params = ""
        self.osc = ""

    def blank_attr(self, attr=None):
        attr = self.attr if attr is None else attr
        return (None, attr[1], False, False, False, False, False, False) if attr[1] is not None else A0

    def blank_row(self, attr=A0):
        bg = self.blank_attr(attr)
        return [[" ", bg] for _ in range(self.cols)]

    def mark(self, a, b=None):
        self.dirty.update(range(a, (a if b is None else b) + 1))

    @property
    def alt(self):
        return self.altbuf is not None and self.buf is self.altbuf

    def resize(self, cols, rows):
        cols, rows = max(10, min(500, cols)), max(3, min(300, rows))
        if (cols, rows) == (self.cols, self.rows):
            return False
        for buf in [self.main] + ([self.altbuf] if self.altbuf else []):
            for row in buf:
                if len(row) < cols:
                    row.extend([" ", A0] for _ in range(cols - len(row)))
                else:
                    del row[cols:]
                    if row and row[-1][0] == "":
                        row[-1][0] = " "
        self.cols = cols
        for buf in [self.main] + ([self.altbuf] if self.altbuf else []):
            is_cur = buf is self.buf
            while len(buf) > rows:
                # bỏ dòng trống ở dưới con trỏ trước, không thì đẩy dòng trên cùng vào scrollback
                if (not is_cur or len(buf) - 1 > self.cy) and all(c[0] == " " and c[1] == A0 for c in buf[-1]):
                    buf.pop()
                    continue
                r = buf.pop(0)
                if buf is self.main:
                    self.sb_out.append(self.render(r))
                if is_cur:
                    self.cy = max(0, self.cy - 1)
            while len(buf) < rows:
                buf.append([[" ", A0] for _ in range(cols)])
        self.rows = rows
        self.top, self.bot = 0, rows - 1
        self.cx, self.cy = min(self.cx, cols - 1), min(self.cy, rows - 1)
        self.wrap_pending = False
        self.tabs = set(range(0, cols, 8))
        self.dirty = set(range(rows))
        return True

    # ------------------------------------------------------------------ thao tác màn hình
    def scroll_up(self, n=1, top=None, bot=None):
        top = self.top if top is None else top
        bot = self.bot if bot is None else bot
        n = max(1, min(n, bot - top + 1))
        for _ in range(n):
            r = self.buf.pop(top)
            if top == 0 and self.buf is self.main:
                self.sb_out.append(self.render(r))
            self.buf.insert(bot, self.blank_row(self.attr))
        self.mark(top, bot)

    def scroll_down(self, n=1, top=None, bot=None):
        top = self.top if top is None else top
        bot = self.bot if bot is None else bot
        n = max(1, min(n, bot - top + 1))
        for _ in range(n):
            self.buf.pop(bot)
            self.buf.insert(top, self.blank_row(self.attr))
        self.mark(top, bot)

    def lf(self):
        self.wrap_pending = False
        if self.cy == self.bot:
            self.scroll_up(1)
        elif self.cy < self.rows - 1:
            self.cy += 1

    def ri(self):
        self.wrap_pending = False
        if self.cy == self.top:
            self.scroll_down(1)
        elif self.cy > 0:
            self.cy -= 1

    def erase_cells(self, y, a, b):
        row = self.buf[y]
        a, b = max(0, a), min(self.cols, b)
        if a >= b:
            return
        if a > 0 and row[a][0] == "":          # xoá nửa sau của ký tự rộng: xoá luôn nửa đầu
            row[a - 1][0] = " "
        if b < self.cols and row[b][0] == "":  # xoá nửa đầu: nửa sau thành ô trống
            row[b][0] = " "
        at = self.blank_attr()
        for x in range(a, b):
            row[x] = [" ", at]
        self.mark(y)

    def put(self, ch):
        w = char_width(ch)
        if w == 0:
            # dấu kết hợp: gắn vào ô trước
            x, y = (self.cx if self.wrap_pending else self.cx - 1), self.cy
            if x >= 0:
                cell = self.buf[y][x]
                if cell[0] == "" and x > 0:
                    cell = self.buf[y][x - 1]
                cell[0] += ch
                self.mark(y)
            return
        if self.g[self.gl] == "0":
            ch = DEC_GFX.get(ch, ch)
        if self.wrap_pending and self.autowrap:
            self.cx = 0
            self.lf()
        self.wrap_pending = False
        if w == 2 and self.cx == self.cols - 1:
            if self.autowrap:
                self.buf[self.cy][self.cx] = [" ", self.attr]
                self.cx = 0
                self.lf()
            else:
                w = 1
        row = self.buf[self.cy]
        if self.insert:
            for _ in range(w):
                row.insert(self.cx, [" ", self.attr])
                row.pop()
        if row[self.cx][0] == "" and self.cx > 0:
            row[self.cx - 1][0] = " "
        if w == 1 and self.cx + 1 < self.cols and row[self.cx + 1][0] == "":
            row[self.cx + 1][0] = " "
        row[self.cx] = [ch, self.attr]
        if w == 2:
            if self.cx + 2 < self.cols and row[self.cx + 2][0] == "":
                row[self.cx + 2][0] = " "
            row[self.cx + 1] = ["", self.attr]
        self.last_ch = ch
        self.mark(self.cy)
        self.cx += w
        if self.cx >= self.cols:
            self.cx = self.cols - 1
            self.wrap_pending = self.autowrap

    # ------------------------------------------------------------------ parser
    def feed(self, s):
        i, n = 0, len(s)
        while i < n:
            st = self.state
            if st == "ground":
                m = PRINTABLE.match(s, i)
                if m:
                    for ch in m.group():
                        self.put(ch)
                    i = m.end()
                    continue
                self.control(s[i])
            elif st == "esc":
                self.esc(s[i])
            elif st == "csi":
                c = s[i]
                if "\x40" <= c <= "\x7e":
                    self.state = "ground"
                    self.csi(self.params, c)
                elif c == "\x1b":
                    self.state = "esc"
                elif c in "\x18\x1a":
                    self.state = "ground"
                elif c >= " ":
                    self.params += c
                    if len(self.params) > 256:
                        self.state = "ground"
                else:
                    self.control(c)
            elif st == "osc":
                c = s[i]
                if c == "\x07":
                    self.osc_done()
                elif c == "\x1b":
                    self.state = "osc_esc"
                elif len(self.osc) < 4096:
                    self.osc += c
            elif st == "osc_esc":
                self.osc_done()
                if s[i] != "\\":
                    self.state = "esc"
                    self.esc(s[i])
            elif st == "str":           # DCS / APC / PM / SOS: bỏ qua tới ST
                if s[i] == "\x1b":
                    self.state = "str_esc"
                elif s[i] == "\x07":
                    self.state = "ground"
            elif st == "str_esc":
                self.state = "ground" if s[i] == "\\" else "str"
            elif st.startswith("cs"):   # ESC ( x / ESC ) x
                self.g[int(st[2])] = s[i]
                self.state = "ground"
            elif st == "esc_hash":
                if s[i] == "8":         # DECALN
                    for y in range(self.rows):
                        self.buf[y] = [["E", A0] for _ in range(self.cols)]
                    self.mark(0, self.rows - 1)
                self.state = "ground"
            elif st == "esc_skip":
                self.state = "ground"
            i += 1

    def control(self, c):
        if c == "\x1b":
            self.state, self.params = "esc", ""
        elif c == "\r":
            self.cx = 0
            self.wrap_pending = False
        elif c in "\n\x0b\x0c":
            self.lf()
        elif c == "\x08":
            if self.wrap_pending:
                self.wrap_pending = False
            elif self.cx > 0:
                self.cx -= 1
        elif c == "\t":
            nxt = [t for t in self.tabs if t > self.cx]
            self.cx = min(nxt) if nxt else self.cols - 1
            self.wrap_pending = False
        elif c == "\x07":
            self.bell = True
        elif c == "\x0e":
            self.gl = 1
        elif c == "\x0f":
            self.gl = 0

    def esc(self, c):
        self.state = "ground"
        if c == "[":
            self.state, self.params = "csi", ""
        elif c == "]":
            self.state, self.osc = "osc", ""
        elif c in "PX^_":
            self.state = "str"
        elif c in "()":
            self.state = "cs0" if c == "(" else "cs1"
        elif c in "*+-./":
            self.state = "esc_skip"
        elif c == "#":
            self.state = "esc_hash"
        elif c in " %":
            self.state = "esc_skip"
        elif c == "7":
            self.saved = (self.cx, self.cy, self.attr, self.origin)
        elif c == "8":
            self.cx, self.cy, self.attr, self.origin = self.saved
            self.cx, self.cy = min(self.cx, self.cols - 1), min(self.cy, self.rows - 1)
            self.wrap_pending = False
        elif c == "D":
            self.lf()
        elif c == "E":
            self.cx = 0
            self.lf()
        elif c == "M":
            self.ri()
        elif c == "H":
            self.tabs.add(self.cx)
        elif c == "c":
            alt = self.altbuf is not None
            self.reset()
            if alt:
                self.altbuf = None
        elif c == "\x1b":
            self.state, self.params = "esc", ""

    def osc_done(self):
        self.state = "ground"
        code, _, val = self.osc.partition(";")
        if code in ("0", "2"):
            self.title = val[:200]

    def set_mode(self, priv, ps, on):
        for p in ps:
            if not priv:
                if p == 4:
                    self.insert = on
                continue
            if p == 1:
                self.app_cursor = on
            elif p == 6:
                self.origin = on
                self.cx, self.cy = 0, (self.top if on else 0)
            elif p == 7:
                self.autowrap = on
            elif p == 25:
                self.cv = on
            elif p == 2004:
                self.bracketed = on
            elif p in (47, 1047, 1049):
                if on and not self.alt:
                    if p == 1049:
                        self.saved = (self.cx, self.cy, self.attr, self.origin)
                    self.altbuf = [[[" ", A0] for _ in range(self.cols)] for _ in range(self.rows)]
                    self.buf = self.altbuf
                    self.mark(0, self.rows - 1)
                elif not on and self.alt:
                    self.buf = self.main
                    self.altbuf = None
                    if p == 1049:
                        self.cx, self.cy, self.attr, self.origin = self.saved
                    self.mark(0, self.rows - 1)
                self.top, self.bot = 0, self.rows - 1
                self.wrap_pending = False

    def sgr(self, raw):
        parts = raw.split(";") if raw else ["0"]
        a = list(self.attr)
        i = 0
        while i < len(parts):
            sub = parts[i].split(":")
            try:
                p = int(sub[0] or 0)
            except ValueError:
                i += 1
                continue
            if p == 0:
                a = list(A0)
            elif p == 1:
                a[2] = True
            elif p == 2:
                a[3] = True
            elif p == 3:
                a[4] = True
            elif p == 4:
                a[5] = not (len(sub) > 1 and sub[1] == "0")
            elif p == 7:
                a[6] = True
            elif p == 9:
                a[7] = True
            elif p == 22:
                a[2] = a[3] = False
            elif p == 23:
                a[4] = False
            elif p == 24:
                a[5] = False
            elif p == 27:
                a[6] = False
            elif p == 29:
                a[7] = False
            elif 30 <= p <= 37:
                a[0] = p - 30
            elif p == 39:
                a[0] = None
            elif 40 <= p <= 47:
                a[1] = p - 40
            elif p == 49:
                a[1] = None
            elif 90 <= p <= 97:
                a[0] = p - 90 + 8
            elif 100 <= p <= 107:
                a[1] = p - 100 + 8
            elif p in (38, 48):
                idx = 0 if p == 38 else 1
                ext = sub[1:] if len(sub) > 1 else parts[i + 1:]
                used = 0
                try:
                    if ext and ext[0] == "5" and len(ext) >= 2:
                        a[idx] = max(0, min(255, int(ext[1])))
                        used = 2
                    elif ext and ext[0] == "2":
                        rgb = ext[1:4] if len(ext) >= 4 else []
                        if len(sub) > 1 and len(ext) >= 5:      # 38:2:<cs>:r:g:b
                            rgb = ext[2:5]
                        if len(rgb) == 3:
                            a[idx] = "#%02x%02x%02x" % tuple(max(0, min(255, int(v or 0))) for v in rgb)
                        used = 4
                except ValueError:
                    pass
                if len(sub) == 1:
                    i += used
            i += 1
        self.attr = tuple(a)

    def csi(self, raw, f):
        priv = raw[:1] if raw[:1] in "?>=<" else ""
        body = raw[len(priv):]
        inter = ""
        while body and body[-1] in " !\"#$%&'()*+,-./":
            inter = body[-1] + inter
            body = body[:-1]
        if f == "m" and not priv and not inter:
            self.sgr(body)
            return
        ps = []
        for x in body.split(";") if body else []:
            try:
                ps.append(int(x.split(":")[0] or 0))
            except ValueError:
                ps.append(0)

        def p(i=0, d=1):
            v = ps[i] if i < len(ps) else 0
            return v if v else d

        if inter:
            return
        cols, rows = self.cols, self.rows
        if f in "hl":
            self.set_mode(priv == "?", ps, f == "h")
            return
        if priv and f not in "cn":
            return
        if f != "b":
            self.wrap_pending = False
        if f == "A":
            self.cy = max(self.top if self.cy >= self.top else 0, self.cy - p())
        elif f in "Be":
            self.cy = min(self.bot if self.cy <= self.bot else rows - 1, self.cy + p())
        elif f in "Ca":
            self.cx = min(cols - 1, self.cx + p())
        elif f == "D":
            self.cx = max(0, self.cx - p())
        elif f == "E":
            self.cx = 0
            self.cy = min(self.bot if self.cy <= self.bot else rows - 1, self.cy + p())
        elif f == "F":
            self.cx = 0
            self.cy = max(self.top if self.cy >= self.top else 0, self.cy - p())
        elif f in "G`":
            self.cx = min(cols - 1, p() - 1)
        elif f in "Hf":
            off = self.top if self.origin else 0
            self.cy = max(0, min(rows - 1, p(0) - 1 + off))
            self.cx = max(0, min(cols - 1, p(1) - 1))
        elif f == "d":
            off = self.top if self.origin else 0
            self.cy = max(0, min(rows - 1, p() - 1 + off))
        elif f == "I":
            for _ in range(p()):
                self.control("\t")
        elif f == "Z":
            for _ in range(p()):
                prv = [t for t in self.tabs if t < self.cx]
                self.cx = max(prv) if prv else 0
        elif f == "J":
            m = p(0, 0)
            if m == 0:
                self.erase_cells(self.cy, self.cx, cols)
                for y in range(self.cy + 1, rows):
                    self.erase_cells(y, 0, cols)
            elif m == 1:
                for y in range(0, self.cy):
                    self.erase_cells(y, 0, cols)
                self.erase_cells(self.cy, 0, self.cx + 1)
            elif m in (2, 3):
                for y in range(rows):
                    self.erase_cells(y, 0, cols)
        elif f == "K":
            m = p(0, 0)
            if m == 0:
                self.erase_cells(self.cy, self.cx, cols)
            elif m == 1:
                self.erase_cells(self.cy, 0, self.cx + 1)
            elif m == 2:
                self.erase_cells(self.cy, 0, cols)
        elif f == "X":
            self.erase_cells(self.cy, self.cx, self.cx + p())
        elif f == "@":
            row = self.buf[self.cy]
            for _ in range(min(p(), cols - self.cx)):
                row.insert(self.cx, [" ", self.attr])
                row.pop()
            self.mark(self.cy)
        elif f == "P":
            row = self.buf[self.cy]
            for _ in range(min(p(), cols - self.cx)):
                row.pop(self.cx)
                row.append([" ", self.blank_attr()])
            self.mark(self.cy)
        elif f == "L":
            if self.top <= self.cy <= self.bot:
                self.scroll_down(p(), self.cy, self.bot)
                self.cx = 0
        elif f == "M":
            if self.top <= self.cy <= self.bot:
                n = max(1, min(p(), self.bot - self.cy + 1))
                for _ in range(n):
                    self.buf.pop(self.cy)
                    self.buf.insert(self.bot, self.blank_row(self.attr))
                self.mark(self.cy, self.bot)
                self.cx = 0
        elif f == "S":
            self.scroll_up(p())
        elif f == "T":
            self.scroll_down(p())
        elif f == "b":
            for _ in range(min(p(), 4096)):
                self.put(self.last_ch)
        elif f == "g":
            m = p(0, 0)
            if m == 0:
                self.tabs.discard(self.cx)
            elif m == 3:
                self.tabs.clear()
        elif f == "r":
            t, b = p(0) - 1, (ps[1] if len(ps) > 1 and ps[1] else rows) - 1
            if 0 <= t < b < rows:
                self.top, self.bot = t, b
                self.cx, self.cy = 0, (t if self.origin else 0)
        elif f == "s":
            self.saved = (self.cx, self.cy, self.attr, self.origin)
        elif f == "u":
            self.cx, self.cy, self.attr, self.origin = self.saved
            self.cx, self.cy = min(self.cx, cols - 1), min(self.cy, rows - 1)
        elif f == "c":
            if priv == ">":
                self.write(b"\x1b[>0;10;1c")
            elif not priv and p(0, 0) == 0:
                self.write(b"\x1b[?62;22c")
        elif f == "n":
            if not priv and p(0, 0) == 5:
                self.write(b"\x1b[0n")
            elif p(0, 0) == 6:
                y = self.cy - (self.top if self.origin else 0)
                self.write(("\x1b[%s%d;%dR" % ("?" if priv == "?" else "", y + 1, self.cx + 1)).encode())

    # ------------------------------------------------------------------ hiển thị
    def render(self, row):
        out, run, cur = [], [], None
        end = len(row)
        while end > 0 and row[end - 1][0] in (" ", "") and row[end - 1][1][1] is None and not row[end - 1][1][6]:
            end -= 1
        for ch, at in row[:end]:
            if ch == "":
                continue
            if at != cur:
                if run:
                    out.append(self.span(cur, "".join(run)))
                run, cur = [], at
            run.append(ch)
        if run:
            out.append(self.span(cur, "".join(run)))
        return "".join(out)

    def span(self, at, text):
        t = esc_html(text)
        if at == A0:
            return t
        fg, bg, bold, dim, italic, under, rev, strike = at
        fg = color_hex(fg, self.pal)
        bg = color_hex(bg, self.pal)
        if rev:
            fg, bg = (bg or self.dbg), (fg or self.dfg)
        st = []
        if dim:
            fg = mix(fg or self.dfg, bg or self.dbg, 0.45)
        if fg:
            st.append("color:" + fg)
        if bg:
            st.append("background-color:" + bg)
        if bold:
            st.append("font-weight:bold")
        if italic:
            st.append("font-style:italic")
        if under or strike:
            st.append("text-decoration:" + " ".join(x for x, on in (("underline", under), ("line-through", strike)) if on))
        return '<span style="%s">%s</span>' % (";".join(st), t) if st else t

    def frame(self):
        msg = {"t": "upd", "cx": self.cx, "cy": self.cy, "cv": self.cv, "alt": self.alt}
        if self.sb_out:
            msg["sb"] = self.sb_out
            self.sb_out = []
        if self.dirty:
            msg["l"] = {str(y): self.render(self.buf[y]) for y in sorted(self.dirty) if y < self.rows}
            self.dirty = set()
        if self.title is not None:
            msg["title"] = self.title
            self.title = None
        return msg

    def key(self, name, mods):
        m = 1 + (mods & 7)
        if name in KEYS:
            c = KEYS[name]
            if m > 1:
                return "\x1b[1;%d%s" % (m, c)
            return ("\x1bO" if self.app_cursor else "\x1b[") + c
        if name in TILDE:
            return "\x1b[%d%s~" % (TILDE[name], ";%d" % m if m > 1 else "")
        if name in SS3:
            return "\x1b[1;%d%s" % (m, SS3[name]) if m > 1 else "\x1bO" + SS3[name]
        if name == "backtab":
            return "\x1b[Z"
        return ""


def ssh_argv(target, port, ident):
    ident = os.path.expanduser(ident) if ident else ""
    cm = []
    try:    # dùng chung ControlMaster với collector: nối nhanh, không xác thực lại
        spec = importlib.util.spec_from_file_location("qvps_collector", os.path.join(os.path.dirname(os.path.abspath(__file__)), "collector.py"))
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        cm = mod.control_opts(ident)
    except Exception:
        cm = []
    argv = ["ssh", "-t", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
            "-o", "StrictHostKeyChecking=accept-new", "-p", port] + cm
    if ident:
        argv += ["-i", ident]
    return argv + ["--", target]


def emit(obj):
    try:
        sys.stdout.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
        sys.stdout.flush()
    except (BrokenPipeError, OSError):
        os._exit(0)


def main():
    if len(sys.argv) != 7:
        sys.stderr.write(__doc__)
        return 2
    target, port, ident, cols, rows, theme = sys.argv[1:]
    if target != "local":
        if not re.fullmatch(r"[A-Za-z0-9_.@:-]+", target) or any(x.startswith("-") for x in target.split("@")):
            sys.stderr.write("host không hợp lệ\n")
            return 2
        if not re.fullmatch(r"\d{1,5}", port) or not 1 <= int(port) <= 65535:
            sys.stderr.write("port không hợp lệ\n")
            return 2
        if ident.startswith("-") or re.search(r"[\x00-\x1f]", ident):
            sys.stderr.write("key không hợp lệ\n")
            return 2
    cols, rows = int(cols), int(rows)
    if target == "local":
        shell = os.environ.get("SHELL") or "/bin/bash"
        argv = [shell, "-l"]
    else:
        argv = ssh_argv(target, port, ident)

    pid, fd = pty.fork()
    if pid == 0:
        os.environ["TERM"] = "xterm-256color"
        os.environ["COLORTERM"] = "truecolor"
        for k in ("QT_QPA_PLATFORM", "QML_IMPORT_PATH", "QML2_IMPORT_PATH"):
            os.environ.pop(k, None)
        if target == "local":
            os.chdir(os.path.expanduser("~"))
        try:
            os.execvp(argv[0], argv)
        except OSError as e:
            os.write(2, ("không chạy được %s: %s\r\n" % (argv[0], e)).encode())
            os._exit(127)

    def set_size(c, r):
        try:
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", r, c, 0, 0))
        except OSError:
            pass

    def write(b):
        while b:
            try:
                n = os.write(fd, b)
            except InterruptedError:
                continue
            except OSError:
                return
            b = b[n:]

    scr = Screen(cols, rows, theme != "light", write)
    set_size(scr.cols, scr.rows)
    emit({"t": "size", "c": scr.cols, "r": scr.rows})
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    signal.signal(signal.SIGTERM, lambda *_: (os.kill(pid, signal.SIGHUP), os._exit(0)))
    dec = codecs.getincrementaldecoder("utf-8")("replace")
    inbuf = b""
    last_flush = 0.0
    pending = False
    alive = True
    stdin_fd = sys.stdin.fileno()
    while alive:
        timeout = None
        if pending:
            timeout = max(0.0, 0.016 - (time.monotonic() - last_flush))
        try:
            r, _, _ = select.select([fd, stdin_fd], [], [], timeout)
        except InterruptedError:
            continue
        if fd in r:
            try:
                data = os.read(fd, 65536)
            except OSError:
                data = b""
            if not data:
                alive = False
            else:
                scr.feed(dec.decode(data))
                pending = True
        if stdin_fd in r:
            chunk = os.read(stdin_fd, 65536)
            if not chunk:   # QML đã đóng: kết thúc phiên
                os.kill(pid, signal.SIGHUP)
                break
            inbuf += chunk
            while b"\n" in inbuf:
                line, inbuf = inbuf.split(b"\n", 1)
                try:
                    m = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(m, dict):
                    continue
                t = m.get("t")
                d = m.get("d") if isinstance(m.get("d"), str) else ""
                if t == "text":
                    write(d.encode("utf-8", "replace"))
                elif t == "paste":
                    d = d.replace("\r\n", "\r").replace("\n", "\r")
                    if scr.bracketed:
                        d = "\x1b[200~" + d.replace("\x1b[201~", "") + "\x1b[201~"
                    write(d.encode("utf-8", "replace"))
                elif t == "key":
                    s = scr.key(str(m.get("k", "")), int(m.get("m", 0) or 0))
                    if s:
                        write(s.encode())
                elif t == "resize":
                    try:
                        c, rr = int(m.get("c")), int(m.get("r"))
                    except (TypeError, ValueError):
                        continue
                    if scr.resize(c, rr):
                        set_size(scr.cols, scr.rows)
                        emit({"t": "size", "c": scr.cols, "r": scr.rows})
                        pending = True
        if pending and time.monotonic() - last_flush >= 0.016:
            emit(scr.frame())
            if scr.bell:
                scr.bell = False
                emit({"t": "bell"})
            last_flush = time.monotonic()
            pending = False
    if pending:
        emit(scr.frame())
    try:
        _, status = os.waitpid(pid, 0)
        code = os.waitstatus_to_exitcode(status)
    except ChildProcessError:
        code = 0
    emit({"t": "exit", "code": code})
    return 0


if __name__ == "__main__":
    sys.exit(main())
