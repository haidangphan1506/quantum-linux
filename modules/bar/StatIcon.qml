import QtQuick
import qs.services
import qs.components

// Bar icon with its own info bubble on hover (HoverTip).
// The click is not consumed here: it reaches the background (Status.qml opens the control center).
Item {
    id: root

    property string icon: ""
    property real size: 18
    property real fill: 0
    property color iconColor: Theme.fg
    property string tip: ""
    // true while the mouse is over the icon (for custom tooltips, e.g. StatusTip)
    readonly property bool hovered: hover.containsMouse

    implicitWidth: glyph.implicitWidth
    implicitHeight: glyph.implicitHeight

    Icon {
        id: glyph
        anchors.centerIn: parent
        text: root.icon
        size: root.size
        fill: root.fill
        color: root.iconColor
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
    }

    HoverTip { target: root; hovered: hover.containsMouse && !Shell.controlCenterOpen; text: root.tip }
}
