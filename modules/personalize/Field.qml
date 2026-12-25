import QtQuick
import qs.services
import qs.components

// Campo de texto de una línea, estilo macOS.
Rectangle {
    id: root

    property alias text: input.text
    property string placeholder: ""
    signal accepted

    implicitWidth: 240
    implicitHeight: 28
    radius: 7
    color: Theme.dark ? Qt.rgba(1, 1, 1, 0.08) : "white"
    border.width: input.activeFocus ? 2 : 1
    border.color: input.activeFocus ? Theme.accent : Theme.alpha(Theme.fg, 0.14)

    TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        verticalAlignment: TextInput.AlignVCenter
        font.family: Theme.font
        font.pixelSize: Theme.textSmall + 1
        color: Theme.fg
        clip: true
        selectByMouse: true
        onAccepted: root.accepted()
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            visible: !input.text && !input.activeFocus
            text: root.placeholder
            color: Theme.fgMuted
            font.pixelSize: Theme.textSmall + 1
        }
    }
}
