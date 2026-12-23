import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// Notifications as in macOS System Settings: previews, Do Not Disturb
// (Focus) and "App Notifications": each app that has ever notified, with its
// switch to allow or silence its notices.
ColumnLayout {
    id: page
    spacing: 16

    readonly property var apps: (Settings.notifications.apps ?? []).slice().sort((a, b) => a.localeCompare(b))
    readonly property var muted: Settings.notifications.muted ?? []
    function iconFor(name: string): string {
        const hit = Apps.search(name)[0];
        return hit?.icon || "dialog-information";
    }
    function setAllowed(name: string, on: bool): void {
        const m = muted.filter(x => x !== name);
        if (!on) m.push(name);
        Settings.set("notifications", "muted", m);
    }

    PageHero {
        icon: "notifications"
        color: "#FF3B30"
        title: I18n.t("Notifications")
        text: I18n.t("Choose which apps can notify you and how their notifications look.")
    }

    Group {
        title: I18n.t("Notification Center")
        OptionRow {
            title: I18n.t("Show previews")
            help: Settings.lock.showNotifContent ? I18n.t("Notification text is shown even on the lock screen.")
                                                 : I18n.t("While locked, only the app name is shown.")
            Choice {
                options: [{ v: true, t: I18n.t("Always") }, { v: false, t: I18n.t("When unlocked") }]
                value: Settings.lock.showNotifContent
                onPicked: v => Settings.setPath("lock.showNotifContent", v)
            }
        }
        OptionRow {
            title: I18n.t("Do not disturb")
            help: I18n.t("Notifications arrive silently in Notification Center. Urgent ones still show.")
            icon: "dark_mode"; iconColor: "#5856D6"
            Toggle { checked: Settings.notifications.dnd; onToggled: c => Settings.set("notifications", "dnd", c) }
        }
        OptionRow {
            title: I18n.t("Saved notifications")
            help: Notifs.count > 0 ? Notifs.count + " " + I18n.t("in Notification Center") : I18n.t("No notifications.")
            PillButton { text: I18n.t("Clear all"); implicitHeight: 28; enabled_: Notifs.count > 0; onClicked: if (Notifs.count > 0) Notifs.clearAll() }
        }
    }

    Group {
        title: I18n.t("Application Notifications")
        help: page.apps.length === 0 ? "" : I18n.t("Off: the app shows no banners and plays no sound; its notifications stay in Notification Center.")
        OptionRow {
            visible: page.apps.length === 0
            title: I18n.t("Apps appear here when they send you their first notification.")
        }
        // each app: icon, name and state, with a › arrow; pressing it unfolds its switch
        Repeater {
            model: page.apps
            ColumnLayout {
                id: appRow
                required property string modelData
                required property int index
                readonly property bool allowed: !page.muted.includes(modelData)
                property bool open: false
                Layout.fillWidth: true
                spacing: 0
                Rectangle { visible: appRow.index > 0; Layout.fillWidth: true; implicitHeight: 1; color: Theme.alpha(Theme.fg, 0.08) }
                NavRow {
                    title: appRow.modelData
                    help: appRow.allowed ? I18n.t("Banners, Sounds") : I18n.t("Off")
                    appIcon: page.iconFor(appRow.modelData)
                    implicitHeight: 56
                    onClicked: appRow.open = !appRow.open
                }
                OptionRow {
                    visible: appRow.open
                    title: I18n.t("Allow Notifications")
                    Toggle { checked: appRow.allowed; onToggled: c => page.setAllowed(appRow.modelData, c) }
                }
            }
        }
    }
}
