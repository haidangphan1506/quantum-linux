import QtQuick
import qs.services

// Translucent background of the shell panels (with liquid glass: light edge and shine).
Rectangle {
    id: card
    // false: no liquid glass (e.g. the bar stuck to the edge, which is transparent)
    property bool glass: true
    radius: Theme.radiusLarge
    color: Theme.glassPanel
    border.width: 1
    border.color: Theme.glassBorder
    Glass { active: card.glass }
}
