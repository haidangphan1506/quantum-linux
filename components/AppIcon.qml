import QtQuick
import Quickshell
import Quickshell.Widgets
import qs.services

// App icon with fallback: if the theme lacks the icon, use the generic one,
// and if that is missing too, a Material Symbols icon (never the magenta square).
Item {
    id: root

    property string name: ""
    property int size: 24
    // theme fallback if "name" does not exist (empty = no fallback: the glyph is shown)
    property string fallback: "application-x-executable"
    // Material Symbols glyph if there is no icon file at all
    property string glyph: "apps"

    readonly property string path: {
        const own = root.name ? Quickshell.iconPath(root.name, true) : "";
        return own || (root.fallback ? Quickshell.iconPath(root.fallback, true) : "");
    }

    implicitWidth: size
    implicitHeight: size

    IconImage {
        id: img
        anchors.fill: parent
        implicitSize: root.size
        source: root.path
        visible: root.path !== "" && status !== Image.Error
    }
    Icon {
        anchors.centerIn: parent
        visible: !img.visible
        text: root.glyph
        size: root.size
        color: Theme.fgMuted
    }
}
