import QtQuick
import qs.services
import qs.components

// Đèn báo micro đang mở cho trợ lý: đậm khi đang nghe, nhạt khi chỉ chờ gọi tên. Bấm để đóng micro.
Item {
    id: root

    readonly property bool waiting: Assistant.state === "idle"
    visible: Assistant.micOpen
    implicitWidth: visible ? 30 : 0
    implicitHeight: 24

    Rectangle {
        anchors.fill: parent
        radius: 5
        color: Theme.alpha(Theme.macOrange, area.containsMouse ? 0.34 : root.waiting ? 0 : 0.2)
    }
    Icon {
        anchors.centerIn: parent
        text: root.waiting ? "hearing" : "mic"
        size: 17
        fill: 1
        color: Theme.macOrange
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.waiting ? Assistant.setWake(false) : Assistant.stop()
    }

    HoverTip { target: root; hovered: area.containsMouse; text: root.waiting ? I18n.t("Esperando «Trợ lý ơi» · clic para cerrar el micrófono") : I18n.t("El asistente está escuchando · clic para detener") }
}
