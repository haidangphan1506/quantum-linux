import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// Section in macOS System Settings style: bold title outside the box,
// rows inside a rounded gray box (separated by a thin line, see
// OptionRow) and the help note below, in small gray.
ColumnLayout {
    id: root

    property string title: ""
    property string help: ""
    property string icon: ""               // kept for compatibility (not drawn)
    property bool advanced: false          // only with "Advanced"
    property bool shown: true              // to hide the section depending on state
    property bool boxed: true              // false: no box (loose content)
    default property alias content: body.data

    visible: shown && (!advanced || Settings.ui.advanced)
    Layout.fillWidth: true
    Layout.topMargin: 8
    spacing: 6

    RowLayout {
        visible: root.title !== ""
        Layout.fillWidth: true
        Layout.leftMargin: 4
        spacing: 8
        Txt { text: root.title; font.weight: Font.Bold }
        Rectangle {
            visible: root.advanced
            implicitWidth: advT.implicitWidth + 12; implicitHeight: 18; radius: 9
            color: Theme.alpha("#007aff", 0.14)
            Txt { id: advT; anchors.centerIn: parent; text: I18n.t("Advanced"); font.pixelSize: Theme.textSmall - 1; font.weight: Font.DemiBold; color: "#007aff" }
        }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: body.implicitHeight + (root.boxed ? 8 : 0)
        radius: 14
        color: !root.boxed ? "transparent" : Theme.dark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.03)
        border.width: root.boxed ? 1 : 0
        border.color: Theme.alpha(Theme.fg, 0.08)

        ColumnLayout {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: root.boxed ? 14 : 0
            anchors.rightMargin: root.boxed ? 14 : 0
            anchors.topMargin: root.boxed ? 4 : 0
            spacing: 0
        }
    }

    Txt {
        visible: root.help !== ""
        Layout.fillWidth: true
        Layout.leftMargin: 4
        Layout.rightMargin: 4
        text: root.help
        color: Theme.fgMuted
        font.pixelSize: Theme.textSmall
        wrapMode: Text.WordWrap
        elide: Text.ElideNone
    }
}
