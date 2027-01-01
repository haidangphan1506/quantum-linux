import QtQuick
import QtQuick.Effects
import QtMultimedia
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.UPower
import qs.services
import qs.components

// Fondo de pantalla en cada monitor. Al cambiarlo, el nuevo se revela con un
// círculo que crece desde el centro, con un anillo de luz en el borde.
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: win

        required property ShellScreen modelData
        // «quantum:live» = fondo vivo (el átomo de Quantum animado); si no, una imagen
        readonly property bool live: Settings.appearance.wallpaper === "quantum:live"
        // video: debajo va su póster (sirve para la animación al cambiar) y encima el video
        readonly property bool video: !live && Wallpaper.isVideo(Settings.appearance.wallpaper)
        readonly property string source: !live ? Wallpaper.still(Settings.appearance.wallpaper) : ""
        // radio del círculo que revela el fondo nuevo
        property real radius: 0
        readonly property real maxRadius: Math.hypot(width, height) / 2 + 40
        property bool revealing: false
        // Los fondos con movimiento solo corren cuando se ven y no cuestan de más: se pausan con
        // el modo juego, la pantalla bloqueada, sin nadie delante (salvapantallas), con batería
        // o con la ventana activa a pantalla completa o maximizada.
        readonly property bool animate: !Shell.gameMode && !Shell.locked && !Shell.away && !UPower.onBattery
                                        && !(Wm.active?.fullscreen ?? false) && !(Wm.active?.maximized ?? false)

        screen: modelData
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "quantum-background"
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }
        color: Theme.surface

        Component.onCompleted: under.source = source
        onSourceChanged: {
            if (!under.source.toString() || Theme.animMult === 0)
                under.source = source;
            else
                over.source = source;
        }

        component Wall: Image {
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            sourceSize: Qt.size(win.width, win.height)
        }

        // el fondo actual
        Wall { id: under; visible: !win.live }

        // el fondo nuevo: se carga escondido y se muestra a través del círculo
        Wall {
            id: over
            visible: false
            onStatusChanged: {
                if (status === Image.Ready && source.toString() === win.source) {
                    win.radius = 0;
                    win.revealing = true;
                    reveal.restart();
                }
            }
        }
        NumberAnimation {
            id: reveal
            target: win
            property: "radius"
            to: win.maxRadius
            duration: Math.round(1100 * Math.max(0.5, Theme.animMult))
            easing.type: Easing.InOutCubic
            // al terminar, el nuevo pasa a ser el de abajo
            onFinished: under.source = over.source
        }
        Connections {
            target: under
            function onStatusChanged() {
                if (under.status === Image.Ready && under.source === over.source) {
                    win.revealing = false;
                    over.source = "";
                }
            }
        }

        Item {
            id: mask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle {
                x: parent.width / 2 - win.radius
                y: parent.height / 2 - win.radius
                width: win.radius * 2
                height: width
                radius: win.radius
                color: "white"
            }
        }
        MultiEffect {
            z: 2
            anchors.fill: parent
            visible: win.revealing && !win.live
            source: over
            maskEnabled: true
            maskSource: mask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 0.2
        }
        // anillo de luz con los colores de Quantum en el borde del círculo
        Rectangle {
            z: 2
            visible: win.revealing && !win.live && win.radius < win.maxRadius - 1
            x: win.width / 2 - win.radius
            y: win.height / 2 - win.radius
            width: win.radius * 2
            height: width
            radius: win.radius
            color: "transparent"
            border.width: 3
            border.color: Theme.alpha(Theme.brandCyan, 0.7 * (1 - win.radius / win.maxRadius))
        }

        // Fondo de video: en bucle, sin sonido; se pausa igual que el fondo vivo
        LazyLoader {
            active: win.video
            // MediaPlayer sin AudioOutput (y no Video): así no decodifica el audio ni abre un flujo en PipeWire
            VideoOutput {
                id: vid
                parent: win.contentItem
                anchors.fill: parent
                z: 1
                fillMode: VideoOutput.PreserveAspectCrop
                readonly property bool run: win.animate
                onRunChanged: run ? player.play() : player.pause()
                Component.onCompleted: if (run) player.play()
                MediaPlayer {
                    id: player
                    source: "file://" + Settings.appearance.wallpaper
                    loops: MediaPlayer.Infinite
                    videoOutput: vid
                }
                // aparece cuando ya hay imagen (antes se ve el póster)
                opacity: player.playbackState !== MediaPlayer.StoppedState && player.hasVideo ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 400 } }
            }
        }

        // Fondo vivo: se pausa igual que el video. No depende de «animaciones de ventanas»
        // (Theme.animations): tắt hiệu ứng cửa sổ không được làm đứng hình nền động.
        LazyLoader {
            active: win.live
            LiveWallpaper {
                parent: win.contentItem
                anchors.fill: parent
                running: win.animate
                // con una ventana en uso (un video, el editor…) nadie mira el fondo: la mitad de cuadros
                calm: !!Wm.active
            }
        }
    }
}
