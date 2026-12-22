#!/usr/bin/env python3
"""Terminal buddy: Mochi, a 2D pixel mascot that lives in your terminal.

Usage: terminal-buddy.py [--fps N]

Keys:  ← →   walk            space  jump
       h     wave hello      f      drop a snack
       p     pet             s      sleep / wake
       t     think           q      quit

Draws two pixels per character cell with half blocks. Uses 24-bit color when
COLORTERM says so, 256 colors otherwise. Standard library only.
"""
import argparse
import os
import random
import select
import shutil
import sys
import termios
import time
import tty

PALETTE = {
    "o": (24, 78, 86),     # outline
    "b": (84, 201, 184),   # body
    "l": (152, 232, 214),  # highlight
    "d": (52, 154, 150),   # shade
    "e": (20, 34, 46),     # eyes, mouth
    "w": (255, 255, 255),  # eye glint, bubble
    "p": (255, 143, 163),  # cheeks, heart
    "g": (112, 190, 72),   # leaf
    "s": (70, 128, 52),    # stem
    "y": (255, 207, 92),   # snack, sparkle
    "n": (170, 110, 50),   # snack crust
    "f": (74, 82, 104),    # floor
    "a": (150, 160, 190),  # ambient dots, zzz
}

BODY = [
    "......oooooo......",
    "....oobbbbbboo....",
    "...obllbbbbbbbo...",
    "..obllbbbbbbbbbo..",
    "..oblbbbbbbbbbbo..",
    ".obbbbbbbbbbbbbbo.",
    ".obbbbbbbbbbbbbbo.",
    ".obbbbbbbbbbbbbbo.",
    ".obbbbbbbbbbbbbbo.",
    ".odbbbbbbbbbbbbdo.",
    "..oddbbbbbbbbddo..",
    "...ooddddddddoo...",
    ".....oooooooo.....",
]
SQUASH = [
    "....oooooooooo....",
    "..oobllbbbbbbboo..",
    ".obllbbbbbbbbbbbo.",
    "obblbbbbbbbbbbbbbo",
    "obbbbbbbbbbbbbbbbo",
    "obbbbbbbbbbbbbbbbo",
    "obbbbbbbbbbbbbbbbo",
    "odbbbbbbbbbbbbbbdo",
    ".oddbbbbbbbbbbddo.",
    "..ooddddddddddoo..",
    "....oooooooooo....",
]
SPROUT = [
    [".gg....", "gggg.gg", ".ggsggg", "...s...", "...s..."],
    ["....gg.", "gg.gggg", "gggsgg.", "...s...", "...s..."],
]
FEET = {
    "stand": ["....ooo....ooo....", "....ooo....ooo...."],
    "step1": ["...ooo......ooo...", "...ooo............"],
    "step2": ["...ooo......ooo...", "............ooo..."],
}
EYES = {
    "open": ["ew", "ee", "ee"],
    "blink": ["..", "ee", ".."],
    "happy": [".e.", "e.e"],
    "up": ["ee", "ew", ".."],
}
HEART = [".pp.pp.", "ppppppp", ".ppppp.", "..ppp..", "...p..."]
SNACK = [".yyy.", "yyyyy", "nnnnn"]
ZED = ["aaaa", "..a.", ".a..", "aaaa"]
BUBBLE_DOT = ["ww", "ww"]

SPRITE_W = 18
SPRITE_H = 20  # sprout + body + feet, in pixels
MIN_COLS, MIN_ROWS = 34, 18


class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[None] * w for _ in range(h)]

    def put(self, x, y, color):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = color

    def blit(self, sprite, x, y, flip=False):
        for dy, row in enumerate(sprite):
            if flip:
                row = row[::-1]
            for dx, ch in enumerate(row):
                if ch != ".":
                    self.put(x + dx, y + dy, ch)


class Buddy:
    def __init__(self, width, height):
        self.width, self.height = width, height
        self.x = float(max(0, (width - SPRITE_W) // 2))
        self.y = 0.0           # height above the floor
        self.vy = 0.0
        self.dir = 1
        self.state = "idle"
        self.timer = 2.0       # seconds left in the current state
        self.clock = 0.0
        self.blink = 3.0
        self.snack = None      # [x, height]
        self.say = ""
        self.say_timer = 0.0
        self.speak("Xin chào! Mình là Mochi", 3.0)

    def speak(self, text, seconds=2.0):
        self.say, self.say_timer = text, seconds

    def set(self, state, seconds):
        self.state, self.timer = state, seconds

    def resize(self, width, height):
        self.width, self.height = width, height
        self.x = min(self.x, max(0, width - SPRITE_W))
        if self.snack:
            self.snack[0] = min(self.snack[0], max(0, width - 5))

    def key(self, k):
        if k in ("\x1b[D", "\x1b[C"):
            self.dir = -1 if k == "\x1b[D" else 1
            self.set("walk", 0.8)
        elif k == " ":
            if self.y == 0:
                self.vy = 52.0
                self.set("idle", 1.0)
        elif k == "h":
            self.set("wave", 2.0)
            self.speak("Chào bạn!")
        elif k == "p":
            self.set("love", 2.2)
            self.speak("Hihi, thích quá~")
        elif k == "t":
            self.set("think", 4.0)
            self.speak("Để mình nghĩ đã...", 4.0)
        elif k == "s":
            if self.state == "sleep":
                self.set("idle", 2.0)
                self.speak("Ngủ ngon ghê!")
            else:
                self.set("sleep", 3600.0)
                self.say_timer = 0
        elif k == "f" and not self.snack:
            x = random.randint(0, max(0, self.width - 5))
            self.snack = [x, float(self.height)]
            self.set("idle", 1.0)
            self.speak("Ôi, bánh!")

    def update(self, dt):
        self.clock += dt
        self.timer -= dt
        self.say_timer -= dt
        self.blink -= dt
        if self.blink < -0.15:
            self.blink = random.uniform(2.0, 5.0)

        if self.y > 0 or self.vy > 0:
            self.vy -= 130.0 * dt
            self.y = max(0.0, self.y + self.vy * dt)
            if self.y == 0:
                self.vy = 0.0

        if self.snack:
            self.snack[1] = max(0.0, self.snack[1] - 30.0 * dt)
            gap = self.snack[0] + 2 - (self.x + SPRITE_W / 2)
            if abs(gap) > 4:
                self.dir = 1 if gap > 0 else -1
                self.set("walk", 0.2)
            elif self.snack[1] < 4:
                self.snack = None
                self.set("love", 2.0)
                self.speak("Ngon quá!")

        if self.state == "walk":
            limit = max(0, self.width - SPRITE_W)
            self.x += self.dir * 16.0 * dt
            if not 0 <= self.x <= limit:
                self.x = min(max(self.x, 0.0), float(limit))
                self.dir = -self.dir

        if self.timer <= 0:
            self.wander()

    def wander(self):
        """Pick what to do next when nobody is asking for anything."""
        roll = random.random()
        if self.state != "idle" or roll < 0.25:
            self.set("idle", random.uniform(1.5, 3.5))
        elif roll < 0.70:
            self.dir = random.choice((-1, 1))
            self.set("walk", random.uniform(1.0, 4.0))
        elif roll < 0.80:
            self.set("wave", 1.6)
        elif roll < 0.90:
            self.set("think", 2.5)
        else:
            self.set("sleep", random.uniform(5.0, 9.0))

    def draw(self, canvas):
        floor = canvas.h - 2
        for x in range(canvas.w):
            canvas.put(x, floor, "f")
            if x % 7 == 3:
                canvas.put(x, floor + 1, "f")

        moving = self.state == "walk"
        beat = int(self.clock * (7 if moving else 1.6)) % 2
        squash = self.state == "sleep" or (not moving and beat and self.y == 0)
        body = SQUASH if squash else BODY
        if self.y > 0:
            body = BODY

        left = int(round(self.x))
        feet_top = floor - 2 - int(round(self.y))
        body_top = feet_top - len(body)

        if self.y > 0:
            feet = FEET["stand"]
        elif moving:
            feet = FEET["step1" if beat else "step2"]
        else:
            feet = FEET["stand"]
        canvas.blit(feet, left, feet_top, flip=self.dir < 0)
        canvas.blit(body, left, body_top)
        canvas.blit(SPROUT[int(self.clock * 2) % 2], left + 6, body_top - 4)
        self.draw_face(canvas, left, body_top)
        self.draw_extras(canvas, left, body_top)

        if self.snack:
            x, h = self.snack
            canvas.blit(SNACK, int(x), floor - len(SNACK) - int(h))

    def draw_face(self, canvas, left, top):
        look = self.dir if self.state == "walk" else 0
        eye_y = top + 5
        if self.state == "sleep" or self.blink < 0:
            eyes = EYES["blink"]
        elif self.state == "love":
            eyes = EYES["happy"]
        elif self.state == "think":
            eyes = EYES["up"]
        else:
            eyes = EYES["open"]
        canvas.blit(eyes, left + 5 + look, eye_y)
        canvas.blit(eyes, left + 11 + look, eye_y)
        canvas.blit(["pp"], left + 3 + look, eye_y + 3)
        canvas.blit(["pp"], left + 13 + look, eye_y + 3)
        if self.state in ("love", "wave"):
            mouth = ["eeee", ".pp."]
        elif self.y > 0:
            mouth = [".ee.", ".ee."]
        else:
            mouth = [".ee."]
        canvas.blit(mouth, left + 7 + look, eye_y + 3)

    def draw_extras(self, canvas, left, top):
        side = left + SPRITE_W if left + SPRITE_W + 8 <= canvas.w else left - 8
        if self.state == "wave":
            lift = int(self.clock * 6) % 2
            hand = [".oo.", "olbo", "obbo", ".oo."]
            x = left + SPRITE_W - 2 if side > left else left - 2
            canvas.blit(hand, x, top + 3 - lift * 2, flip=side < left)
        elif self.state == "love":
            canvas.blit(HEART, side, top - 3 - int(self.clock * 3) % 3)
        elif self.state == "sleep":
            drift = int(self.clock * 2) % 4
            canvas.blit(ZED, side + drift, top - drift * 2)
        elif self.state == "think":
            for i in range(int(self.clock * 3) % 4):
                canvas.blit(BUBBLE_DOT, side + i * 3, top + 1 - i)


def color_code(rgb, truecolor, background):
    lead = 48 if background else 38
    if truecolor:
        return "%d;2;%d;%d;%d" % ((lead,) + rgb)
    r, g, b = (round(c / 255 * 5) for c in rgb)
    return "%d;5;%d" % (lead, 16 + 36 * r + 6 * g + b)


def render(canvas, truecolor):
    """Turn pixel rows into text rows, two pixels per cell."""
    lines = []
    for y in range(0, canvas.h - 1, 2):
        parts, last = [], None
        for top, bottom in zip(canvas.px[y], canvas.px[y + 1]):
            if top is None and bottom is None:
                style, ch = "0", " "
            elif top is None:
                style, ch = "0;" + color_code(PALETTE[bottom], truecolor, False), "▄"
            else:
                style, ch = "0;" + color_code(PALETTE[top], truecolor, False), "▀"
                if bottom is not None:
                    style += ";" + color_code(PALETTE[bottom], truecolor, True)
            if style != last:
                parts.append("\x1b[%sm" % style)
                last = style
            parts.append(ch)
        lines.append("".join(parts) + "\x1b[0m")
    return lines


def compose(buddy, cols, rows, truecolor):
    """Full screen: title, speech line, pixel stage, help bar."""
    stage_rows = rows - 3
    canvas = Canvas(cols, stage_rows * 2)
    buddy.draw(canvas)

    def text(s, style):
        return "\x1b[%sm%s\x1b[0m\x1b[K" % (style, s[:cols])

    say = ""
    if buddy.say_timer > 0:
        bubble = "( %s )" % buddy.say
        pos = int(buddy.x) + SPRITE_W // 2 - len(bubble) // 2
        say = " " * max(0, min(pos, cols - len(bubble))) + bubble

    title = " ● Mochi  ·  %s" % buddy.state
    help_bar = " ←→ đi  space nhảy  h chào  p vuốt  f ăn  s ngủ  t nghĩ  q thoát"
    return ([text(title, "1"), text(say, "1")]
            + render(canvas, truecolor)
            + [text(help_bar, "2")])


def read_keys(fd, timeout):
    if not select.select([fd], [], [], timeout)[0]:
        return []
    data = os.read(fd, 64).decode("utf-8", "ignore")
    keys = []
    while data:
        size = 3 if data.startswith("\x1b[") else 1
        keys.append(data[:size])
        data = data[size:]
    return keys


def run(fps):
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    truecolor = os.environ.get("COLORTERM", "") in ("truecolor", "24bit")
    out = sys.stdout
    buddy, size, shown = None, None, []
    try:
        tty.setcbreak(fd)
        out.write("\x1b[?1049h\x1b[?25l")  # alternate screen, hide cursor
        last = time.monotonic()
        while True:
            now = time.monotonic()
            dt, last = min(now - last, 0.1), now
            new_size = shutil.get_terminal_size()
            if new_size != size:
                size, shown = new_size, []
                out.write("\x1b[0m\x1b[2J")
            cols, rows = size
            if cols < MIN_COLS or rows < MIN_ROWS:
                out.write("\x1b[HPhóng to terminal (tối thiểu %dx%d), q để thoát"
                          % (MIN_COLS, MIN_ROWS))
                frame = []
            else:
                stage = (cols, (rows - 3) * 2)
                if buddy is None:
                    buddy = Buddy(*stage)
                buddy.resize(*stage)
                buddy.update(dt)
                frame = compose(buddy, cols, rows, truecolor)
            for i, line in enumerate(frame):
                if i >= len(shown) or shown[i] != line:
                    out.write("\x1b[%d;1H%s" % (i + 1, line))
            shown = frame
            out.flush()
            for k in read_keys(fd, max(0.0, 1.0 / fps - (time.monotonic() - now))):
                if k == "q":
                    return
                if buddy:
                    buddy.key(k)
    finally:
        out.write("\x1b[0m\x1b[?25h\x1b[?1049l")
        out.flush()
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


def main():
    parser = argparse.ArgumentParser(description="Mochi, a 2D terminal pet.")
    parser.add_argument("--fps", type=int, default=20, choices=range(5, 61),
                        metavar="5-60", help="frames per second (default 20)")
    args = parser.parse_args()
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        sys.exit("terminal-buddy needs an interactive terminal")
    try:
        run(args.fps)
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
