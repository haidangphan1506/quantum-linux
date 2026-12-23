import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// System area: tray, updates, status, time, notifications and power.
// Used by the top bar and, in "single bar" mode, by the taskbar.
RowLayout {
    id: root

    required property var window
    property bool compact: false
    spacing: 4

    RecordIndicator {}
    Tray { window: root.window; visible: Settings.dock.showTray }
    // available updates
    Rectangle {
        id: updPill
        visible: Updates.count > 0 && Settings.dock.showUpdates
        implicitWidth: updRow.implicitWidth + 18
        implicitHeight: 34
        radius: 17
        color: updArea.containsMouse ? Theme.alpha(Theme.primary, 0.28) : Theme.alpha(Theme.primary, 0.16)
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        RowLayout {
            id: updRow
            anchors.centerIn: parent
            spacing: 6
            Icon { text: "system_update_alt"; size: 18; fill: 1; color: Theme.primary }
            Txt { text: Updates.count; font.weight: Font.Bold; color: Theme.primary }
        }
        MouseArea {
            id: updArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Updates.update()
        }
        HoverTip { target: updPill; hovered: updArea.containsMouse; text: I18n.t("Updates available") + ": " + Updates.count + " · " + I18n.t("click to update") }
    }
    // "Later" on the restart notice: this button remains to restart whenever you like
    Rectangle {
        id: rbPill
        visible: Updates.rebootNeeded && !Updates.rebootAsk
        implicitWidth: rbRow.implicitWidth + 22
        implicitHeight: 34
        radius: 17
        color: rbArea.containsMouse ? Theme.alpha(Theme.primary, 0.28) : Theme.alpha(Theme.primary, 0.16)
        Behavior on color { ColorAnimation { duration: Theme.animFast } }
        RowLayout {
            id: rbRow
            anchors.centerIn: parent
            spacing: 6
            Icon { text: "restart_alt"; size: 18; fill: 1; color: Theme.primary }
            Txt { text: I18n.t("Restart"); font.weight: Font.Bold; color: Theme.primary }
        }
        MouseArea {
            id: rbArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Updates.rebootAsk = true
        }
        HoverTip { target: rbPill; hovered: rbArea.containsMouse; text: I18n.t("Restart pending to apply updates") }
    }
    Loader {
        active: Settings.layout.topBar.showNetSpeed
        visible: active
        sourceComponent: NetSpeed {}
    }
    Loader {
        active: Settings.layout.topBar.showSysMon
        visible: active
        sourceComponent: SysMonitor { barWindow: root.window }
    }
    Status {}
    Clock { compact: root.compact }
    IconButton {
        icon: Notifs.count > 0 ? "notifications_unread" : Settings.notifications.dnd ? "notifications_off" : "notifications"
        tooltip: I18n.t("Notifications") + (Notifs.count > 0 ? " (" + Notifs.count + ")" : "") + (Settings.notifications.dnd ? " · " + I18n.t("Do Not Disturb on") : "")
        onClicked: Shell.toggleControlCenter()
    }
    IconButton {
        icon: "power_settings_new"
        tooltip: I18n.t("Power off or log out")
        onClicked: Shell.toggleSession()
    }
}
