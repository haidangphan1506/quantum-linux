import QtQuick

// Fondo de los widgets del escritorio (como macOS): tarjeta clara translúcida con texto oscuro.
Rectangle {
    default property alias content: inner.data
    readonly property color ink: "#1d1d1f"
    readonly property color inkMuted: "#6e6e73"
    implicitHeight: 166
    radius: 22
    color: Qt.rgba(0.93, 0.93, 0.945, 0.84)
    border.width: 1
    border.color: Qt.rgba(1, 1, 1, 0.5)
    Item { id: inner; anchors.fill: parent }
}
