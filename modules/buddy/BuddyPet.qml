import QtQuick
import "sprites.js" as Sprites

// Mochi: hình vẽ, hành vi và thao tác chuột. Chỉ dùng QtQuick (cửa sổ nổi nằm ở
// Buddy.qml) nên chạy thử được ngoài Quickshell.
Item {
    id: root

    property int pixel: 5           // cạnh một điểm ảnh của sprite
    property bool running: true
    property bool dark: true

    // Góc trên trái của thân (18 × 19 điểm ảnh, tính cả mầm lá và chân).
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
        interval: 50
        repeat: true
        running: root.running && root.visible
        onTriggered: {
            root.step(0.05);
            art.refresh();
        }
    }

    Canvas {
        id: art

        // chừa lề quanh thân cho tim, «zzz», chấm suy nghĩ
        readonly property int padX: 11
        readonly property int padY: 10
        property string frame: ""

        x: Math.round(root.petX) - padX * root.pixel
        y: Math.round(root.petY - root.hop) - padY * root.pixel
        width: (18 + 2 * padX) * root.pixel
        height: (19 + padY) * root.pixel

        readonly property bool moving: root.mood === "walk" && !root.held
        readonly property int beat: Math.floor(root.clock * (moving ? 7 : 1.6)) % 2

        // chỉ vẽ lại khi hình thật sự đổi
        function refresh() {
            const tick = ["wave", "love", "sleep", "think"].includes(root.mood) ? Math.floor(root.clock * 6) : 0;
            const next = [root.mood, root.dir, beat, root.blink < 0, root.hop > 0, root.held,
                          Math.floor(root.clock * 2) % 2, tick, root.petX + root.petW * 2 < root.width].join();
            if (next !== frame) {
                frame = next;
                requestPaint();
            }
        }

        function blit(ctx, sprite, col, row, flip) {
            const s = root.pixel;
            for (let y = 0; y < sprite.length; y++) {
                const line = sprite[y];
                for (let x = 0; x < line.length; x++) {
                    const ch = line[flip ? line.length - 1 - x : x];
                    if (ch === ".")
                        continue;
                    ctx.fillStyle = Sprites.palette[ch];
                    ctx.fillRect((col + x) * s, (row + y) * s, s, s);
                }
            }
        }

        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const mood = root.mood;
            const air = root.hop > 0 || root.held;
            const squash = !air && (mood === "sleep" || (!moving && beat === 1));
            const body = squash ? Sprites.squash : Sprites.body;
            const flip = root.dir < 0;
            const left = padX;
            const feetTop = padY + 17;
            const top = feetTop - body.length;

            blit(ctx, moving && !air ? Sprites.feet[beat ? "step1" : "step2"] : Sprites.feet.stand, left, feetTop, flip);
            blit(ctx, body, left, top);
            blit(ctx, Sprites.sprout[Math.floor(root.clock * 2) % 2], left + 6, top - 4);

            const look = mood === "walk" ? root.dir : 0;
            const eyes = mood === "sleep" || root.blink < 0 ? Sprites.eyes.blink
                       : mood === "love" ? Sprites.eyes.happy
                       : mood === "think" ? Sprites.eyes.up : Sprites.eyes.open;
            const eyeY = top + 5;
            blit(ctx, eyes, left + 5 + look, eyeY);
            blit(ctx, eyes, left + 11 + look, eyeY);
            blit(ctx, ["pp"], left + 3 + look, eyeY + 3);
            blit(ctx, ["pp"], left + 13 + look, eyeY + 3);
            const mouth = mood === "love" || mood === "wave" ? ["eeee", ".pp."] : air ? [".ee.", ".ee."] : [".ee."];
            blit(ctx, mouth, left + 7 + look, eyeY + 3);

            const rightSide = root.petX + root.petW * 2 < root.width;
            const side = rightSide ? left + 18 : left - 8;
            if (mood === "wave")
                blit(ctx, Sprites.hand, rightSide ? left + 16 : left - 2,
                     top + 3 - (Math.floor(root.clock * 6) % 2) * 2);
            else if (mood === "love")
                blit(ctx, Sprites.heart, side, top - 3 - Math.floor(root.clock * 3) % 3);
            else if (mood === "sleep") {
                const drift = Math.floor(root.clock * 2) % 4;
                blit(ctx, Sprites.zed, side + drift, top - drift * 2);
            } else if (mood === "think") {
                for (let i = 0; i < Math.floor(root.clock * 3) % 4; i++)
                    blit(ctx, Sprites.dot, side + i * 3, top + 1 - i);
            }
        }
    }

    Canvas {
        visible: root.snackOut
        x: root.snackX
        y: root.snackY
        width: 5 * root.pixel
        height: 3 * root.pixel
        onPaint: art.blit(getContext("2d"), Sprites.snack, 0, 0)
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
