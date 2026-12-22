.pragma library

// Mochi: cùng bộ sprite với scripts/terminal-buddy.py.
// Mỗi ký tự là một điểm ảnh, '.' là trong suốt.
var palette = {
    o: "#184e56",
    b: "#54c9b8",
    l: "#98e8d6",
    d: "#349a96",
    e: "#14222e",
    p: "#ff8fa3",
    g: "#70be48",
    s: "#468034",
    y: "#ffcf5c",
    n: "#aa6e32",
    a: "#96a0be",
    w: "#ffffff"
};

var body = [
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
    ".....oooooooo....."
];

var squash = [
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
    "....oooooooooo...."
];

var sprout = [
    [".gg....", "gggg.gg", ".ggsggg", "...s...", "...s..."],
    ["....gg.", "gg.gggg", "gggsgg.", "...s...", "...s..."]
];

var feet = {
    stand: ["....ooo....ooo....", "....ooo....ooo...."],
    step1: ["...ooo......ooo...", "...ooo............"],
    step2: ["...ooo......ooo...", "............ooo..."]
};

var eyes = {
    open: ["ew", "ee", "ee"],
    blink: ["..", "ee", ".."],
    happy: [".e.", "e.e"],
    up: ["ee", "ew", ".."]
};

var heart = [
    ".pp.pp.",
    "ppppppp",
    ".ppppp.",
    "..ppp..",
    "...p..."
];

var snack = [
    ".yyy.",
    "yyyyy",
    "nnnnn"
];

var zed = [
    "aaaa",
    "..a.",
    ".a..",
    "aaaa"
];

var dot = [
    "ww",
    "ww"
];

var hand = [
    ".oo.",
    "olbo",
    "obbo",
    ".oo."
];
