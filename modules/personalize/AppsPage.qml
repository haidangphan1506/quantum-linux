import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// Applications: show or hide each app in the app menu, without editing the .desktop files
// (the Arch way is putting NoDisplay=true in the file; here it is saved in settings.json).
ColumnLayout {
    id: page

    spacing: 16

    property string filter: "all"     // all | shown | hidden
    readonly property string query: Apps.normalize(searchIn.text.trim())
    readonly property var list: Apps.everything.filter(a => {
        const vis = Apps.isVisible(a);
        if (page.filter === "shown" && !vis) return false;
        if (page.filter === "hidden" && vis) return false;
        if (!page.query) return true;
        return Apps.normalize(a.name).includes(page.query) || Apps.normalize(a.id).includes(page.query)
            || Apps.normalize(Apps.packages[a.id] ?? "").includes(page.query);
    })
    readonly property int hiddenCount: Apps.everything.length - Apps.all.length

    Component.onCompleted: Apps.loadPackages()   // in case something was installed with the shell open

    Group {
        title: I18n.t("Apps in the menu")
        help: I18n.t("Choose which apps appear in the app menu. You can also show apps the package hides (NoDisplay). No system files are modified.")
        icon: "apps"

        RowLayout {
            Layout.fillWidth: true
            spacing: 12
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 40; radius: 20
                color: Theme.surfaceHigh
                border.width: searchIn.activeFocus ? 2 : 1
                border.color: searchIn.activeFocus ? Theme.primary : Theme.alpha(Theme.fg, 0.1)
                Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; text: "search"; size: 18; color: Theme.fgMuted }
                TextInput {
                    id: searchIn
                    anchors.fill: parent
                    anchors.leftMargin: 42; anchors.rightMargin: 16
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: Theme.font; font.pixelSize: Theme.textNormal
                    color: Theme.fg
                    clip: true
                    Txt { anchors.verticalCenter: parent.verticalCenter; visible: !searchIn.text && !searchIn.activeFocus; text: I18n.t("Search by name or package…"); color: Theme.fgMuted }
                }
            }
            Segmented {
                options: [{ v: "all", t: I18n.t("All"), i: "apps" },
                          { v: "shown", t: I18n.t("Shown"), i: "visibility" },
                          { v: "hidden", t: I18n.t("Hidden"), i: "visibility_off" }]
                value: page.filter
                onPicked: v => page.filter = v
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Txt {
                Layout.fillWidth: true
                text: Apps.all.length + I18n.t(" shown · ") + page.hiddenCount + I18n.t(" hidden")
                color: Theme.fgMuted
                font.pixelSize: Theme.textSmall
            }
            PillButton {
                text: I18n.t("Reset")
                icon: "restart_alt"
                visible: (Settings.apps.hidden ?? []).length + (Settings.apps.shown ?? []).length > 0
                onClicked: Apps.resetVisibility()
            }
        }

        Repeater {
            model: page.list
            RowLayout {
                id: row
                required property var modelData
                readonly property bool vis: Apps.isVisible(modelData)
                readonly property string pkg: Apps.packages[modelData.id] ?? ""
                Layout.fillWidth: true
                spacing: 12
                opacity: vis ? 1 : 0.6

                AppIcon { name: row.modelData.icon; size: 32 }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    RowLayout {
                        spacing: 6
                        Txt { text: row.modelData.name; font.weight: Font.DemiBold }
                        Rectangle {
                            visible: row.modelData.noDisplay
                            implicitWidth: ndT.implicitWidth + 12; implicitHeight: 18; radius: 9
                            color: Theme.alpha(Theme.fg, 0.08)
                            Txt { id: ndT; anchors.centerIn: parent; text: I18n.t("hidden by package"); font.pixelSize: 10; color: Theme.fgMuted }
                        }
                        Rectangle {
                            visible: Apps.isOverridden(row.modelData)
                            implicitWidth: ovT.implicitWidth + 12; implicitHeight: 18; radius: 9
                            color: Theme.alpha(Theme.primary, 0.16)
                            Txt { id: ovT; anchors.centerIn: parent; text: I18n.t("changed by you"); font.pixelSize: 10; color: Theme.primary }
                        }
                    }
                    Txt {
                        Layout.fillWidth: true
                        text: (row.pkg === "flatpak" ? "Flatpak" : row.pkg === "local" ? I18n.t("Installed by you (~/.local)")
                               : row.pkg ? I18n.t("Package: ") + row.pkg : Apps.packagesLoaded ? I18n.t("No package") : "…")
                              + "  ·  " + row.modelData.id
                        color: Theme.fgMuted
                        font.pixelSize: Theme.textSmall
                        elide: Text.ElideRight
                    }
                }
                Toggle {
                    checked: row.vis
                    onToggled: c => Apps.setVisible(row.modelData, c)
                }
            }
        }

        Txt {
            visible: page.list.length === 0
            text: I18n.t("No matching apps.")
            color: Theme.fgMuted
        }
    }
}
