import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// "Bluetooth" page of the control center: paired devices,
// nearby device search and pairing (same as WifiView).
ColumnLayout {
    id: root

    spacing: 12

    // ------------------------------------------------------------ header
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        IconButton {
            icon: "chevron_left"
            onClicked: Shell.btPage = false
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Txt { text: "Bluetooth"; font.weight: Font.Bold; font.pixelSize: Theme.textLarge }
            Txt { Layout.fillWidth: true; text: root.subtitle; color: Theme.fgMuted; font.pixelSize: Theme.textSmall }
        }
        IconButton {
            icon: Bt.enabled ? "bluetooth" : "bluetooth_disabled"
            active: Bt.enabled
            onClicked: Bt.toggle()
        }
        IconButton {
            icon: "refresh"
            active: Bt.discovering
            onClicked: Bt.refresh()
        }
    }

    readonly property string subtitle: {
        if (!Bt.available)
            return I18n.t("This computer has no Bluetooth adapter");
        if (!Bt.enabled)
            return I18n.t("Bluetooth is off");
        if (Bt.discovering)
            return I18n.t("Searching for devices…");
        if (Bt.connected.length > 0)
            return I18n.t("Connected to ") + Bt.connected[0].name;
        return I18n.t("On");
    }

    // -------------------------------------------------------------- state
    Rectangle {
        Layout.fillWidth: true
        visible: !Bt.available || !Bt.enabled
        implicitHeight: 96
        radius: Theme.radius
        color: Theme.glassTile

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 8

            Icon {
                Layout.alignment: Qt.AlignHCenter
                text: "bluetooth_disabled"
                size: 28
                color: Theme.fgMuted
            }
            Txt {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: !Bt.available ? I18n.t("No Bluetooth adapter found") : I18n.t("Bluetooth is off")
                font.weight: Font.DemiBold
            }
            IconButton {
                Layout.alignment: Qt.AlignHCenter
                visible: Bt.available && !Bt.enabled
                icon: "power_settings_new"
                onClicked: Bt.toggle()
            }
        }
    }

    // ------------------------------------------------------- devices
    component Section: Txt {
        Layout.fillWidth: true
        Layout.topMargin: 2
        font.weight: Font.DemiBold
        font.pixelSize: Theme.textSmall
        color: Theme.fgMuted
    }

    component DeviceRow: Rectangle {
        id: row
        required property var modelData
        readonly property var dev: modelData
        readonly property bool busy: Bt.busy(dev)

        Layout.fillWidth: true
        implicitHeight: 54
        radius: Theme.radius
        color: area.containsMouse ? Theme.glassTileHover : "transparent"

        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Bt.activate(row.dev)
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 6
            spacing: 12

            Icon {
                text: Bt.deviceIcon(row.dev)
                size: 22
                color: row.dev.connected ? Theme.primary : Theme.fg
                opacity: row.busy ? 0.5 : 1
                SequentialAnimation on opacity {
                    running: row.busy
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.3; duration: 500 }
                    NumberAnimation { to: 1; duration: 500 }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Txt {
                    Layout.fillWidth: true
                    text: row.dev.name
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Txt {
                    Layout.fillWidth: true
                    text: Bt.hint(row.dev)
                    color: row.dev.connected ? Theme.primary : Theme.fgMuted
                    font.pixelSize: Theme.textSmall
                }
            }

            Icon {
                visible: row.dev.connected
                text: "check"
                size: 18
                color: Theme.primary
            }

            // Forget (paired only)
            IconButton {
                visible: row.dev.paired || row.dev.bonded
                icon: "delete"
                iconSize: 18
                onClicked: Bt.forget(row.dev)
            }
        }
    }

    Section {
        visible: Bt.enabled && Bt.paired.length > 0
        text: I18n.t("My devices")
    }
    Repeater {
        model: Bt.enabled ? Bt.paired : []
        delegate: DeviceRow {}
    }

    Section {
        visible: Bt.enabled
        text: I18n.t("Other devices")
    }
    Repeater {
        model: Bt.enabled ? Bt.nearby : []
        delegate: DeviceRow {}
    }

    // No new devices yet
    Rectangle {
        Layout.fillWidth: true
        visible: Bt.enabled && Bt.nearby.length === 0
        implicitHeight: 84
        radius: Theme.radius
        color: Theme.glassTile

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 6
            Icon {
                Layout.alignment: Qt.AlignHCenter
                text: "bluetooth_searching"
                size: 26
                color: Theme.fgMuted
            }
            Txt {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: Bt.discovering ? I18n.t("Searching… Put your device in pairing mode.") : I18n.t("Press refresh to search for devices")
                color: Theme.fgMuted
            }
        }
    }

    // ------------------------------------------------------ message/error
    Rectangle {
        Layout.fillWidth: true
        visible: Bt.status !== ""
        implicitHeight: msgRow.implicitHeight + 20
        radius: Theme.radius
        color: Bt.statusError ? Theme.alpha(Theme.error, 0.14) : Theme.alpha(Theme.primary, 0.12)

        RowLayout {
            id: msgRow
            anchors.fill: parent
            anchors.margins: 10
            spacing: 10

            Icon {
                text: Bt.statusError ? "error" : "check"
                size: 18
                color: Bt.statusError ? Theme.error : Theme.primary
            }
            Txt {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: Bt.status
                color: Bt.statusError ? Theme.error : Theme.fg
                font.pixelSize: Theme.textSmall
            }
        }
    }

    // --------------------------------------------------------- advanced
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 4
        spacing: 8

        IconButton {
            icon: "settings"
            onClicked: Shell.personalizePage("bluetooth")
        }
        Txt {
            Layout.fillWidth: true
            text: I18n.t("Advanced Bluetooth settings")
            color: Theme.fgMuted
            font.pixelSize: Theme.textSmall
        }
    }
}
