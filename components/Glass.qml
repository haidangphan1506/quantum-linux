import QtQuick
import qs.services

// Vidrio líquido (estilo macOS Tahoe): borde de luz doble y un brillo que cae desde arriba.
// Va como hijo de un Rectangle translúcido, que es el que dibuja el color; toma su radio de ahí.
// Solo se ve con el vidrio líquido activado (Ajustes > Apariencia) y si «active» es verdadero.
Item {
    id: glass
    anchors.fill: parent
    property bool active: true
    readonly property real r: (parent && parent.radius !== undefined) ? parent.radius : Theme.radius
    visible: Theme.liquid && active

    // borde de luz exterior
    Rectangle {
        anchors.fill: parent
        radius: glass.r
        color: "transparent"
        border.width: 1.5
        border.color: Qt.rgba(1, 1, 1, Theme.dark ? 0.3 : 0.75)
    }
    // filete interior
    Rectangle {
        anchors.fill: parent
        anchors.margins: 2
        radius: Math.max(0, glass.r - 2)
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, Theme.dark ? 0.07 : 0.3)
    }
    // brillo especular arriba que se apaga hacia el centro, y sombra suave abajo
    Rectangle {
        anchors.fill: parent
        anchors.margins: 2
        radius: Math.max(0, glass.r - 2)
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.16 : 0.45) }
            GradientStop { position: 0.42; color: Qt.rgba(1, 1, 1, 0.03) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.14 : 0.035) }
        }
    }
}
