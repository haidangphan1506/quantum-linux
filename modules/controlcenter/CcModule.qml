import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

Rectangle {
    radius: 24
    color: Theme.glassPanel
    Glass {}
    border.width: Theme.liquid ? 0 : 1
    border.color: Theme.glassBorder
}
