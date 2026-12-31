import QtQuick
import qs.services

// Fondo de cada tarjeta de la pantalla de bloqueo (vidrio oscuro redondeado).
Rectangle {
    id: base
    default property alias content: inner.data
    // Reloj de las animaciones de la tarjeta (segundos), a 30 cuadros por segundo: las animaciones de
    // QML corren a la frecuencia del monitor. La pantalla de bloqueo pasa el suyo (ownClock: false).
    property real time: 0
    property bool ownClock: true
    property bool animated: false         // la tarjeta tiene algo que se mueve
    Timer {
        interval: 33; repeat: true
        running: base.ownClock && base.animated && base.visible && !Shell.locked && !Shell.away && Theme.animations !== "none"
        onTriggered: base.time += interval / 1000
    }
    radius: 28
    color: Qt.rgba(Theme.surfaceContainer.r, Theme.surfaceContainer.g, Theme.surfaceContainer.b, 0.72)
    border.width: 1
    border.color: hover.hovered ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.35) : Qt.rgba(1, 1, 1, 0.06)
    Behavior on border.color { ColorAnimation { duration: 200 } }
    scale: hover.hovered ? 1.015 : 1
    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    HoverHandler { id: hover }
    clip: true
    Item {
        id: inner
        anchors.fill: parent
        anchors.margins: 22
    }
}
