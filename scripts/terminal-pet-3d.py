#!/usr/bin/env python3
"""Terminal pet 3D: a ray-traced cat or dog running in a terminal pane.

Every cell shows two pixels (the "▀" half block in 24-bit colour); each pixel is
ray-cast against smooth ellipsoids and lit with a key light, fill, rim and
specular highlights, plus a soft shadow on the grass.

Made to live in a short pane: in herdr use "Split down", make the new pane
about 10-14 rows tall, and run this in it so your main terminal stays free.

Usage: terminal-pet-3d.py [cat|dog]

Keys:  space jump    f food     s sit / run     c / d  cat / dog
       ← / →  turn   [ / ]  camera   r auto-spin   ?  help   q quit
"""
import math
import os
import random
import select
import sys
import termios
import time
import tty

# ---------- look ----------------------------------------------------------
PALETTE = {
    "cat": {"fur": (235, 150, 70), "dark": (170, 90, 35), "nose": (240, 130, 150),
            "eye": (30, 35, 30), "inner": (245, 175, 170)},
    "dog": {"fur": (190, 135, 85), "dark": (110, 70, 45), "nose": (30, 25, 25),
            "eye": (25, 20, 20), "inner": (110, 70, 45)},
}
GRASS_TOP, GRASS_LOW = (70, 120, 70), (45, 80, 50)
SKY_RIM = (150, 190, 255)


def norm(v):
    l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]) or 1.0
    return (v[0] / l, v[1] / l, v[2] / l)


KEY = norm((-0.5, 0.75, 0.6))     # camera space
FILL = norm((0.7, 0.1, 0.4))
HALF = norm((KEY[0], KEY[1], KEY[2] + 1.0))


# ---------- model -----------------------------------------------------------
def leg(hip_x, hip_y, z, length, angle, thick, rgb):
    half = length / 2
    return (hip_x + math.sin(angle) * half, hip_y - math.cos(angle) * half, z,
            thick, half + thick * 0.35, thick, angle, rgb, "fur")


def build(kind, mode, phase, t):
    """List of ellipsoids: (cx, cy, cz, rx, ry, rz, angle_z, rgb, material)."""
    pal = PALETTE[kind]
    dog = kind == "dog"
    fur, dark = pal["fur"], pal["dark"]
    body_mat = "fur" if dog else "stripe"
    P = []
    closed = mode == "sit" or (t % 3.7) < 0.13

    if mode == "sit":
        bl = 0.95 if dog else 0.85
        P.append((-0.15, 0.85, 0, bl, 0.5, 0.48, 0.6, fur, body_mat))
        hx, hy = (0.7, 1.85) if dog else (0.58, 1.75)
        for z in (-0.33, 0.33):
            P.append((-0.45, 0.32, z, 0.45, 0.3, 0.17, 0.0, fur, body_mat))      # haunch
            P.append((0.05, 0.08, z * 1.1, 0.22, 0.08, 0.12, 0.0, fur, "fur"))   # hind paw
        for z in (-0.2, 0.2):
            P.append(leg(0.45, 0.95, z, 0.95, 0.0, 0.12, fur))
        tail = ("curl", -0.85, 0.12)
    else:
        run = mode == "run"
        bob = abs(math.sin(phase)) * 0.07 if run else 0.0
        bl = 1.15 if dog else 1.05
        P.append((0, 1.0 + bob, 0, bl, 0.45 if dog else 0.42, 0.45 if dog else 0.4, 0.0, fur, body_mat))
        P.append((bl * 0.55, 0.98 + bob, 0, 0.5, 0.4, 0.38, 0.0, fur, body_mat))   # chest
        if mode == "eat":
            hx, hy = bl + 0.3, 0.72 + bob
        else:
            hx, hy = bl + 0.2, 1.45 + bob
        sw = 0.7 if run else 0.0
        for lx, lz, ph in ((0.72, -0.24, 0), (0.72, 0.24, math.pi),
                           (-0.72, -0.24, math.pi), (-0.72, 0.24, 0)):
            ang = math.sin(phase + ph) * sw
            if mode == "eat" and lx > 0:
                ang = 0.3
            P.append(leg(lx * bl / 1.05, 0.85 + bob, lz, 0.85 if dog else 0.8, ang, 0.13 if dog else 0.12,
                         fur if lz > 0 or not dog else dark))
        tail = ("dog" if dog else "cat", -bl - 0.05, 1.15 + bob)

    # head
    hr = 0.45 if dog else 0.4
    P.append((hx, hy, 0, hr, hr * 0.9, hr * 0.95, 0.0, fur, "fur"))
    if dog:
        P.append((hx + 0.42, hy - 0.13, 0, 0.32, 0.18, 0.21, 0.0, fur, "fur"))          # snout
        P.append((hx + 0.74, hy - 0.05, 0, 0.08, 0.065, 0.09, 0.0, pal["nose"], "gloss"))
        flap = math.sin(t * 9) * 0.18 if mode == "run" else 0.0
        for z in (-0.43, 0.43):
            P.append((hx - 0.12, hy - 0.08, z, 0.14, 0.33, 0.06, 0.35 + flap, dark, "fur"))
        ex, ey, ez = hx + 0.3, hy + 0.15, 0.21
    else:
        P.append((hx + 0.32, hy - 0.11, 0, 0.15, 0.12, 0.18, 0.0, (250, 225, 195), "fur"))  # muzzle
        P.append((hx + 0.45, hy - 0.04, 0, 0.05, 0.04, 0.055, 0.0, pal["nose"], "gloss"))
        for z in (-0.23, 0.23):
            P.append((hx - 0.03, hy + 0.4, z, 0.13, 0.21, 0.07, -0.15, fur, "fur"))
            P.append((hx + 0.03, hy + 0.38, z, 0.07, 0.14, 0.05, -0.15, pal["inner"], "fur"))
        ex, ey, ez = hx + 0.29, hy + 0.1, 0.17
    for z in (-ez, ez):
        P.append((ex, ey, z, 0.07, 0.015 if closed else 0.075, 0.07, 0.0, pal["eye"], "eye"))

    # tail as a chain of spheres
    style, bx, by = tail
    segs = 6 if dog else 9
    for i in range(segs):
        s = (i + 1) / segs
        if style == "curl":
            a = math.pi * 0.9 * s
            x, y, z = bx - math.sin(a) * 0.4, by, math.sin(a) * 0.55
        elif style == "dog":
            x, y, z = bx - 0.3 * s, by + 0.55 * s, math.sin(t * 14) * 0.35 * s
        else:
            x, y, z = bx - 0.55 * s, by + 0.9 * s * s, math.sin(t * 3 + s * 2.5) * 0.3 * s
        r = (0.12 if dog else 0.1) * (1 - 0.3 * s)
        P.append((x, y, z, r, r, r, 0.0, dark if (not dog and i % 2) else fur, "fur"))
    return P


# ---------- ray caster ------------------------------------------------------
def render(P, yaw, pitch, scale, ox, oy, lift, W, Hpx):
    """Return {(px, py): rgb} for every pixel the pet covers."""
    cy_, sy_ = math.cos(yaw), math.sin(yaw)
    cp, sp = math.cos(pitch), math.sin(pitch)

    def cam2world(X, Y, D):
        Z = -Y * sp + D * cp
        return (X * cy_ - Z * sy_, Y * cp + D * sp, X * sy_ + Z * cy_)

    def world2cam(x, y, z):
        X = x * cy_ + z * sy_
        Z = -x * sy_ + z * cy_
        return (X, y * cp - Z * sp, y * sp + Z * cp)

    e1, e2, e3 = cam2world(1, 0, 0), cam2world(0, 1, 0), cam2world(0, 0, 1)
    depth = {}
    color = {}
    for cx, cy, cz, rx, ry, rz, ang, rgb, mat in P:
        cy += lift
        ca, sa = math.cos(ang), math.sin(ang)

        def to_local(v, ca=ca, sa=sa, rx=rx, ry=ry, rz=rz):
            x, y, z = v
            return ((x * ca + y * sa) / rx, (-x * sa + y * ca) / ry, z / rz)

        a1, a2 = to_local(e1), to_local(e2)
        k = to_local((10 * e3[0] - cx, 10 * e3[1] - cy, 10 * e3[2] - cz))
        d = to_local((-e3[0], -e3[1], -e3[2]))
        dd = d[0] * d[0] + d[1] * d[1] + d[2] * d[2]

        Xc, Yc, _ = world2cam(cx, cy, cz)
        R = max(rx, ry, rz) * scale + 1
        sx, sy = ox + Xc * scale, oy - Yc * scale
        for py in range(max(0, int(sy - R)), min(Hpx, int(sy + R) + 2)):
            Y = (oy - py) / scale
            for px in range(max(0, int(sx - R)), min(W, int(sx + R) + 2)):
                X = (px + 0.5 - ox) / scale
                o0 = X * a1[0] + Y * a2[0] + k[0]
                o1 = X * a1[1] + Y * a2[1] + k[1]
                o2 = X * a1[2] + Y * a2[2] + k[2]
                b = o0 * d[0] + o1 * d[1] + o2 * d[2]
                disc = b * b - dd * (o0 * o0 + o1 * o1 + o2 * o2 - 1)
                if disc < 0:
                    continue
                tt = (-b - math.sqrt(disc)) / dd
                key = (px, py)
                if key in depth and depth[key] <= tt:
                    continue
                depth[key] = tt
                # hit point on unit sphere -> world normal
                h0, h1, h2 = o0 + tt * d[0], o1 + tt * d[1], o2 + tt * d[2]
                nx, ny, nz = h0 / rx, h1 / ry, h2 / rz
                wx, wy = nx * ca - ny * sa, nx * sa + ny * ca
                n = norm(world2cam(wx, wy, nz))
                color[key] = shade(n, rgb, mat, h0 * rx * ca - h1 * ry * sa + cx, cy + h0 * rx * sa + h1 * ry * ca - lift)
    return color


def shade(n, rgb, mat, wx, wy):
    nx, ny, nz = n
    key = max(0.0, nx * KEY[0] + ny * KEY[1] + nz * KEY[2])
    fill = max(0.0, nx * FILL[0] + ny * FILL[1] + nz * FILL[2]) * 0.25
    rim = (1 - max(0.0, nz)) ** 3 * 0.45
    ao = 0.6 + 0.4 * min(1.0, max(0.0, wy) / 0.9)
    gloss = mat in ("eye", "gloss")
    spec = max(0.0, nx * HALF[0] + ny * HALF[1] + nz * HALF[2]) ** (40 if gloss else 12) * (1.4 if gloss else 0.18)
    r, g, b = rgb
    if mat == "stripe" and math.sin(wx * 11 + math.sin(wy * 6)) > 0.45:
        r, g, b = r * 0.72, g * 0.62, b * 0.55
    lit = (0.22 + key * 0.85 + fill) * ao
    return (min(255, int(r * lit + SKY_RIM[0] * rim * 0.5 + 255 * spec)),
            min(255, int(g * lit + SKY_RIM[1] * rim * 0.5 + 255 * spec)),
            min(255, int(b * lit + SKY_RIM[2] * rim * 0.5 + 255 * spec)))


# ---------- terminal output -------------------------------------------------
def compose(cols, rows, pix, text):
    """Build one string per row from the pixel map and text overlay."""
    out = []
    for row in range(rows):
        parts = []
        last = None
        for col in range(cols):
            t = text.get((col, row))
            if t:
                ch, fg = t
                attr = "\x1b[49;1;38;2;%d;%d;%dm" % fg
            else:
                top, bot = pix.get((col, 2 * row)), pix.get((col, 2 * row + 1))
                if top and bot:
                    ch, attr = "▀", "\x1b[22;38;2;%d;%d;%d;48;2;%d;%d;%dm" % (top + bot)
                elif top:
                    ch, attr = "▀", "\x1b[22;49;38;2;%d;%d;%dm" % top
                elif bot:
                    ch, attr = "▄", "\x1b[22;49;38;2;%d;%d;%dm" % bot
                else:
                    ch, attr = " ", "\x1b[0m"
            if attr != last:
                parts.append(attr)
                last = attr
            parts.append(ch)
        parts.append("\x1b[0m")
        out.append("".join(parts))
    return out


def put_text(text, col, row, s, fg):
    for i, ch in enumerate(s):
        text[(col + i, row)] = (ch, fg)


def read_keys():
    keys = []
    while select.select([sys.stdin], [], [], 0)[0]:
        data = os.read(sys.stdin.fileno(), 64).decode(errors="ignore")
        i = 0
        while i < len(data):
            if data.startswith("\x1b[C", i):
                keys.append("RIGHT"); i += 3
            elif data.startswith("\x1b[D", i):
                keys.append("LEFT"); i += 3
            elif data[i] == "\x1b" and i + 1 < len(data) and data[i + 1] == "[":
                i += 3
            else:
                keys.append(data[i]); i += 1
    return keys


# ---------- main loop -------------------------------------------------------
def main(kind):
    sounds = {"cat": "meow!", "dog": "woof!"}
    x = None
    direction, facing = 1, 0.0
    view_yaw, pitch, spin = -0.55, 0.3, False
    jump_v = jump_h = 0.0
    mode, phase = "run", 0.0
    food, eat_timer = None, 0
    bubble, bubble_timer = "", 0
    hearts = []
    help_until = time.time() + 6
    next_idle = time.time() + random.uniform(15, 30)
    prev, prev_size = [], None
    t0 = time.time()
    w_ = sys.stdout.write

    while True:
        for k in read_keys():
            if k in ("q", "\x1b"):
                return
            if k == " " and jump_h == 0 and mode != "sit":
                jump_v = 0.32
            elif k in ("c", "d"):
                kind = "cat" if k == "c" else "dog"
            elif k == "s":
                mode = "run" if mode == "sit" else "sit"
            elif k == "LEFT":
                direction = -1
            elif k == "RIGHT":
                direction = 1
            elif k == "[":
                view_yaw -= 0.25
            elif k == "]":
                view_yaw += 0.25
            elif k == "r":
                spin = not spin
            elif k == "?":
                help_until = time.time() + 6
            elif k == "f":
                food = random.randint(4, max(5, os.get_terminal_size().columns - 6))
                mode = "run"

        t = time.time() - t0
        cols, rows = os.get_terminal_size()
        if (cols, rows) != prev_size:
            prev, prev_size = [], (cols, rows)
            w_("\x1b[2J")
        Hpx = rows * 2
        ground = Hpx - 2                          # pixel row of the grass top
        scale = max(3.0, min(16.0, (ground - 2) / 2.5))
        half = 2.0 * scale
        if x is None:
            x = half + 1
        x = min(max(x, half), max(half, cols - 1 - half))

        # behaviour
        if mode == "run" and food is None and time.time() > next_idle:
            mode, next_idle = "sit", time.time() + random.uniform(20, 40)
        elif mode == "sit" and random.random() < 0.004:
            mode = "run"
        if food is not None and mode == "run":
            mouth = x + direction * 1.6 * scale
            direction = 1 if food > x else -1
            if abs(food - mouth) < 2 or abs(food - x) < 1:
                mode, eat_timer, food = "eat", 30, None
                bubble, bubble_timer = sounds[kind], 30
                hearts += [[mouth + random.randint(-2, 2), rows - 2 - scale, 14 + i * 3] for i in range(3)]
        if mode == "eat":
            eat_timer -= 1
            if eat_timer <= 0:
                mode = "run"
        target = 0.0 if direction > 0 else math.pi
        facing += (target - facing) * 0.2
        if mode == "run":
            phase += 0.5
            if abs(target - facing) < 0.3:
                x += 0.8 * direction
            if x + half >= cols - 1:
                direction = -1
            elif x - half <= 0:
                direction = 1
        if jump_v or jump_h:
            jump_h += jump_v
            jump_v -= 0.05
            if jump_h <= 0:
                jump_h = jump_v = 0.0
        if spin:
            view_yaw += 0.04
        if random.random() < 0.003 and not bubble_timer:
            bubble, bubble_timer = sounds[kind], 25

        # pixels: grass, shadow, pet
        pix = {}
        sh_w = 1.5 * scale * max(0.35, 1 - jump_h * 0.5)
        for px in range(cols):
            grain = 1.0 + 0.12 * math.sin(px * 1.7 + (px * 7 % 5))
            dx = (px + 0.5 - x) / sh_w
            dark = 1.0 - 0.55 * max(0.0, 1 - dx * dx)
            for py, base in ((ground, GRASS_TOP), (ground + 1, GRASS_LOW)):
                pix[(px, py)] = tuple(min(255, int(c * grain * dark)) for c in base)
        pix.update(render(build(kind, mode, phase, t), facing + view_yaw, pitch,
                          scale, x, ground - 0.5, jump_h, cols, ground))

        # text overlay
        text = {}
        if food is not None:
            put_text(text, food, rows - 2, "o" if kind == "dog" else "<><", (240, 90, 90))
        if bubble_timer:
            hx = int(x + math.cos(facing) * 1.3 * scale)
            hy = int((ground - (2.4 + jump_h) * scale) / 2) - 1
            put_text(text, max(0, hx - len(bubble) // 2), max(0, hy), bubble, (240, 240, 240))
            bubble_timer -= 1
        for h in hearts:
            h[1] -= 0.2
            h[2] -= 1
            if h[1] >= 0:
                put_text(text, int(h[0]), int(h[1]), "♥", (240, 80, 110))
        hearts = [h for h in hearts if h[2] > 0]
        if time.time() < help_until:
            msg = " space jump · f food · s sit · c/d · ←/→ · [ ] camera · r spin · q quit "
            put_text(text, 0, 0, msg[: cols - 1], (150, 150, 160))

        # draw only the rows that changed
        lines = compose(cols, rows, pix, text)
        buf = []
        for i, line in enumerate(lines):
            if i >= len(prev) or prev[i] != line:
                buf.append("\x1b[%d;1H%s" % (i + 1, line))
        prev = lines
        if buf:
            w_("".join(buf))
            sys.stdout.flush()
        time.sleep(max(0.0, 0.05 - (time.time() - t0 - t)))


if __name__ == "__main__":
    kind = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] in PALETTE else "cat"
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    try:
        tty.setcbreak(fd)
        sys.stdout.write("\x1b[?1049h\x1b[?25l\x1b[2J")
        sys.stdout.flush()
        main(kind)
    except KeyboardInterrupt:
        pass
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        sys.stdout.write("\x1b[0m\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
