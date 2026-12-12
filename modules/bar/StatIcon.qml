import QtQuick
import qs.services
import qs.components

// Ícono de la barra con su propio globo de información al pasar el mouse (HoverTip).
// El clic no se consume aquí: llega al fondo (Status.qml abre el centro de control).
Item {
    id: root

    property string icon: ""
    property real size: 18
    property real fill: 0
    property color iconColor: Theme.fg
    property string tip: ""
    // true mientras el mouse está sobre el ícono (para tooltips propios, p. ej. StatusTip)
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
