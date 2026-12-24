import QtQuick
import QtQuick.Shapes
import qs.services

// Liquid Glass (como macOS Tahoe): un canto de luz fino que brilla en dos esquinas
// opuestas (la luz entra arriba a la izquierda y sale abajo a la derecha) y un brillo
// muy suave arriba. Va como hijo de un Rectangle translúcido, que pone el tinte; el
// desenfoque lo pone Hyprland (decorators.lua). Toma el radio del padre.
Item {
    id: glass
    anchors.fill: parent
    property bool active: true
    readonly property real r: Math.max(0, Math.min((parent && parent.radius !== undefined) ? parent.radius : Theme.radius,
                                                   width / 2, height / 2))
    visible: Theme.liquid && active

    // brillo interior
    Rectangle {
        anchors.fill: parent
        radius: glass.r
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.09 : 0.22) }
            GradientStop { position: 0.45; color: Qt.rgba(1, 1, 1, 0.01) }
            GradientStop { position: 1; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.03 : 0.08) }
        }
    }

    // canto: el hueco entre dos rectángulos redondeados, relleno con un degradado diagonal
    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: -1
            fillRule: ShapePath.OddEvenFill
            fillGradient: LinearGradient {
                x1: 0; y1: 0
                // diagonal corta: en barras largas los dos brillos quedan en las puntas
                x2: glass.width; y2: glass.height
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.55 : 0.95) }
                GradientStop { position: 0.3; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.12 : 0.35) }
                GradientStop { position: 0.7; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.08 : 0.25) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.38 : 0.8) }
            }
            PathRectangle { x: 0; y: 0; width: glass.width; height: glass.height; radius: glass.r }
            PathRectangle { x: 1.2; y: 1.2; width: Math.max(0, glass.width - 2.4); height: Math.max(0, glass.height - 2.4); radius: Math.max(0, glass.r - 1.2) }
        }
    }
}
