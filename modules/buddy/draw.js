.pragma library

// Hình vẽ của các nhân vật. Toạ độ chung: khung thân 18 × 19 đơn vị (chân chạm y ≈ 18);
// Mochi vẽ thẳng theo đơn vị, các nhân vật khác vẽ trong hệ 120 × 120 (xem toSheet).

var characters = [
    { id: "mochi", name: "Mochi", hello: "Xin chào! Mình là Mochi", hand: ["#54c9b8", "#184e56"] },
    { id: "may",   name: "Mây",   hello: "Mình là Mây, bay cùng bạn nè", hand: ["#dbe8ff", "#4a5f96"] },
    { id: "dom",   name: "Đốm",   hello: "Đốm đây! Máy nóng là mình cháy to", hand: ["#ffa04d", "#8a2f1c"] },
    { id: "bit",   name: "Bít",   hello: "Bít sẵn sàng.", hand: ["#c3cde0", "#3a4466"] },
    { id: "muop",  name: "Mướp",  hello: "Meo~", hand: ["#f5b56a", "#7a4520"] },
    { id: "nam",   name: "Nấm",   hello: "Nấm sẽ nhắc bạn nghỉ ngơi", hand: ["#fff0d8", "#6b4a30"] }
];

function info(id) {
    return characters.find(c => c.id === id) || characters[0];
}

var INK = "#14222e";

function oval(ctx, cx, cy, rx, ry, color) {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.ellipse(cx - rx, cy - ry, 2 * rx, 2 * ry);
    ctx.fill();
}

function line(ctx, points, color, width) {
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.beginPath();
    ctx.moveTo(points[0], points[1]);
    for (let i = 2; i < points.length; i += 2)
        ctx.lineTo(points[i], points[i + 1]);
    ctx.stroke();
}

function shape(ctx, path, fill, stroke, width) {
    ctx.beginPath();
    ctx.path = path;
    ctx.fillStyle = fill;
    ctx.fill();
    if (stroke) {
        ctx.strokeStyle = stroke;
        ctx.lineWidth = width || 3.5;
        ctx.stroke();
    }
}

function gradient(ctx, top, bottom, from, to) {
    const g = ctx.createLinearGradient(0, top, 0, bottom);
    g.addColorStop(0, from);
    g.addColorStop(1, to);
    return g;
}

function toSheet(ctx) {
    ctx.translate(-1.8, -1.44);
    ctx.scale(0.18, 0.18);
}

function feet(ctx, s, color) {
    oval(ctx, 44 + s.step * 5, 108 - Math.max(0, s.step) * 5, 10, 6, color);
    oval(ctx, 76 - s.step * 5, 108 - Math.max(0, -s.step) * 5, 10, 6, color);
}

// Mắt, má, miệng dùng chung; (cx, y) là giữa hai mắt, dx là nửa khoảng cách.
function face(ctx, s, cx, y, dx, size) {
    const lx = s.gazeX * 2.5, ly = s.gazeY * 2;
    cx += s.look * 4;
    for (const ex of [cx - dx, cx + dx]) {
        if (s.mood === "sleep" || s.blink)
            line(ctx, [ex - 5, y, ex + 5, y], INK, 3);
        else if (s.mood === "love")
            line(ctx, [ex - 5, y + 2, ex, y - 4, ex + 5, y + 2], INK, 3);
        else {
            const up = s.mood === "think" ? -3 : 0;
            oval(ctx, ex + lx, y + up + ly, 5 * size, 7 * size, INK);
            oval(ctx, ex + lx + 2, y + up + ly - 3, 2, 2, "#ffffff");
        }
    }
    oval(ctx, cx - dx - 10, y + 11, 6, 3.5, "#ff8fa3");
    oval(ctx, cx + dx + 10, y + 11, 6, 3.5, "#ff8fa3");
    mouth(ctx, s, cx, y + 9, INK, 2.6);
}

function mouth(ctx, s, mx, my, color, width) {
    if (s.mood === "talk") {    // há miệng theo độ to đang phát
        oval(ctx, mx, my + 3, 5, 1 + 7 * Math.min(1, s.voice || 0), color);
        return;
    }
    if (s.air) {
        oval(ctx, mx, my + 3, 4.5, 5, color);
        return;
    }
    const open = s.mood === "love" || s.mood === "wave";
    ctx.beginPath();
    ctx.moveTo(mx - 6, my);
    ctx.quadraticCurveTo(mx, my + (open ? 15 : 7), mx + 6, my);
    ctx.strokeStyle = ctx.fillStyle = color;
    ctx.lineWidth = width;
    if (open) {
        ctx.closePath();
        ctx.fill();
    }
    ctx.stroke();
}

// lá nhọn hai đầu, từ cuống (x, y) tới ngọn (tx, ty)
function leaf(ctx, x, y, tx, ty) {
    const mx = (x + tx) / 2, my = (y + ty) / 2;
    const nx = (y - ty) * 0.45, ny = (tx - x) * 0.45;
    ctx.fillStyle = "#70be48";
    ctx.beginPath();
    ctx.moveTo(x, y);
    ctx.quadraticCurveTo(mx + nx, my + ny, tx, ty);
    ctx.quadraticCurveTo(mx - nx, my - ny, x, y);
    ctx.fill();
}

function mochi(ctx, s) {
    const top = 4 + s.squash;
    const base = 17.4;
    const half = 8.6 + s.squash * 0.3;

    oval(ctx, 6 + s.step, 18 - Math.max(0, s.step), 1.9, 1.2, "#184e56");
    oval(ctx, 12 - s.step, 18 - Math.max(0, -s.step), 1.9, 1.2, "#184e56");

    const shade = ctx.createLinearGradient(0, top, 0, base);
    shade.addColorStop(0, "#7fe0cf");
    shade.addColorStop(0.55, "#54c9b8");
    shade.addColorStop(1, "#349a96");
    ctx.fillStyle = shade;
    ctx.strokeStyle = "#184e56";
    ctx.lineWidth = 0.7;
    ctx.beginPath();
    ctx.moveTo(9, top);
    ctx.bezierCurveTo(9 + half * 0.7, top, 9 + half, top + 4, 9 + half, base - 4.5);
    ctx.bezierCurveTo(9 + half, base - 1, 9 + half * 0.65, base, 9, base);
    ctx.bezierCurveTo(9 - half * 0.65, base, 9 - half, base - 1, 9 - half, base - 4.5);
    ctx.bezierCurveTo(9 - half, top + 4, 9 - half * 0.7, top, 9, top);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
    line(ctx, [3.4, top + 4.2, 4.2, top + 2.8, 5.8, top + 1.8], "#c4f6ea", 0.9);

    // mầm lá, đung đưa nhẹ
    const sway = 0.5 * Math.sin(s.t * 2.5);
    line(ctx, [9, top + 0.1, 9 + sway * 0.4, top - 2.4], "#468034", 0.7);
    leaf(ctx, 9 + sway * 0.4, top - 2.2, 4.8 + sway, top - 4);
    leaf(ctx, 9 + sway * 0.4, top - 2.2, 12.8 + sway, top - 3.6);

    // mặt
    const look = s.look * 0.8;
    const eyeY = top + 6.4;
    for (const ex of [6 + look, 12 + look]) {
        if (s.mood === "sleep" || s.blink)
            line(ctx, [ex - 1, eyeY, ex + 1, eyeY], INK, 0.55);
        else if (s.mood === "love")
            line(ctx, [ex - 1, eyeY + 0.4, ex, eyeY - 0.7, ex + 1, eyeY + 0.4], INK, 0.55);
        else {
            const up = s.mood === "think" ? -0.6 : 0;
            oval(ctx, ex, eyeY + up, 1.05, 1.45, INK);
            oval(ctx, ex + 0.35, eyeY + up - 0.55, 0.42, 0.42, "#ffffff");
        }
    }
    oval(ctx, 3.9 + look, eyeY + 2, 1.15, 0.65, "#ff8fa3");
    oval(ctx, 14.1 + look, eyeY + 2, 1.15, 0.65, "#ff8fa3");
    ctx.save();
    ctx.translate(9 + look, eyeY + 2);
    ctx.scale(0.19, 0.19);
    mouth(ctx, s, 0, 0, INK, 2.4);
    ctx.restore();
}

// Mây: lơ lửng; mưa, tuyết, mặt trời hay trăng theo thời tiết thật (mã WMO).
function may(ctx, s) {
    toSheet(ctx);
    const c = s.weather;
    const rain = (c >= 51 && c <= 67) || (c >= 80 && c <= 82) || c >= 95;
    const snow = (c >= 71 && c <= 77) || c === 85 || c === 86;
    const y = -8 + Math.sin(s.t * 2) * 4 + s.squash * 2;

    if (c >= 0 && c <= 2) {
        if (s.night) {
            shape(ctx, "M100 6C86 8 82 32 102 38C90 46 70 36 72 22C74 8 90 2 100 6Z", "#ffe9a3", "#b39a45", 2.5);
        } else {
            for (let i = 0; i < 8; i++) {
                const a = i * Math.PI / 4 + s.t * 0.6;
                line(ctx, [94 + Math.cos(a) * 18, 26 + Math.sin(a) * 18, 94 + Math.cos(a) * 24, 26 + Math.sin(a) * 24], "#ffd04d", 3);
            }
            oval(ctx, 94, 26, 14, 14, "#ffd04d");
        }
    }
    if (rain || snow) {
        for (let i = 0; i < 4; i++) {
            const d = (s.t * (snow ? 10 : 28) + i * 9) % 22;
            const x = 34 + i * 18;
            if (snow)
                oval(ctx, x + Math.sin(s.t * 3 + i) * 3, 94 + d, 3, 3, "#ffffff");
            else
                line(ctx, [x, 92 + d, x - 3, 99 + d], "#6fb4ff", 4);
        }
    }

    ctx.translate(0, y);
    shape(ctx, "M28 96C8 96 6 68 26 64C22 40 50 28 64 44C78 30 104 42 96 64C116 66 114 96 94 96Z",
          gradient(ctx, 36, 96, "#ffffff", rain ? "#93a9d6" : "#bcd4ff"), "#4a5f96");
    face(ctx, s, 60, 68, 17, 1);
}

// Đốm: ngọn lửa cao dần theo tải CPU.
function dom(ctx, s) {
    toSheet(ctx);
    feet(ctx, s, "#8a2f1c");
    const hot = Math.max(0, Math.min(1, (s.load - 0.15) / 0.75));
    const flicker = Math.sin(s.t * 11) * 0.025 + Math.sin(s.t * 7) * 0.02;
    ctx.save();
    ctx.translate(60, 108);
    ctx.scale(1 + hot * 0.08, 0.95 + hot * 0.25 + flicker - s.squash * 0.04);
    ctx.translate(-60, -108);
    if (hot > 0.6)
        oval(ctx, 60, 70, 50, 46, "rgba(255, 90, 40, 0.28)");
    shape(ctx, "M62 14C66 34 96 48 96 76C96 98 80 108 60 108C40 108 24 98 24 76C24 58 38 50 42 36C50 42 52 46 52 52C62 42 64 28 62 14Z",
          gradient(ctx, 14, 108, "#ffd666", hot > 0.7 ? "#ff3d2e" : "#ff6b3d"), "#8a2f1c");
    ctx.restore();
    face(ctx, s, 60, 72, 17, 1);
}

// Bít: màn hình mặt đổi theo pin, số thông báo ở góc.
function bit(ctx, s) {
    toSheet(ctx);
    feet(ctx, s, "#3a4466");
    const low = s.battery >= 0 && s.battery <= 0.2 && !s.charging;
    ctx.translate(0, s.squash * 3);
    line(ctx, [60, 30, 60, 16], "#3a4466", 4);
    oval(ctx, 60, 14, 7, 7, s.updates > 0 && Math.floor(s.t * 2) % 2 ? "#ffcf5c" : "#6a5cff");
    shape(ctx, "M28 46Q28 30 44 30H76Q92 30 92 46V88Q92 104 76 104H44Q28 104 28 88Z",
          gradient(ctx, 30, 104, "#e8edf7", "#9aa8c4"), "#3a4466");
    shape(ctx, "M34 56Q34 44 46 44H74Q86 44 86 56V74Q86 86 74 86H46Q34 86 34 74Z", "#1c2440");

    const glow = low ? "#ff6b6b" : "#5ff0d6";
    const lx = s.gazeX * 3 + s.look * 3;
    for (const ex of [48, 72]) {
        if (s.mood === "sleep" || s.blink)
            line(ctx, [ex - 5, 62, ex + 5, 62], glow, 3);
        else if (s.mood === "love")
            line(ctx, [ex - 5, 65, ex, 57, ex + 5, 65], glow, 3.5);
        else
            line(ctx, [ex + lx, s.mood === "think" ? 55 : 59, ex + lx, s.mood === "think" ? 63 : 66], glow, 8);
    }
    if (low) {
        // biểu tượng pin sắp cạn
        line(ctx, [49, 72, 69, 72, 69, 82, 49, 82, 49, 72], glow, 2);
        line(ctx, [72, 75, 72, 79], glow, 3);
        if (Math.floor(s.t * 3) % 2)
            line(ctx, [53, 75, 53, 79], glow, 3);
    } else {
        ctx.save();
        ctx.translate(60, 73);
        mouth(ctx, s, 0, 0, glow, 3);
        ctx.restore();
    }
    if (s.charging)
        shape(ctx, "M64 90L52 98H59L56 104L69 95H61Z", "#ffcf5c", "#3a4466", 1.5);
    if (s.notifs > 0) {
        oval(ctx, 92, 34, 13, 13, "#ff4d5e");
        ctx.fillStyle = "#ffffff";
        ctx.font = "bold 15px sans-serif";
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        ctx.fillText(s.notifs > 9 ? "9+" : String(s.notifs), 92, 35);
    }
}

// Mướp: đuôi ve vẩy, mắt nhìn theo con trỏ, ngủ thì cuộn tròn.
function muop(ctx, s) {
    toSheet(ctx);
    const fur = "#f0a355", edge = "#7a4520";
    if (s.mood === "sleep") {
        const b = Math.sin(s.t * 2) * 1.5;
        shape(ctx, "M14 90C14 " + (66 - b) + " 40 " + (58 - b) + " 64 " + (58 - b) + "C92 " + (58 - b) + " 108 76 108 92C108 106 92 110 62 110C32 110 14 106 14 90Z",
              gradient(ctx, 58, 110, "#ffd9a0", fur), edge);
        shape(ctx, "M20 82L18 54L36 68Q44 66 50 70L64 56L66 84C66 98 54 104 42 104C28 104 20 96 20 82Z", "#ffd9a0", edge);
        line(ctx, [30, 86, 38, 86], INK, 3);
        line(ctx, [48, 86, 56, 86], INK, 3);
        mouth(ctx, s, 43, 92, INK, 2.2);
        ctx.beginPath();
        ctx.path = "M106 92C104 112 76 112 58 104";
        ctx.strokeStyle = edge;
        ctx.lineWidth = 13;
        ctx.stroke();
        ctx.strokeStyle = fur;
        ctx.lineWidth = 7;
        ctx.stroke();
        return;
    }
    feet(ctx, s, edge);
    const w = Math.sin(s.t * 3) * 7;
    ctx.beginPath();
    ctx.path = "M92 92Q" + (116 + w / 2) + " 92 " + (110 + w) + " 64";
    ctx.strokeStyle = edge;
    ctx.lineWidth = 13;
    ctx.stroke();
    ctx.strokeStyle = fur;
    ctx.lineWidth = 7;
    ctx.stroke();
    ctx.translate(0, s.squash * 3);
    shape(ctx, "M24 74C22 50 24 24 30 24C36 24 44 34 48 40Q60 37 72 40C76 34 84 24 90 24C96 24 98 50 96 74C96 96 80 106 60 106C40 106 24 96 24 74Z",
          gradient(ctx, 24, 106, "#ffd9a0", fur), edge);
    line(ctx, [52, 45, 54, 53], "#c87b32", 4);
    line(ctx, [60, 43, 60, 53], "#c87b32", 4);
    line(ctx, [68, 45, 66, 53], "#c87b32", 4);
    face(ctx, s, 60, 68, 17, 1);
}

// Nấm: cây nấm nhỏ.
function nam(ctx, s) {
    toSheet(ctx);
    feet(ctx, s, "#6b4a30");
    ctx.translate(0, s.squash * 2);
    shape(ctx, "M36 62H84L90 90Q92 106 60 106Q28 106 30 90Z", gradient(ctx, 62, 106, "#fff4e0", "#efd3ac"), "#6b4a30");
    face(ctx, s, 60, 81, 13, 0.85);
    ctx.translate(0, s.squash * 2);
    shape(ctx, "M12 62C12 32 34 16 60 16C86 16 108 32 108 62Q108 70 96 70H24Q12 70 12 62Z",
          gradient(ctx, 16, 70, "#ff8a8a", "#d9416a"), "#7c2038");
    oval(ctx, 36, 40, 8, 8, "#ffffff");
    oval(ctx, 72, 30, 6, 6, "#ffffff");
    oval(ctx, 90, 52, 7, 7, "#ffffff");
}

function heart(ctx, cx, cy) {
    ctx.fillStyle = "#ff8fa3";
    ctx.beginPath();
    ctx.moveTo(cx, cy + 2.6);
    ctx.bezierCurveTo(cx - 5, cy - 0.6, cx - 2.6, cy - 4, cx, cy - 1.4);
    ctx.bezierCurveTo(cx + 2.6, cy - 4, cx + 5, cy - 0.6, cx, cy + 2.6);
    ctx.fill();
}

// hiệu ứng theo tâm trạng, ở phía còn chỗ
function effects(ctx, s) {
    const top = 4;
    const sx = s.rightSide ? 21 : -3;
    if (s.mood === "wave") {
        const lift = Math.sin(s.t * 12);
        const hand = info(s.character).hand;
        oval(ctx, (s.rightSide ? 18.6 : -0.6) + lift * 0.4, top + 4 + lift, 1.6, 1.6, hand[0]);
        ctx.lineWidth = 0.6;
        ctx.strokeStyle = hand[1];
        ctx.stroke();
    } else if (s.mood === "love") {
        heart(ctx, sx, top - 1 - (s.t * 4) % 3);
    } else if (s.mood === "sleep") {
        const d = (s.t * 1.5) % 3;
        const zx = sx - 1 + d, zy = top - d * 2;
        line(ctx, [zx, zy, zx + 2.4, zy, zx, zy + 2.6, zx + 2.4, zy + 2.6], "#96a0be", 0.6);
    } else if (s.mood === "listen") {
        // sóng âm bay vào tai, to nhỏ theo giọng người nói
        for (let i = 0; i < 3; i++) {
            const h = 0.8 + (1 + 3.5 * (s.voice || 0)) * Math.abs(Math.sin(s.t * 6 + i));
            const x = sx + (s.rightSide ? 1 : -1) * i * 1.8;
            line(ctx, [x, top + 4 - h, x, top + 4 + h], "#ffcf5c", 0.9);
        }
    } else if (s.mood === "think") {
        for (let i = 0; i < Math.floor(s.t * 3) % 4; i++)
            oval(ctx, sx + (s.rightSide ? 1 : -1) * i * 2.6, top + 2 - i, 0.6 + i * 0.25, 0.6 + i * 0.25, "#ffffff");
    }
}

var painters = { mochi: mochi, may: may, dom: dom, bit: bit, muop: muop, nam: nam };

function paint(ctx, s) {
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.save();
    (painters[s.character] || mochi)(ctx, s);
    ctx.restore();
    effects(ctx, s);
}
