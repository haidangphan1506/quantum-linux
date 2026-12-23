import QtQuick
import qs.services
import qs.components

// Đèn báo micro đang mở cho trợ lý. Bấm để đóng micro.
Item {
    id: root

    visible: Assistant.listening
    implicitWidth: visible ? 30 : 0
    implicitHeight: 24

    Rectangle {
        anchors.fill: parent
        radius: 5
        color: Theme.alpha(Theme.macOrange, area.containsMouse ? 0.34 : 0.2)
    }
    Icon {
        anchors.centerIn: parent
        text: "mic"
        size: 17
        fill: 1
        color: Theme.macOrange
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Assistant.stop()
    }

    HoverTip { target: root; hovered: area.containsMouse; text: I18n.t("El asistente está escuchando · clic para detener") }
}
