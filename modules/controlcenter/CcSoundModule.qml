import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import qs.services
import qs.components

// Volumen con elección rápida de la salida (como «Sonido» en el Centro de control de
// macOS): la flecha despliega altavoces y auriculares; un clic cambia la salida.
CcModule {
    id: sm

    property bool expanded: false
    // dispositivos de salida de verdad (no las apps que suenan)
    readonly property var outputs: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream)

    function nodeName(n: var): string { return n?.description || n?.nickname || n?.name || "?"; }
    function nodeIcon(n: var): string {
        const s = ((n?.name ?? "") + " " + (n?.description ?? "")).toLowerCase();
        return /headphone|headset|earbud|airpods|buds|auricular/.test(s) ? "headphones"
             : /bluez|bluetooth/.test(s) ? "bluetooth"
             : /hdmi|displayport/.test(s) ? "tv" : "speaker";
    }

    implicitWidth: 340
    implicitHeight: col.implicitHeight + 24

    ColumnLayout {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 12; leftMargin: 18; rightMargin: 18 }
        spacing: 6

        // título y salida actual: clic para desplegar
        Item {
            Layout.fillWidth: true
            implicitHeight: head.implicitHeight
            RowLayout {
                id: head
                anchors.fill: parent
                spacing: 6
                Txt { text: I18n.t("Volumen"); font.weight: Font.DemiBold }
                Txt {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignRight
                    text: Audio.sink ? sm.nodeName(Audio.sink) : ""
                    color: Theme.fgMuted
                    font.pixelSize: Theme.textSmall
                    elide: Text.ElideRight
                }
                Icon {
                    visible: sm.outputs.length > 0
                    text: sm.expanded ? "expand_less" : "chevron_right"
                    size: 18
                    color: Theme.fgMuted
                }
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -4
                cursorShape: Qt.PointingHandCursor
                onClicked: sm.expanded = !sm.expanded && sm.outputs.length > 0
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10
            Icon {
                text: Audio.muted ? "volume_off" : "volume_down"
                size: 18
                color: Theme.fgMuted
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Audio.toggleMute() }
            }
            CcSlim {
                Layout.fillWidth: true
                value: Audio.muted ? 0 : Audio.volume
                onMoved: v => Audio.setVolume(v)
            }
            Icon { text: "volume_up"; size: 20; color: Theme.fgMuted }
        }

        ColumnLayout {
            visible: sm.expanded
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 2
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.alpha(Theme.fg, 0.1); Layout.bottomMargin: 2 }
            Repeater {
                model: sm.expanded ? sm.outputs : []
                Rectangle {
                    id: dev
                    required property var modelData
                    readonly property bool on: Audio.sink === modelData
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: 8
                    color: area.containsMouse ? Theme.alpha(Theme.fg, 0.08) : "transparent"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 4
                        anchors.rightMargin: 6
                        spacing: 8
                        Rectangle {
                            implicitWidth: 26; implicitHeight: 26; radius: 13
                            color: dev.on ? Theme.accent : Theme.alpha(Theme.fg, 0.1)
                            Icon { anchors.centerIn: parent; text: sm.nodeIcon(dev.modelData); size: 16; color: dev.on ? "white" : Theme.fg }
                        }
                        Txt { Layout.fillWidth: true; text: sm.nodeName(dev.modelData); elide: Text.ElideRight; font.weight: dev.on ? Font.DemiBold : Font.Normal }
                        Icon { visible: dev.on; text: "check"; size: 16; color: Theme.fg }
                    }
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Pipewire.preferredDefaultAudioSink = dev.modelData
                    }
                }
            }
            Txt {
                text: I18n.t("Ajustes de sonido…")
                color: Theme.fg
                opacity: 0.75
                font.pixelSize: Theme.textSmall
                Layout.topMargin: 4
                Layout.leftMargin: 4
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Shell.personalizePage("sounds") }
            }
        }
    }
}
