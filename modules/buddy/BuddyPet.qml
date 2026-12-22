import QtQuick

// Mochi: hình vẽ, hành vi và thao tác chuột. Chỉ dùng QtQuick (cửa sổ nổi nằm ở
// Buddy.qml) nên chạy thử được ngoài Quickshell.
Item {
    id: root

    property int pixel: 5           // cỡ: số px cho mỗi đơn vị vẽ
    property bool running: true
    property bool dark: true

    // Góc trên trái của thân (18 × 19 đơn vị, tính cả mầm lá và chân).
    property real petX: 0
    property real petY: 0
    readonly property int petW: 18 * pixel
    readonly property int petH: 19 * pixel

    // idle | walk | wave | love | think | sleep
    property string mood: "idle"
    property real moodLeft: 2
    property real clock: 0
    property real blink: 3
    property real hop: 0            // độ cao đang nhảy
    property real hopSpeed: 0
    property int dir: 1
    property string say: ""
    property real sayLeft: 0
    property bool snackOut: false
    property real snackX: 0
    property real snackY: 0
    property bool menuOpen: false
    readonly property bool held: drag.active

    // Vùng nhận chuột: cửa sổ dùng làm mask, phần còn lại click xuyên qua.
    readonly property alias hitArea: hit
    readonly property alias menuArea: menu

    signal dropped()        // vừa được kéo thả tới chỗ mới
    signal hideRequested()

    function speak(text, seconds) {
        say = text;
        sayLeft = seconds || 2;
    }

    function setMood(name, seconds) {
        mood = name;
        moodLeft = seconds;
    }

    function wave() { setMood("wave", 2); speak("Chào bạn!"); }
    function pet() { setMood("love", 2.2); speak("Hihi, thích quá~"); }
    function think() { setMood("think", 4); speak("Để mình nghĩ đã...", 4); }
    function jump() { if (hop === 0) hopSpeed = 260; }

    function toggleSleep() {
        if (mood === "sleep") {
            setMood("idle", 2);
            speak("Ngủ ngon ghê!");
        } else {
            setMood("sleep", 3600);
            sayLeft = 0;
        }
    }

    function feed() {
        if (snackOut)
            return;
        // bánh rơi cách Mochi một đoạn, về phía còn chỗ
        const side = petX + petW + 160 < width ? 1 : -1;
        snackX = Math.max(0, Math.min(width - 5 * pixel, petX + petW / 2 + side * (petW + 30)));
        snackY = Math.max(0, petY - 40);
        snackOut = true;
        setMood("idle", 1);
        speak("Ôi, bánh!");
    }

    function clamp() {
        if (width <= 0 || height <= 0)
            return;
        petX = Math.max(0, Math.min(width - petW, petX));
        petY = Math.max(0, Math.min(height - petH, petY));
    }

    onWidthChanged: clamp()
    onHeightChanged: clamp()

    // Tự chọn việc tiếp theo khi không ai nhờ gì.
    function wander() {
        const roll = Math.random();
        if (mood !== "idle" || roll < 0.45)
            setMood("idle", 2 + Math.random() * 4);
        else if (roll < 0.75) {
            dir = Math.random() < 0.5 ? -1 : 1;
            setMood("walk", 1 + Math.random() * 3);
        } else if (roll < 0.83)
            setMood("wave", 1.6);
        else if (roll < 0.90)
            setMood("think", 2.5);
        else
            setMood("sleep", 6 + Math.random() * 8);
    }

    function step(dt) {
        clock += dt;
        sayLeft -= dt;
        blink -= dt;
        if (blink < -0.15)
            blink = 2 + Math.random() * 3;

        if (hop > 0 || hopSpeed > 0) {
            hopSpeed -= 700 * dt;
            hop = Math.max(0, hop + hopSpeed * dt);
            if (hop === 0)
                hopSpeed = 0;
        }

        if (held || menuOpen)
            return;
        moodLeft -= dt;

        if (snackOut) {
            const floor = petY + petH - 3 * pixel;
            snackY = Math.min(floor, snackY + 160 * dt);
            const gap = snackX + 2.5 * pixel - (petX + petW / 2);
            if (Math.abs(gap) > 7 * pixel) {
                dir = gap > 0 ? 1 : -1;
                setMood("walk", 0.2);
            } else if (snackY >= floor - 4 * pixel) {
                snackOut = false;
                setMood("love", 2);
                speak("Ngon quá!");
            }
        }

        if (mood === "walk") {
            petX += dir * 70 * dt;
            if (petX < 0 || petX > width - petW) {
                clamp();
                dir = -dir;
            }
        }

        if (moodLeft <= 0)
            wander();
    }

    Timer {
        interval: 33
        repeat: true
        running: root.running && root.visible
        onTriggered: {
            root.step(0.033);
            art.requestPaint();
        }
    }

    // Vẽ bằng đường cong khử răng cưa; toạ độ tính theo đơn vị (nhân với `pixel`).
    Canvas {
        id: art

        // chừa lề quanh thân cho tim, «zzz», chấm suy nghĩ
        readonly property int padX: 11
        readonly property int padY: 10

        x: Math.round(root.petX) - padX * root.pixel
        y: Math.round(root.petY - root.hop) - padY * root.pixel
        width: (18 + 2 * padX) * root.pixel
        height: (19 + padY) * root.pixel
        antialiasing: true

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

        function heart(ctx, cx, cy) {
            ctx.fillStyle = "#ff8fa3";
            ctx.beginPath();
            ctx.moveTo(cx, cy + 2.6);
            ctx.bezierCurveTo(cx - 5, cy - 0.6, cx - 2.6, cy - 4, cx, cy - 1.4);
            ctx.bezierCurveTo(cx + 2.6, cy - 4, cx + 5, cy - 0.6, cx, cy + 2.6);
            ctx.fill();
        }

        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            ctx.scale(root.pixel, root.pixel);
            ctx.translate(padX, padY);
            ctx.lineCap = "round";
            ctx.lineJoin = "round";

            const mood = root.mood;
            const t = root.clock;
            const air = root.hop > 0 || root.held;
            const moving = mood === "walk" && !root.held;
            const step = moving && !air ? Math.sin(t * 14) : 0;
            // nhịp thở: thân hạ xuống và phình ngang một chút
            const squash = air ? 0 : mood === "sleep" ? 1.6 + 0.4 * Math.sin(t * 2)
                         : moving ? 0.4 * Math.abs(step) : 0.5 + 0.5 * Math.sin(t * 3);
            const top = 4 + squash;
            const base = 17.4;
            const half = 8.6 + squash * 0.3;

            // chân
            oval(ctx, 6 + step, 18 - Math.max(0, step), 1.9, 1.2, "#184e56");
            oval(ctx, 12 - step, 18 - Math.max(0, -step), 1.9, 1.2, "#184e56");

            // thân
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
            const sway = 0.5 * Math.sin(t * 2.5);
            line(ctx, [9, top + 0.1, 9 + sway * 0.4, top - 2.4], "#468034", 0.7);
            leaf(ctx, 9 + sway * 0.4, top - 2.2, 4.8 + sway, top - 4);
            leaf(ctx, 9 + sway * 0.4, top - 2.2, 12.8 + sway, top - 3.6);

            // mặt
            const look = moving ? root.dir * 0.8 : 0;
            const eyeY = top + 6.4;
            for (const ex of [6 + look, 12 + look]) {
                if (mood === "sleep" || root.blink < 0)
                    line(ctx, [ex - 1, eyeY, ex + 1, eyeY], "#14222e", 0.55);
                else if (mood === "love")
                    line(ctx, [ex - 1, eyeY + 0.4, ex, eyeY - 0.7, ex + 1, eyeY + 0.4], "#14222e", 0.55);
                else {
                    const up = mood === "think" ? -0.6 : 0;
                    oval(ctx, ex, eyeY + up, 1.05, 1.45, "#14222e");
                    oval(ctx, ex + 0.35, eyeY + up - 0.55, 0.42, 0.42, "#ffffff");
                }
            }
            oval(ctx, 3.9 + look, eyeY + 2, 1.15, 0.65, "#ff8fa3");
            oval(ctx, 14.1 + look, eyeY + 2, 1.15, 0.65, "#ff8fa3");

            const mx = 9 + look, my = eyeY + 2;
            if (air)
                oval(ctx, mx, my + 0.4, 0.8, 0.95, "#14222e");
            else {
                const open = mood === "love" || mood === "wave";
                ctx.beginPath();
                ctx.moveTo(mx - 1.2, my);
                ctx.quadraticCurveTo(mx, my + (open ? 2.6 : 1.2), mx + 1.2, my);
                ctx.strokeStyle = ctx.fillStyle = "#14222e";
                ctx.lineWidth = 0.45;
                if (open) {
                    ctx.closePath();
                    ctx.fill();
                }
                ctx.stroke();
            }

            // hiệu ứng theo tâm trạng, ở phía còn chỗ
            const rightSide = root.petX + root.petW * 2 < root.width;
            const sx = rightSide ? 21 : -3;
            if (mood === "wave") {
                const lift = Math.sin(t * 12);
                const hx = rightSide ? 18.6 : -0.6;
                oval(ctx, hx + lift * 0.4, top + 4 + lift, 1.6, 1.6, "#54c9b8");
                ctx.lineWidth = 0.6;
                ctx.strokeStyle = "#184e56";
                ctx.stroke();
            } else if (mood === "love") {
                heart(ctx, sx, top - 1 - (t * 4) % 3);
            } else if (mood === "sleep") {
                const d = (t * 1.5) % 3;
                const zx = sx - 1 + d, zy = top - d * 2;
                line(ctx, [zx, zy, zx + 2.4, zy, zx, zy + 2.6, zx + 2.4, zy + 2.6], "#96a0be", 0.6);
            } else if (mood === "think") {
                for (let i = 0; i < Math.floor(t * 3) % 4; i++)
                    oval(ctx, sx + (rightSide ? 1 : -1) * i * 2.6, top + 2 - i, 0.6 + i * 0.25, 0.6 + i * 0.25, "#ffffff");
            }
        }
    }

    // bánh
    Canvas {
        visible: root.snackOut
        x: root.snackX
        y: root.snackY
        width: 5 * root.pixel
        height: 3 * root.pixel
        antialiasing: true
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            ctx.scale(root.pixel, root.pixel);
            art.oval(ctx, 2.5, 1.7, 2.4, 1.2, "#aa6e32");
            art.oval(ctx, 2.5, 1.3, 2.4, 1.2, "#ffcf5c");
        }
    }

    Item {
        id: hit
        x: Math.round(root.petX)
        y: Math.round(root.petY - root.hop)
        width: root.petW
        height: root.petH

        DragHandler {
            id: drag
            target: null
            property point start
            onActiveChanged: {
                if (active) {
                    start = Qt.point(root.petX, root.petY);
                    root.menuOpen = false;
                    root.hop = 0;
                    root.hopSpeed = 0;
                    root.setMood("idle", 2);
                    root.speak("Oái!", 1);
                } else {
                    root.dropped();
                }
            }
            // theo toạ độ cảnh: vùng này di chuyển theo Mochi trong lúc kéo
            onActiveTranslationChanged: if (active) {
                root.petX = start.x + activeTranslation.x;
                root.petY = start.y + activeTranslation.y;
                root.clamp();
            }
        }
        TapHandler {
            acceptedButtons: Qt.LeftButton
            onTapped: {
                if (root.menuOpen)
                    root.menuOpen = false;
                else if (root.mood === "sleep")
                    root.toggleSleep();
                else {
                    root.jump();
                    root.pet();
                }
            }
        }
        TapHandler {
            acceptedButtons: Qt.RightButton
            onTapped: root.menuOpen = !root.menuOpen
        }
    }

    // lời thoại
    Rectangle {
        visible: root.sayLeft > 0 && !root.menuOpen
        x: Math.max(4, Math.min(root.width - width - 4, hit.x + hit.width / 2 - width / 2))
        y: hit.y - height - 6 >= 0 ? hit.y - height - 6 : hit.y + hit.height + 6
        width: label.implicitWidth + 22
        height: label.implicitHeight + 12
        radius: height / 2
        color: root.dark ? "#f02a2a2e" : "#f0ffffff"
        border.color: root.dark ? "#33ffffff" : "#22000000"

        Text {
            id: label
            anchors.centerIn: parent
            text: root.say
            color: root.dark ? "white" : "#1c1c1e"
            font.pixelSize: 13
        }
    }

    // menu chuột phải
    Rectangle {
        id: menu
        visible: root.menuOpen
        width: 150
        height: items.implicitHeight + 10
        x: Math.max(4, Math.min(root.width - width - 4,
                                hit.x + hit.width + 6 + width <= root.width ? hit.x + hit.width + 6 : hit.x - width - 6))
        y: Math.max(4, Math.min(root.height - height - 4, hit.y + hit.height - height))
        radius: 12
        color: root.dark ? "#f52a2a2e" : "#f5ffffff"
        border.color: root.dark ? "#33ffffff" : "#22000000"

        Column {
            id: items
            x: 5
            y: 5

            Repeater {
                model: [
                    { text: "Vẫy chào", run: () => root.wave() },
                    { text: "Cho ăn", run: () => root.feed() },
                    { text: "Suy nghĩ", run: () => root.think() },
                    { text: root.mood === "sleep" ? "Đánh thức" : "Đi ngủ", run: () => root.toggleSleep() },
                    { text: "Ẩn Mochi", run: () => root.hideRequested() }
                ]

                Rectangle {
                    id: row
                    required property var modelData
                    width: menu.width - 10
                    height: 28
                    radius: 8
                    color: over.hovered ? "#6a5cff" : "transparent"

                    Text {
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.text
                        color: over.hovered || root.dark ? "white" : "#1c1c1e"
                        font.pixelSize: 13
                    }
                    HoverHandler { id: over }
                    TapHandler {
                        onTapped: {
                            const run = row.modelData.run;
                            root.menuOpen = false;
                            run();
                        }
                    }
                }
            }
        }
    }

    // menu tự đóng nếu không chọn gì
    Timer {
        interval: 6000
        running: root.menuOpen
        onTriggered: root.menuOpen = false
    }
}
