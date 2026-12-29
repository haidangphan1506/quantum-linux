import QtQuick
import "draw.js" as Draw

// Linh vật desktop (Mochi và bạn bè): hành vi và thao tác chuột. Chỉ dùng QtQuick (cửa sổ nổi nằm ở
// Buddy.qml) nên chạy thử được ngoài Quickshell.
Item {
    id: root

    property int pixel: 5           // cỡ: số px cho mỗi đơn vị vẽ
    property bool running: true
    property bool dark: true

    // Nhân vật đang chọn và dữ liệu hệ thống cho hành vi riêng (-1 = không biết).
    property string character: "mochi"
    readonly property string petName: Draw.info(character).name
    property real load: 0           // Đốm: CPU 0..1
    property int weather: -1        // Mây: mã WMO
    property bool night: false
    property real battery: -1       // Bít: 0..1
    property bool charging: false
    property int notifs: 0
    property int updates: 0
    // Trợ lý giọng nói đang làm gì (idle | listening | thinking | speaking) và độ to 0..1
    property string assistant: "idle"
    property real voice: 0
    property real cursorX: -1       // Mướp: con trỏ, theo toạ độ của Item này
    property real cursorY: -1
    property real waterEvery: 45 * 60   // Nấm: giây giữa hai lần nhắc
    property real eyesEvery: 20 * 60
    property double waterAt: 0
    property double eyesAt: 0

    // Góc trên trái của thân (18 × 19 đơn vị, tính cả mầm lá và chân).
    property real petX: 0
    property real petY: 0
    readonly property int petW: 18 * pixel
    readonly property int petH: 19 * pixel

    // idle | walk | wave | love | think | sleep | listen | talk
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
    property bool choosing: false   // menu đang ở trang chọn nhân vật
    // Đi dạo quanh 4 viền màn hình (bò cả lên tường và trần): tắt thì chỉ đi ngang như cũ.
    property bool roam: true
    property bool crawling: false   // đang bò dọc viền
    property real crawlLeft: 0      // quãng còn phải bò (px)
    property int crawlDir: 1        // 1 = theo chiều kim đồng hồ
    property real angle: 0          // góc xoay thân, chân luôn bám vào viền đang đứng
    property real speed: 70         // px/giây
    property bool hasTarget: false  // đang đi tới (targetX, targetY)
    property real targetX: 0
    property real targetY: 0
    readonly property bool held: drag.active
    // nhảy thì bật ra xa viền đang bám (hướng «lên» của thân đã xoay)
    readonly property real hopX: hop * Math.sin(angle * Math.PI / 180)
    readonly property real hopY: -hop * Math.cos(angle * Math.PI / 180)

    // Vùng nhận chuột: cửa sổ dùng làm mask, phần còn lại click xuyên qua.
    readonly property alias hitArea: hit
    readonly property alias menuArea: menu

    signal dropped()        // vừa được kéo thả tới chỗ mới
    signal hideRequested()
    signal chatRequested()
    signal characterChosen(string id)
    signal roamToggled()
    signal settled()        // tự đi tới chỗ mới và dừng lại

    function speak(text, seconds) {
        say = text;
        sayLeft = seconds || 2;
    }

    function setMood(name, seconds) {
        if (name !== "walk" && mood === "walk" && (hasTarget || crawling)) {
            hasTarget = false;
            crawling = false;
            settled();
        }
        mood = name;
        moodLeft = seconds;
    }

    function hello() { return Draw.info(character).hello; }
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
        // đang bám tường/trần thì Mochi sẽ rơi xuống sàn ăn, bánh cũng rơi gần sàn
        snackY = Math.max(0, (roam ? spanH() : petY) - 40);
        snackOut = true;
        crawling = false;
        hasTarget = false;
        setMood("idle", 1);
        speak("Ôi, bánh!");
    }

    // đi tới một điểm (góc trên trái của thân), tối đa `seconds` giây
    function walkTo(x, y, seconds) {
        targetX = Math.max(0, Math.min(width - petW, x));
        targetY = Math.max(0, Math.min(height - petH, y));
        const dx = targetX - petX;
        if (Math.abs(dx) > 1)
            dir = dx > 0 ? 1 : -1;
        hasTarget = true;
        setMood("walk", seconds || Math.hypot(dx, targetY - petY) / speed + 1);
    }

    // Viền màn hình như một vòng: s chạy theo chiều kim đồng hồ từ góc trên trái
    // (trần → tường phải → sàn → tường trái). spanW/spanH: khoảng đi được của góc trên trái thân.
    function spanW() { return Math.max(0, width - petW); }
    function spanH() { return Math.max(0, height - petH); }
    function perimeter() { return 2 * (spanW() + spanH()); }

    function pointAt(p) {
        const w = spanW(), h = spanH(), len = perimeter();
        p = ((p % len) + len) % len;
        if (p < w) return Qt.point(p, 0);
        if (p < w + h) return Qt.point(w, p - w);
        if (p < 2 * w + h) return Qt.point(w - (p - w - h), h);
        return Qt.point(0, h - (p - 2 * w - h));
    }

    // vị trí trên vòng của điểm gần nhất trên viền
    function perimeterOf(x, y) {
        const w = spanW(), h = spanH();
        x = Math.max(0, Math.min(w, x));
        y = Math.max(0, Math.min(h, y));
        const d = [y, w - x, h - y, x];  // trần, phải, sàn, trái
        const m = Math.min(...d);
        if (m === d[2]) return w + h + (w - x);
        if (m === d[0]) return x;
        if (m === d[1]) return w + y;
        return 2 * w + h + (h - y);
    }

    function onEdge() {
        return petY <= 0.5 || petY >= spanH() - 0.5 || petX <= 0.5 || petX >= spanW() - 0.5;
    }

    // góc để chân hướng ra viền gần nhất: sàn 0, tường phải -90, trần 180, tường trái 90
    function edgeAngle() {
        if (!roam || held || !onEdge())
            return 0;
        const w = spanW(), h = spanH();
        const d = [h - petY, w - petX, petY, petX];
        const m = Math.min(...d);
        return m === d[0] ? 0 : m === d[1] ? -90 : m === d[2] ? 180 : 90;
    }

    // bò dọc viền một đoạn `dist` px theo chiều `way` (1 = kim đồng hồ)
    function crawl(dist, way) {
        hasTarget = false;
        crawlDir = way;
        crawlLeft = dist;
        crawling = dist > 1;
        if (crawling)
            setMood("walk", dist / speed + 2);
    }

    // bò tới điểm trên viền gần (x, y) nhất, theo đường ngắn hơn
    function crawlTowards(x, y) {
        const len = perimeter();
        let d = perimeterOf(x, y) - perimeterOf(petX, petY);
        d = ((d % len) + len) % len;
        if (d <= len / 2)
            crawl(d, 1);
        else
            crawl(len - d, -1);
    }

    // đang ở giữa màn hình thì đi thẳng ra viền gần nhất
    function goToEdge() {
        const p = pointAt(perimeterOf(petX, petY));
        walkTo(p.x, p.y);
    }

    function roamSomewhere() {
        if (!onEdge())
            goToEdge();
        else
            crawl(150 + Math.random() * 450, Math.random() < 0.5 ? -1 : 1);
    }

    function clamp() {
        if (width <= 0 || height <= 0)
            return;
        petX = Math.max(0, Math.min(width - petW, petX));
        petY = Math.max(0, Math.min(height - petH, petY));
    }

    onMenuOpenChanged: if (!menuOpen) choosing = false

    onCharacterChanged: {
        snackOut = false;
        setMood("idle", 2);
        resetReminders();
        speak(Draw.info(character).hello, 3);
        warnBattery();
    }

    onBatteryChanged: warnBattery()
    onChargingChanged: {
        if (character !== "bit")
            return;
        if (charging)
            speak("Đang sạc, ngon lành!");
        else
            warnBattery();
    }
    property bool batteryWarned: false
    function warnBattery() {
        const low = battery >= 0 && battery <= 0.2 && !charging;
        if (low && !batteryWarned && character === "bit")
            speak("Pin còn " + Math.round(battery * 100) + "%, cắm sạc đi!", 5);
        batteryWarned = low && character === "bit";
    }

    property int lastNotifs: 0
    onNotifsChanged: {
        if (character === "bit" && notifs > lastNotifs)
            speak("Bạn có " + notifs + " thông báo", 3);
        lastNotifs = notifs;
    }
    onUpdatesChanged: if (character === "bit" && updates > 0)
        speak("Có " + updates + " bản cập nhật", 4)

    property bool overheated: false
    onLoadChanged: {
        if (load > 0.8 && !overheated && character === "dom")
            speak("Nóng quá! CPU " + Math.round(load * 100) + "%", 3);
        overheated = load > (overheated ? 0.6 : 0.8);
    }

    // câu trả lời khi chọn «Tình trạng» trong menu
    function report() {
        if (character === "bit")
            speak((battery < 0 ? "Không có pin" : "Pin " + Math.round(battery * 100) + "%")
                  + " · " + notifs + " thông báo · " + updates + " cập nhật", 5);
        else if (character === "dom")
            speak("CPU đang dùng " + Math.round(load * 100) + "%", 4);
        else if (character === "may")
            speak(weather < 0 ? "Mình chưa lấy được thời tiết" : weatherText(), 4);
    }

    function weatherText() {
        const c = weather;
        return c >= 95 ? "Đang có dông, cẩn thận nhé" : (c >= 71 && c <= 77) || c === 85 || c === 86 ? "Trời có tuyết"
             : c >= 51 ? "Trời mưa, nhớ mang ô" : c >= 45 ? "Trời có sương mù" : c === 3 ? "Trời nhiều mây"
             : "Trời quang, đẹp quá";
    }

    function resetReminders() {
        waterAt = Date.now() + waterEvery * 1000;
        eyesAt = Date.now() + eyesEvery * 1000;
    }

    function remind() {
        const now = Date.now();
        let text = "";
        if (now >= waterAt) {
            text = "Uống nước đi nào!";
            waterAt = now + waterEvery * 1000;
        }
        if (now >= eyesAt) {
            text = "Nghỉ mắt 20 giây, nhìn ra xa nhé";
            eyesAt = now + eyesEvery * 1000;
        }
        if (text) {
            setMood("wave", 4);
            speak(text, 12);
            jump();
        }
    }

    Component.onCompleted: resetReminders()

    onWidthChanged: clamp()
    onHeightChanged: clamp()

    // Tự chọn việc tiếp theo khi không ai nhờ gì.
    function wander() {
        const roll = Math.random();
        const gap = cursorX - (petX + petW / 2);
        const gapY = cursorY - (petY + petH / 2);
        const far = roam ? Math.hypot(gap, gapY) > petW * 2.5 : Math.abs(gap) > petW * 1.5;
        if (character === "muop" && mood === "idle" && cursorX >= 0 && far && roll < 0.5) {
            // dừng cách con trỏ một chút, không đứng đè lên nó
            if (roam) {
                if (onEdge())
                    crawlTowards(cursorX - petW / 2, cursorY - petH / 2);
                else
                    goToEdge();
            } else {
                dir = gap > 0 ? 1 : -1;
                setMood("walk", Math.min(3, Math.abs(gap) / 90));
            }
        } else if (mood !== "idle" || roll < 0.45)
            setMood("idle", 2 + Math.random() * 4);
        else if (roll < 0.75) {
            if (roam)
                roamSomewhere();
            else {
                dir = Math.random() < 0.5 ? -1 : 1;
                setMood("walk", 1 + Math.random() * 3);
            }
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

        // xoay dần cho chân bám vào viền mới (qua góc màn hình)
        const turn = ((edgeAngle() - angle + 540) % 360) - 180;
        angle += Math.sign(turn) * Math.min(Math.abs(turn), 360 * dt);
        turning = Math.abs(turn) > 0.5;

        if (held || menuOpen)
            return;
        // đang nói chuyện: đứng yên tại chỗ, vẻ mặt theo trợ lý
        if (assistant !== "idle") {
            setMood(assistant === "listening" ? "listen" : assistant === "thinking" ? "think" : "talk", 0.3);
            return;
        }
        if (character === "nam")
            remind();
        moodLeft -= dt;

        const falling = snackOut && roam && petY < spanH() - 0.5;
        if (falling) {
            petY = Math.min(spanH(), petY + 420 * dt);
            setMood("idle", 1);
        }
        if (snackOut) {
            const floor = (roam ? spanH() : petY) + petH - 3 * pixel;
            snackY = Math.min(floor, snackY + 160 * dt);
            const gap = snackX + 2.5 * pixel - (petX + petW / 2);
            if (falling) {
            } else if (Math.abs(gap) > 7 * pixel) {
                hasTarget = false;
                dir = gap > 0 ? 1 : -1;
                setMood("walk", 0.2);
            } else if (snackY >= floor - 4 * pixel) {
                snackOut = false;
                setMood("love", 2);
                speak("Ngon quá!");
            }
        }

        if (mood === "walk" && crawling) {
            const len = perimeter();
            const move = Math.min(speed * dt, crawlLeft);
            const p = pointAt(perimeterOf(petX, petY) + crawlDir * move);
            petX = p.x;
            petY = p.y;
            crawlLeft -= move;
            dir = -crawlDir;    // quay mặt theo chiều bò (xem toạ độ của thân đã xoay)
            if (crawlLeft <= 0 || len <= 0)
                setMood("idle", 1.5 + Math.random() * 3);
        } else if (mood === "walk" && hasTarget) {
            const dx = targetX - petX, dy = targetY - petY;
            const d = Math.hypot(dx, dy), move = speed * dt;
            if (d <= move) {
                petX = targetX;
                petY = targetY;
                setMood("idle", 1.5 + Math.random() * 3);
            } else {
                petX += dx / d * move;
                petY += dy / d * move;
                if (Math.abs(dx) > 2)
                    dir = dx > 0 ? 1 : -1;
            }
        } else if (mood === "walk") {
            petX += dir * speed * dt;
            if (petX < 0 || petX > width - petW) {
                clamp();
                dir = -dir;
            }
        }

        if (moodLeft <= 0)
            wander();
    }

    property bool turning: false    // đang xoay thân qua góc màn hình
    Timer {
        // đứng yên chỉ còn nhịp thở và chớp mắt: 12 hình/giây là đủ, ngủ thì 8; đang cử động mới vẽ 30
        readonly property bool still: !root.held && !root.turning && !root.snackOut && root.hop === 0 && root.hopSpeed === 0
        interval: still && root.mood === "sleep" ? 125 : still && root.mood === "idle" ? 83 : 33
        repeat: true
        running: root.running && root.visible
        onTriggered: {
            root.step(interval / 1000);
            art.requestPaint();
        }
    }

    // Vẽ bằng đường cong khử răng cưa; toạ độ tính theo đơn vị (nhân với `pixel`).
    Canvas {
        id: art

        // chừa lề quanh thân cho tim, «zzz», chấm suy nghĩ
        readonly property int padX: 11
        readonly property int padY: 10

        x: Math.round(root.petX + root.hopX) - padX * root.pixel
        y: Math.round(root.petY + root.hopY) - padY * root.pixel
        width: (18 + 2 * padX) * root.pixel
        height: (22 + padY) * root.pixel    // + chỗ cho mưa, quầng lửa
        antialiasing: true
        // xoay quanh tâm thân để bám tường và trần
        transform: Rotation {
            origin.x: (art.padX + 9) * root.pixel
            origin.y: (art.padY + 9.5) * root.pixel
            angle: root.angle
        }

        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            ctx.scale(root.pixel, root.pixel);
            ctx.translate(padX, padY);

            const mood = root.mood;
            const t = root.clock;
            const air = root.hop > 0 || root.held;
            const moving = mood === "walk" && !root.held;
            const step = moving && !air ? Math.sin(t * 14) : 0;
            // mắt Mướp nhìn theo con trỏ
            let gazeX = 0, gazeY = 0;
            if (root.character === "muop" && root.cursorX >= 0) {
                gazeX = Math.max(-1, Math.min(1, (root.cursorX - root.petX - root.petW / 2) / 200));
                gazeY = Math.max(-1, Math.min(1, (root.cursorY - root.petY - root.petH / 2) / 200));
            }

            Draw.paint(ctx, {
                character: root.character, mood: mood, t: t, air: air, step: step,
                // nhịp thở: thân hạ xuống và phình ngang một chút
                squash: air ? 0 : mood === "sleep" ? 1.6 + 0.4 * Math.sin(t * 2)
                        : moving ? 0.4 * Math.abs(step) : 0.5 + 0.5 * Math.sin(t * 3),
                blink: root.blink < 0, look: moving ? root.dir : 0, gazeX: gazeX, gazeY: gazeY,
                voice: root.voice,
                rightSide: root.petX + root.petW * 2 < root.width,
                load: root.load, weather: root.weather, night: root.night, battery: root.battery,
                charging: root.charging, notifs: root.notifs, updates: root.updates
            });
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
            Draw.oval(ctx, 2.5, 1.7, 2.4, 1.2, "#aa6e32");
            Draw.oval(ctx, 2.5, 1.3, 2.4, 1.2, "#ffcf5c");
        }
    }

    Item {
        id: hit
        x: Math.round(root.petX + root.hopX)
        y: Math.round(root.petY + root.hopY)
        width: root.petW
        height: root.petH

        DragHandler {
            id: drag
            target: null
            property point start
            onActiveChanged: {
                if (active) {
                    root.hasTarget = false;
                    start = Qt.point(root.petX, root.petY);
                    root.menuOpen = false;
                    root.hop = 0;
                    root.hopSpeed = 0;
                    root.setMood("idle", 2);
                    root.speak("Oái!", 1);
                } else {
                    root.dropped();
                    if (root.roam)
                        root.goToEdge();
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
        width: label.width + 22
        height: label.implicitHeight + 12
        radius: Math.min(height / 2, 16)
        color: root.dark ? "#f02a2a2e" : "#f0ffffff"
        border.color: root.dark ? "#33ffffff" : "#22000000"

        Text {
            textFormat: Text.PlainText
            id: label
            anchors.centerIn: parent
            text: root.say
            width: Math.min(implicitWidth, 260)
            wrapMode: Text.Wrap
            color: root.dark ? "white" : "#1c1c1e"
            font.pixelSize: 13
        }
    }

    // menu chuột phải
    Rectangle {
        id: menu
        visible: root.menuOpen
        width: 170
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
                model: {
                    if (root.choosing)
                        return Draw.characters.map(c => ({
                            text: (c.id === root.character ? "● " : "    ") + c.name,
                            run: () => root.characterChosen(c.id)
                        })).concat([{ text: "‹ Quay lại", stay: true, run: () => root.choosing = false }]);
                    const list = [
                        { text: "Trò chuyện", run: () => root.chatRequested() },
                        { text: "Vẫy chào", run: () => root.wave() },
                        { text: "Cho ăn", run: () => root.feed() },
                        { text: "Suy nghĩ", run: () => root.think() },
                        { text: root.mood === "sleep" ? "Đánh thức" : "Đi ngủ", run: () => root.toggleSleep() },
                        { text: (root.roam ? "✓ " : "    ") + "Đi dạo quanh viền", run: () => root.roamToggled() }
                    ];
                    if (["may", "dom", "bit"].includes(root.character))
                        list.unshift({ text: "Tình trạng", run: () => root.report() });
                    return list.concat([
                        { text: "Đổi nhân vật ›", stay: true, run: () => root.choosing = true },
                        { text: "Ẩn " + root.petName, run: () => root.hideRequested() }
                    ]);
                }

                Rectangle {
                    id: row
                    required property var modelData
                    width: menu.width - 10
                    height: 28
                    radius: 8
                    color: over.hovered ? "#6a5cff" : "transparent"

                    Text {
                        textFormat: Text.PlainText
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.text
                        color: over.hovered || root.dark ? "white" : "#1c1c1e"
                        font.pixelSize: 13
                    }
                    HoverHandler { id: over }
                    TapHandler {
                        onTapped: {
                            const item = row.modelData;
                            if (!item.stay)
                                root.menuOpen = false;
                            item.run();
                        }
                    }
                }
            }
        }
    }

    // menu tự đóng nếu không chọn gì
    Timer {
        interval: root.choosing ? 12000 : 6000
        running: root.menuOpen
        onTriggered: root.menuOpen = false
    }
}
