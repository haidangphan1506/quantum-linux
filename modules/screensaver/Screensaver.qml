import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Mpris
import qs.services

// Màn hình chờ: sau Settings.screensaver.timeout giây không dùng máy, phủ mưa ký tự
// kiểu Matrix lên mọi màn hình. Chạm chuột/phím là tắt. Không bật khi có cửa sổ
// toàn màn hình hoặc trình duyệt/trình phát video đang phát. Thử: qs -c caelestia ipc call screensaver start
Scope {
    id: root

    property bool forced: false
    // Không tôn trọng idle-inhibit: Brave giữ nó cả khi chỉ mở một tab có âm thanh.
    // Thay vào đó: không bật khi có cửa sổ toàn màn hình (video, game).
    // Trình duyệt / trình phát video đang phát (MPRIS) cũng không bật; nhạc (Spotify…) thì vẫn bật.
    readonly property var videoApps: ["brave", "chrom", "firefox", "vivaldi", "opera", "edge", "zen", "librewolf",
                                      "mpv", "vlc", "celluloid", "totem", "showtime", "haruna", "smplayer", "kodi", "jellyfin"]
    readonly property bool videoPlaying: Mpris.players.values.some(p => {
        if (!p.isPlaying) return false;
        const id = ((p.desktopEntry || "") + " " + (p.identity || "") + " " + (p.dbusName || "")).toLowerCase();
        return videoApps.some(v => id.includes(v));
    })
    readonly property bool active: forced || (Settings.screensaver.enabled && root.isIdle
                                              && !(Wm.active?.fullscreen ?? false) && !videoPlaying)

    function stop(): void {
        forced = false;
    }

    // La inactividad la detecta un proceso aparte (quantum-helper idle; respaldo en
    // tools/idle/shell.qml porque IdleMonitor revienta Quickshell al destruirse). Aquí solo se arranca.
    property bool isIdle: false
    onIsIdleChanged: Shell.away = isIdle
    // suelto (no como Process hijo): sobrevive a las recargas; el script evita duplicados
    Component.onCompleted: Quickshell.execDetached([Quickshell.shellDir + "/scripts/idle-watch.sh"])

    IpcHandler {
        target: "screensaver"
        function start(): void { root.forced = true; }
        function stop(): void { root.stop(); }
        function toggle(): void { root.forced = !root.forced; }
        function idle(on: bool): void { root.isIdle = on; }
        function status(): string {
            return `timeout=${Settings.screensaver.timeout}s idle=${root.isIdle} video=${root.videoPlaying} fullscreen=${Wm.active?.fullscreen ?? false} active=${root.active} players=`
                + Mpris.players.values.map(p => `${p.identity}:${p.isPlaying ? "playing" : "stopped"}`).join(",");
        }
    }

    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property ShellScreen modelData

            screen: modelData
            property real reveal: 0            // 0→1: zoom vào ma trận lúc thoát
            property bool exiting: false
            visible: root.active || exiting || fade.opacity > 0.001
            color: "transparent"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quantum-screensaver"
            WlrLayershell.keyboardFocus: root.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore

            Item {
                id: fade
                anchors.fill: parent
                opacity: (root.active || win.exiting) ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: root.active ? 1400 : 220
                        easing.type: root.active ? Easing.InOutQuad : Easing.OutQuad
                    }
                }

                // Bảng 64 ký tự (8x8) vẽ một lần rồi đưa vào shader
                Grid {
                    id: atlasItem
                    visible: false
                    columns: 8
                    Repeater {
                        // đúng 64 ký tự (lưới 8x8): chữ Latin, chữ số và vài ký hiệu — không dùng katakana
                        model: Array.from("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789#@*")
                        Item {
                            required property string modelData
                            width: 72
                            height: 96
                            Text {
                                anchors.centerIn: parent
                                text: parent.modelData
                                color: "white"
                                font.family: "Noto Sans Mono"
                                font.weight: Font.DemiBold
                                font.pixelSize: 50
                            }
                        }
                    }
                }
                ShaderEffectSource {
                    id: atlas
                    sourceItem: atlasItem
                    hideSource: true
                    live: false
                    smooth: true
                    mipmap: true
                }

                ShaderEffect {
                    id: rain
                    anchors.fill: parent
                    property real time: 0
                    property size res: Qt.size(width, height)
                    property real cscale: Math.max(0.8, height / 1200)
                    property real reveal: win.reveal
                    property variant atlas: atlas
                    fragmentShader: Quickshell.shellDir + "/shaders/matrix.v2.frag.qsb"
                }
                // 30 hình/giây là đủ cho mưa ký tự; FrameAnimation chạy theo tần số màn hình, tốn GPU
                Timer {
                    running: win.visible
                    interval: 33; repeat: true
                    onTriggered: rain.time += interval / 1000
                }

                // ẩn con trỏ; di chuột/nhấn để tắt (khi bật bằng tay)
                MouseArea {
                    id: catcher
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.BlankCursor
                    property point last: Qt.point(-1, -1)
                    onPositionChanged: e => {
                        if (last.x >= 0 && (Math.abs(e.x - last.x) > 4 || Math.abs(e.y - last.y) > 4)) root.stop();
                        last = Qt.point(e.x, e.y);
                    }
                    onPressed: root.stop()
                }
                focus: true
                Keys.onPressed: root.stop()
            }

            onVisibleChanged: {
                if (!visible) catcher.last = Qt.point(-1, -1);
                // atlas es live:false y Qt libera su textura al ocultar la ventana: sin esto
                // las siguientes veces se ven rayas sin caracteres (solo la 1.ª vez salía bien).
                else atlas.scheduleUpdate();
            }

            // Đang thoát: cho chuột/phím xuyên qua cửa sổ xuống màn hình chính
            mask: root.active ? null : emptyMask
            Region { id: emptyMask }

            NumberAnimation {
                id: revealAnim
                target: win
                property: "reveal"
                from: 0; to: 1
                duration: 1400
                easing.type: Easing.InOutSine
                onFinished: win.exiting = false   // giữ reveal = 1 (trong suốt hẳn) đến lần bật sau, tránh chớp lại ma trận
            }

            // Mỗi lần bật bắt đầu từ cùng một thời điểm: xem trước và lúc chờ thật luôn giống nhau
            // (không reset nếu đang mờ dần, để tránh giật hình).
            Connections {
                target: root
                function onActiveChanged() {
                    if (root.active) {
                        revealAnim.stop();
                        win.exiting = false;
                        win.reveal = 0;
                        if (fade.opacity < 0.01) rain.time = 0;
                    } else if (win.visible && fade.opacity > 0.3) {
                        // thoát: zoom vào ma trận rồi mờ dần để vào màn hình chính
                        win.exiting = true;
                        revealAnim.restart();
                    }
                }
            }
        }
    }
}
