import QtQuick
import qs.services

// Liquid glass (macOS Tahoe style): double light edge and a shine falling from the top.
// Goes as a child of a translucent Rectangle, which draws the color; takes its radius from it.
// Only visible with liquid glass enabled (Settings > Appearance) and if "active" is true.
Item {
    id: glass
    anchors.fill: parent
    property bool active: true
    readonly property real r: (parent && parent.radius !== undefined) ? parent.radius : Theme.radius
    visible: Theme.liquid && active

    // outer light edge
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
    // specular shine at the top fading toward the center, and soft shadow at the bottom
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
