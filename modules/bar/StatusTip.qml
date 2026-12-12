import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// Tooltip de los íconos de estado de la barra (red, Bluetooth, volumen): al pasar el mouse
// muestra el detalle (red o dispositivo conectado, salida de audio). Va anclado al ícono
// y aparece tras un breve retardo para no abrirse al cruzar la barra.
PopupWindow {
    id: root

    required property Item target
    // se muestra mientras esto sea true (el mouse sobre el ícono)
    property bool wanted: false
    property string title: ""
    // filas: [{ icon: "nombre de Material Symbols", text: "texto" }]
    property var lines: []

    visible: false
    anchor.item: target
    // si el ícono está junto al borde de la pantalla, el popover se desliza hacia dentro
    anchor.adjustment: PopupAdjustment.SlideX
    anchor.rect.x: (target.width - implicitWidth) / 2
    anchor.rect.y: target.height + 8
    implicitWidth: 240
    implicitHeight: col.implicitHeight + 24
    color: "transparent"

    onWantedChanged: {
        if (wanted)
            delay.restart();
        else {
            delay.stop();
            visible = false;
        }
    }

    Timer {
        id: delay
        interval: 350
        onTriggered: root.visible = root.wanted && root.target.visible
    }

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: Theme.popover
        Glass {}
        border.width: 1
        border.color: Theme.popoverBorder

        ColumnLayout {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 6

            Txt {
                Layout.fillWidth: true
                text: root.title
                font.pixelSize: 13
                font.weight: Font.Bold
            }
            Repeater {
                model: root.lines
                RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 8
                    Icon { text: modelData.icon; size: 16; color: Theme.fgMuted }
                    Txt {
                        Layout.fillWidth: true
                        text: modelData.text
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}
