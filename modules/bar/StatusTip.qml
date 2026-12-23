import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// Tooltip of the bar status icons (network, Bluetooth, volume): on hover it
// shows details (network or connected device, audio output). Anchored to the icon
// and appears after a short delay so it does not open when just crossing the bar.
PopupWindow {
    id: root

    required property Item target
    // shown while this is true (mouse over the icon)
    property bool wanted: false
    property string title: ""
    // rows: [{ icon: "Material Symbols name", text: "text" }]
    property var lines: []

    visible: false
    anchor.item: target
    // if the icon is next to the screen edge, the popover slides inward
    anchor.adjustment: PopupAdjustment.SlideX
    anchor.rect.x: (target.width - implicitWidth) / 2
    anchor.rect.y: target.height + 8
    implicitWidth: 240
    implicitHeight: col.implicitHeight + 24
    color: "transparent"

    onWantedChanged: {
        if (wanted)
            delay.restart();
        else {
            delay.stop();
            visible = false;
        }
    }

    Timer {
        id: delay
        interval: 350
        onTriggered: root.visible = root.wanted && root.target.visible
    }

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: Theme.popover
        Glass {}
        border.width: 1
        border.color: Theme.popoverBorder

        ColumnLayout {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 6

            Txt {
                Layout.fillWidth: true
                text: root.title
                font.pixelSize: 13
                font.weight: Font.Bold
            }
            Repeater {
                model: root.lines
                RowLayout {
                    required property var modelData
                    Layout.fillWidth: true
                    spacing: 8
                    Icon { text: modelData.icon; size: 16; color: Theme.fgMuted }
                    Txt {
                        Layout.fillWidth: true
                        text: modelData.text
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}
