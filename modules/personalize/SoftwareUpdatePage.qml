import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// General → Software Update (as in macOS): status, "Update Now",
// the list of new packages and the pending restart notice.
ColumnLayout {
    id: page
    spacing: 16

    Component.onCompleted: { Updates.check(); Updates.checkReboot(); }

    Group {
        OptionRow {
            title: Updates.checking ? I18n.t("Checking for updates…")
                 : Updates.count > 0 ? Updates.count + " " + I18n.t("updates available")
                 : I18n.t("Your system is up to date")
            help: Updates.count === 0 ? I18n.t("Checked automatically every 3 days.")
                : Updates.selectedCount > 0 ? I18n.t("A terminal opens and installs only the chosen packages.")
                : I18n.t("A terminal opens and installs everything at once (pacman / paru).")
            icon: Updates.count > 0 ? "system_update_alt" : "verified"
            iconColor: Updates.count > 0 ? "#FF9500" : "#34C759"
            RowLayout {
                spacing: 8
                PillButton {
                    visible: Updates.selectedCount > 0
                    text: I18n.t("Update Selected") + " (" + Updates.selectedCount + ")"
                    primary: true; implicitHeight: 30; onClicked: Updates.updateSelected()
                }
                PillButton { visible: Updates.count > 0; text: I18n.t("Update All"); primary: Updates.selectedCount === 0; implicitHeight: 30; onClicked: Updates.update() }
                PillButton { text: I18n.t("Check again"); implicitHeight: 30; enabled_: !Updates.checking; onClicked: Updates.check() }
            }
        }
        OptionRow {
            visible: Updates.rebootNeeded
            title: I18n.t("Restart required")
            help: I18n.t("A part of the system used at boot was updated.") + (Updates.friendly() ? " (" + Updates.friendly() + ")" : "")
            icon: "restart_alt"
            iconColor: "#FF3B30"
            PillButton { text: I18n.t("Restart…"); implicitHeight: 30; onClicked: Updates.reboot() }
        }
    }

    InstallProgress { Layout.fillWidth: true }

    Group {
        visible: Updates.list.length > 0
        title: I18n.t("Packages")
        help: Updates.list.length > 40 ? I18n.t("And") + " " + (Updates.list.length - 40) + " " + I18n.t("more.") : ""
        OptionRow {
            title: I18n.t("Select All")
            help: I18n.t("Choose which packages to update. Official repo packages may require a full system update.")
            Toggle {
                checked: Updates.selectedCount === Updates.list.length
                onToggled: c => Updates.selectAll(c)
            }
        }
        Repeater {
            model: Updates.list.slice(0, 40)
            OptionRow {
                required property var modelData
                title: modelData.name
                RowLayout {
                    spacing: 14
                    Txt {
                        text: modelData.from && modelData.to ? modelData.from + "  →  " + modelData.to : (modelData.to || "")
                        color: Theme.fgMuted
                        font.pixelSize: Theme.textSmall
                    }
                    Toggle {
                        checked: Updates.isSelected(modelData.name)
                        onToggled: Updates.toggle(modelData.name)
                    }
                }
            }
        }
    }
}
