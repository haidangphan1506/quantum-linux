import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components

// Indicador de volumen y brillo al cambiarlos, estilo HUD de macOS: una píldora oscura
// con el ícono a la izquierda y una barra segmentada (vacías y llenas), sin texto.
// Sube desde abajo con rebote y el ícono «salta» con cada cambio.
PanelWindow {
    id: win

    property string kind: "volume"
    property bool shown: false
    property real progress: 0
    // Al iniciar, Pipewire informa el volumen actual: no mostrar el OSD por eso.
    property bool armed: false

    // demo >= 0: valor de mentira para videos (qs ipc call osd demo volume 0.6)
    property real demo: -1
    readonly property real value: demo >= 0 ? demo : kind === "volume" ? (Audio.muted ? 0 : Audio.volume) : Brightness.value
    readonly property string glyph: kind === "volume" ? Audio.icon
        : value < 0.34 ? "brightness_5" : value < 0.67 ? "brightness_6" : "brightness_7"
    readonly property int segments: 16

    visible: shown || progress > 0.001
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-osd"
    exclusionMode: ExclusionMode.Ignore
    anchors { bottom: true }
    margins { bottom: 84 }
    implicitWidth: 300
    implicitHeight: 110
    color: "transparent"
    mask: Region {}

    function show(k: string): void {
        if (!armed)
            return;
        kind = k;
        shown = true;
        bump.restart();
        hideTimer.restart();
    }

    onShownChanged: {
        anim.to = shown ? 1 : 0;
        anim.duration = shown ? 460 : 220;
        anim.easing.type = shown ? Easing.OutBack : Easing.InCubic;
        anim.restart();
    }
    NumberAnimation { id: anim; target: win; property: "progress"; easing.overshoot: 1.6 }

    Timer { interval: 2500; running: true; onTriggered: win.armed = true }
    Timer { id: hideTimer; interval: 1600; onTriggered: win.shown = false }
    onProgressChanged: if (progress < 0.001 && !shown) demo = -1

    Connections { target: Audio; function onChanged() { win.show("volume"); if (Settings.sounds.volumeFeedback) Sounds.play("volume"); } }
    Connections { target: Brightness; function onChanged() { win.show("brightness"); } }

    // Para probar: qs ipc call osd test volume|brightness
    IpcHandler {
        target: "osd"
        function test(k: string): void { win.armed = true; win.show(k); }
        function demo(k: string, v: real): void { win.armed = true; win.demo = v; win.show(k); }
    }

    Card {
        id: pill
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        width: 300
        height: 64
        radius: height / 2
        // vidrio líquido: relleno translúcido con un brillo suave que cae desde arriba
        color: Theme.dark ? Qt.rgba(0.12, 0.12, 0.14, 0.42) : Qt.rgba(1, 1, 1, 0.38)
        border.color: Theme.dark ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(0, 0, 0, 0.08)
        opacity: Math.min(1, win.progress * 1.5)
        scale: 0.8 + 0.2 * win.progress
        transform: Translate { y: (1 - win.progress) * 36 }

        readonly property color ink: Theme.dark ? "white" : "#1c1c1e"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 11
            anchors.rightMargin: 22
            spacing: 14

            // ícono dentro de una «gota» de vidrio, con el mismo «salto» al cambiar
            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 42
                implicitHeight: 42
                radius: 21
                color: Theme.glassTile
                Glass {}
                Icon {
                    id: ic
                    anchors.centerIn: parent
                    text: win.glyph
                    size: 24
                    fill: 1
                    color: pill.ink
                    SequentialAnimation {
                        id: bump
                        NumberAnimation { target: ic; property: "scale"; to: 1.2; duration: 90; easing.type: Easing.OutQuad }
                        NumberAnimation { target: ic; property: "scale"; to: 1; duration: 260; easing.type: Easing.OutBack; easing.overshoot: 2 }
                    }
                }
            }

            // barra segmentada: llenas con un brillo de vidrio, vacías translúcidas
            RowLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 3

                Repeater {
                    model: win.segments
                    Rectangle {
                        required property int index
                        Layout.fillWidth: true
                        implicitHeight: 7
                        radius: 3.5
                        color: win.value * win.segments > index + 0.5 ? pill.ink
                            : (Theme.dark ? Qt.rgba(1, 1, 1, 0.2) : Qt.rgba(0, 0, 0, 0.14))
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                }
            }
        }
    }
}
