import QtQuick
import qs.services
import qs.components
import "widgets.js" as Widgets

// Galería «Editar widgets» (como macOS): elegir qué widgets hay en el escritorio.
// Mientras está abierta, cada widget muestra su botón «−» (ver DesktopWidgets.qml).
Card {
    id: gallery

    signal toggled(string id, bool on)

    width: row.width + 32
    height: 172
    radius: 28
    color: Theme.alpha(Theme.surface, Theme.frosted ? 0.62 : 0.97)

    MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton }

    Txt { x: 20; y: 14; text: I18n.t("Editar widgets"); font.weight: Font.Bold; font.pixelSize: Theme.textLarge }
    MouseArea {
        anchors.right: parent.right
        anchors.rightMargin: 16
        y: 10
        width: done.implicitWidth + 28
        height: 30
        cursorShape: Qt.PointingHandCursor
        onClicked: Shell.widgetEdit = false
        Rectangle { anchors.fill: parent; radius: 15; color: Theme.macBlue }
        Txt { id: done; anchors.centerIn: parent; text: I18n.t("Listo"); color: "white"; font.weight: Font.DemiBold }
    }

    Row {
        id: row
        x: 16
        y: 52
        spacing: 10
        Repeater {
            model: Widgets.all
            MouseArea {
                id: tile
                required property var modelData
                readonly property bool added: (Settings.desktop.widgets ?? []).includes(modelData.id)
                width: 112
                height: 104
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: gallery.toggled(modelData.id, !added)

                Rectangle {
                    anchors.fill: parent
                    radius: 18
                    color: Theme.alpha(Theme.fg, tile.containsMouse ? 0.16 : 0.08)
                    border.width: tile.added ? 2 : 0
                    border.color: Theme.macBlue
                }
                Icon { anchors.horizontalCenter: parent.horizontalCenter; y: 18; text: tile.modelData.icon; size: 36 }
                Txt {
                    x: 6
                    y: 68
                    width: parent.width - 12
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.t(tile.modelData.t)
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    verticalAlignment: Text.AlignTop
                    font.pixelSize: Theme.textSmall
                }
                // «+» para añadir, «✓» si ya está
                Rectangle {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 6
                    width: 22
                    height: 22
                    radius: 11
                    color: tile.added ? Theme.macBlue : Theme.macGreen
                    Icon { anchors.centerIn: parent; text: tile.added ? "check" : "add"; size: 16; color: "white" }
                }
            }
        }
    }
}
