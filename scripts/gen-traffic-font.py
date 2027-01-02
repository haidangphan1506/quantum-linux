#!/usr/bin/env python3
"""Tạo assets/fonts/quantum-traffic.ttf: ký hiệu ×, −, ⤡ của nút cửa sổ (hyprbars chỉ vẽ được chữ).
U+F8F1 đóng, U+F8F2 thu nhỏ, U+F8F3 phóng to (vùng riêng chưa font nào khác dùng). Chạy lại khi muốn đổi hình."""
import pathlib
import struct

EM, ASC, DESC = 1000, 800, -200
CX, CY = 500, (ASC + DESC) // 2
A, T = 331, 106          # nửa bề ngang dấu ×, nửa bề dày nét chéo (đo theo trục)
# toạ độ quanh tâm, y hướng lên, theo chiều kim đồng hồ
GLYPHS = [
    [[(-A, A - T), (-A + T, A), (0, T), (A - T, A), (A, A - T), (T, 0),
      (A, -A + T), (A - T, -A), (0, -T), (-A + T, -A), (-A, -A + T), (-T, 0)]],
    [[(-449, 75), (449, 75), (449, -75), (-449, -75)]],
    [[(-184, 398), (398, 398), (398, -179)], [(-393, 189), (184, -388), (-393, -388)]],
]


def glyph(contours):
    pts = [(CX + x, CY + y) for c in contours for x, y in c]
    ends, n = [], 0
    for c in contours:
        n += len(c)
        ends.append(n - 1)
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    data = struct.pack(">5h", len(contours), min(xs), min(ys), max(xs), max(ys))
    data += struct.pack(f">{len(ends)}H", *ends) + struct.pack(">H", 0) + bytes([1] * len(pts))
    for axis in (xs, ys):
        prev = 0
        for v in axis:
            data += struct.pack(">h", v - prev)
            prev = v
    return data + b"\0" * (-len(data) % 4)


def pad(b):
    return b + b"\0" * (-len(b) % 4)


def checksum(b):
    b = pad(b)
    return sum(struct.unpack(f">{len(b) // 4}I", b)) & 0xFFFFFFFF


def build():
    glyphs = [b""] + [glyph(g) for g in GLYPHS]  # 0 = .notdef
    count = len(glyphs)
    offsets = [0]
    for g in glyphs:
        offsets.append(offsets[-1] + len(g))
    name = "Quantum Traffic"
    records = [(1, name), (2, "Regular"), (4, name), (6, "QuantumTraffic")]
    strings, entries = b"", b""
    for nid, s in records:
        enc = s.encode("utf-16-be")
        entries += struct.pack(">6H", 3, 1, 0x409, nid, len(enc), len(strings))
        strings += enc
    segs = [(0xF8F1, 0xF8F3, (1 - 0xF8F1) & 0xFFFF), (0xFFFF, 0xFFFF, 1)]
    sub = struct.pack(">7H", 4, 16 + 8 * len(segs), 0, 2 * len(segs), 4, 1, 0)
    sub += struct.pack(">2H", *[s[1] for s in segs]) + struct.pack(">H", 0)
    sub += struct.pack(">2H", *[s[0] for s in segs])
    sub += struct.pack(">2H", *[s[2] & 0xFFFF for s in segs]) + struct.pack(">2H", 0, 0)
    tables = {
        b"OS/2": struct.pack(">HhHHH11h10s4I4s3H3h2H2I2h3H", 4, EM, 400, 5, 0, *[0] * 11, b"\0" * 10,
                             0, 1 << 28, 0, 0, b"QNTM", 0x40, 0xF8F1, 0xF8F3, ASC, DESC, 0, ASC, -DESC,
                             0, 0, 500, 700, 0, 32, 0),
        b"cmap": struct.pack(">4HI", 0, 1, 3, 1, 12) + sub,
        b"glyf": b"".join(glyphs),
        b"head": struct.pack(">2H3I2H2q4h2H3h", 1, 0, 0x10000, 0, 0x5F0F3CF5, 0x000B, EM, 0, 0,
                             0, DESC, EM, ASC, 0, 8, 2, 1, 0),
        b"hhea": struct.pack(">I3hH11hH", 0x10000, ASC, DESC, 0, EM, 0, 0, EM, 1, 0, 0, 0, 0, 0, 0, 0, count),
        b"hmtx": b"".join(struct.pack(">Hh", EM, 0) for _ in glyphs),
        b"loca": struct.pack(f">{count + 1}I", *offsets),
        b"maxp": struct.pack(">I14H", 0x10000, count, 12, 2, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0),
        b"name": struct.pack(">3H", 0, len(records), 6 + 12 * len(records)) + entries + strings,
        b"post": struct.pack(">2I2h5I", 0x30000, 0, -100, 50, 0, 0, 0, 0, 0),
    }
    n = len(tables)
    sr = 16 * 2 ** (n.bit_length() - 1)
    head = struct.pack(">I4H", 0x10000, n, sr, n.bit_length() - 1, 16 * n - sr)
    offset = 12 + 16 * n
    directory, body, head_at = b"", b"", 0
    for tag, data in sorted(tables.items()):
        if tag == b"head":
            head_at = offset
        directory += struct.pack(">4s3I", tag, checksum(data), offset, len(data))
        body += pad(data)
        offset += len(pad(data))
    font = bytearray(head + directory + body)
    struct.pack_into(">I", font, head_at + 8, (0xB1B0AFBA - checksum(bytes(font))) & 0xFFFFFFFF)
    return bytes(font)


out = pathlib.Path(__file__).resolve().parent.parent / "assets/fonts/quantum-traffic.ttf"
out.write_bytes(build())
print(out)
