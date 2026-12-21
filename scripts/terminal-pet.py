#!/usr/bin/env python3
"""Terminal pet: a little cat or dog running across your terminal pane.

Usage: terminal-pet.py [cat|dog]

Keys:  space  jump        c / d  switch to cat / dog
       s      sit / run   ← / →  change direction
       f      drop food   q      quit
"""
import curses
import random
import sys
import time

SWAP = str.maketrans("()[]{}<>/\\", ")(][}{><\\/")

CAT = {
    "run": [
        [r"         /\_/\ ",
         r"  \_____( o.o )",
         r"  /  __    __/ ",
         r" /_/  /_/  \_\ "],
        [r"         /\_/\ ",
         r"  /_____( o.o )",
         r"   \ __    __/ ",
         r"   /_/\_\ /_/  "],
    ],
    "sit": [
        [r"      /\_/\    ",
         r"     ( -.- ) z ",
         r"      )   (    ",
         r"  ~~~(_)_(_)   "],
        [r"      /\_/\  z ",
         r"     ( -.- )   ",
         r"      )   (    ",
         r"  ~~~(_)_(_)   "],
    ],
    "eat": [
        [r"         /\_/\ ",
         r"  \_____( ^.^ )",
         r"  /  __   _/ ~ ",
         r" /_/  /_/ \_\  "],
    ],
    "sound": "meow!",
}

DOG = {
    "run": [
        [r"            __  ",
         r"  \_______o' _) ",
         r"   )  ___    /  ",
         r"  /_/     \_\   "],
        [r"            __  ",
         r"  /_______o' _) ",
         r"   )  ___    /  ",
         r"    \_\  /_/    "],
    ],
    "sit": [
        [r"        __     ",
         r"   ___o' _)  z ",
         r"  (   ___/     ",
         r"  (_)_(_)      "],
        [r"        __   z ",
         r"   ___o' _)    ",
         r"  (   ___/     ",
         r"  (_)_(_)      "],
    ],
    "eat": [
        [r"               ",
         r"  \_______  __ ",
         r"   )  ___ o' _)",
         r"  /_/     \_\  "],
    ],
    "sound": "woof!",
}

PETS = {"cat": CAT, "dog": DOG}


def mirror(frame):
    width = max(len(l) for l in frame)
    return [l.ljust(width)[::-1].translate(SWAP) for l in frame]


def draw(win, y, x, lines, attr=0):
    h, w = win.getmaxyx()
    for i, line in enumerate(lines):
        row = y + i
        if not 0 <= row < h:
            continue
        for j, ch in enumerate(line):
            col = x + j
            if ch != " " and 0 <= col < w - 1:
                try:
                    win.addstr(row, col, ch, attr)
                except curses.error:
                    pass


def main(stdscr, kind):
    curses.curs_set(0)
    stdscr.nodelay(True)
    curses.use_default_colors()
    curses.init_pair(1, curses.COLOR_YELLOW, -1)   # cat
    curses.init_pair(2, curses.COLOR_CYAN, -1)     # dog
    curses.init_pair(3, curses.COLOR_GREEN, -1)    # ground
    curses.init_pair(4, curses.COLOR_RED, -1)      # hearts / food
    curses.init_pair(5, curses.COLOR_WHITE, -1)    # text

    x, direction = 0.0, 1
    speed = 0.9
    jump_v, jump_h = 0.0, 0.0
    mode = "run"
    tick = 0
    food = None
    eat_timer = 0
    bubble, bubble_timer = "", 0
    hearts = []  # [x, y, ttl]
    next_idle = time.time() + random.uniform(15, 30)

    while True:
        key = stdscr.getch()
        if key in (ord("q"), 27):
            break
        elif key == ord(" ") and jump_h == 0 and mode != "sit":
            jump_v = 1.6
        elif key == ord("c"):
            kind = "cat"
        elif key == ord("d"):
            kind = "dog"
        elif key == ord("s"):
            mode = "run" if mode == "sit" else "sit"
        elif key == curses.KEY_LEFT:
            direction = -1
        elif key == curses.KEY_RIGHT:
            direction = 1
        elif key == ord("f"):
            h, w = stdscr.getmaxyx()
            food = random.randint(2, max(3, w - 4))
            mode = "run"

        pet = PETS[kind]
        h, w = stdscr.getmaxyx()
        sprite_w = len(pet["run"][0][0])
        ground_y = h - 2
        base_y = ground_y - 4

        # random naps
        if mode == "run" and food is None and time.time() > next_idle:
            mode = "sit"
            next_idle = time.time() + random.uniform(20, 40)
        elif mode == "sit" and random.random() < 0.004:
            mode = "run"

        # chase food
        if food is not None and mode == "run":
            center = x + sprite_w / 2
            direction = 1 if food > center else -1
            if abs(food - center) < 2:
                mode, eat_timer = "eat", 25
                food = None
                bubble, bubble_timer = pet["sound"], 30
                hearts += [[x + sprite_w / 2 + random.randint(-2, 2), base_y - 1, 12 + i * 3] for i in range(3)]

        if mode == "eat":
            eat_timer -= 1
            if eat_timer <= 0:
                mode = "run"

        # movement
        if mode == "run":
            x += speed * direction
            if x + sprite_w >= w - 1:
                x, direction = w - 1 - sprite_w, -1
            elif x <= 0:
                x, direction = 0, 1
        if jump_v or jump_h:
            jump_h += jump_v
            jump_v -= 0.35
            if jump_h <= 0:
                jump_h, jump_v = 0.0, 0.0

        if random.random() < 0.003 and not bubble_timer:
            bubble, bubble_timer = pet["sound"], 25

        # render
        stdscr.erase()
        frames = pet[mode]
        frame = frames[(tick // (2 if mode == "run" else 12)) % len(frames)]
        if direction < 0:
            frame = mirror(frame)
        y = base_y - int(round(jump_h))
        color = curses.color_pair(1 if kind == "cat" else 2) | curses.A_BOLD
        draw(stdscr, y, int(x), frame, color)

        ground = "".join(random.choice("_,.'`") if (i * 7 + tick // 8) % 23 == 0 else "_" for i in range(w - 1))
        draw(stdscr, ground_y, 0, [ground], curses.color_pair(3))

        if food is not None:
            draw(stdscr, ground_y - 1, food, ["o" if kind == "dog" else "<><"], curses.color_pair(4) | curses.A_BOLD)

        if bubble_timer:
            bx = int(x) + (sprite_w - 2 if direction > 0 else -len(bubble) + 2)
            draw(stdscr, y - 1, max(0, bx), [bubble], curses.color_pair(5) | curses.A_BOLD)
            bubble_timer -= 1

        for hrt in hearts:
            hrt[1] -= 0.15
            hrt[2] -= 1
            draw(stdscr, int(hrt[1]), int(hrt[0]), ["♥"], curses.color_pair(4) | curses.A_BOLD)
        hearts = [hh for hh in hearts if hh[2] > 0]

        help_line = f" {kind}  ·  space jump  f food  s sit  c/d cat/dog  ←/→  q quit "
        draw(stdscr, 0, 0, [help_line[: w - 2]], curses.color_pair(5) | curses.A_DIM)

        stdscr.refresh()
        tick += 1
        time.sleep(0.06)


if __name__ == "__main__":
    kind = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] in PETS else "cat"
    try:
        curses.wrapper(main, kind)
    except KeyboardInterrupt:
        pass
