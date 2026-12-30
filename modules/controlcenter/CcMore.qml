import QtQuick
import qs.services
import qs.components

// Botoncito «›» en el borde derecho (centrado) de un interruptor: abre su lista (redes, dispositivos).
Rectangle {
    id: more
    signal clicked
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    width: 20
    height: 20
    radius: 10
    color: area.containsMouse ? Theme.macBlue : Theme.surfaceHighest
    border.width: 1
    border.color: Qt.rgba(1, 1, 1, 0.35)
    Behavior on color { ColorAnimation { duration: Theme.animFast } }
    Icon {
        anchors.centerIn: parent
        text: "chevron_right"
        size: 18
        color: area.containsMouse ? "white" : Theme.fg
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: more.clicked()
    }
}
