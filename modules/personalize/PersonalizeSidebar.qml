// System Settings sidebar (macOS style): search box, user account and
// pages in groups with a color-square icon; the chosen one in accent blue.
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

Rectangle {
    id: side
    required property var host
    readonly property string user: Quickshell.env("USER") ?? ""
    Layout.fillHeight: true
    Layout.preferredWidth: 240
    // translucent light/dark gray, like the macOS glass sidebar
    color: Theme.dark ? Qt.rgba(1, 1, 1, 0.04) : Qt.rgba(0, 0, 0, 0.035)

    // line separating the sidebar from the content (with liquid glass the panel already stands apart)
    Rectangle {
        anchors.right: parent.right
        width: 1
        height: parent.height
        color: Theme.alpha(Theme.fg, 0.08)
    }

    Flickable {
        anchors.fill: parent
        anchors.margins: 10
        anchors.topMargin: 14
        anchors.bottomMargin: 10
        contentHeight: col.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: col
            width: parent.width
            spacing: 1

            // window buttons (red / yellow / green)
            WinButtons {
                Layout.leftMargin: 6
                Layout.topMargin: 2
                Layout.bottomMargin: 14
                onCloseRequested: Shell.personalizeOpen = false
            }

            // search box
            Rectangle {
                Layout.fillWidth: true
                Layout.bottomMargin: 10
                implicitHeight: 30
                radius: 8
                color: Theme.alpha(Theme.fg, 0.07)
                Glass {}
                Icon { id: searchIcon; anchors.left: parent.left; anchors.leftMargin: 8; anchors.verticalCenter: parent.verticalCenter; text: "search"; size: 16; color: Theme.fgMuted }
                TextInput {
                    id: searchIn
                    anchors.left: searchIcon.right; anchors.leftMargin: 6
                    anchors.right: parent.right; anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.font
                    font.pixelSize: Theme.textNormal
                    color: Theme.fg
                    clip: true
                    onTextChanged: side.host.query = text.trim()
                    Txt {
                        visible: !searchIn.text && !searchIn.activeFocus
                        text: I18n.t("Search")
                        color: Theme.fgMuted
                    }
                }
            }

            // account (like "Apple Account")
            Rectangle {
                Layout.fillWidth: true
                Layout.bottomMargin: 8
                implicitHeight: 52
                radius: 8
                color: accArea.containsMouse ? Theme.alpha(Theme.fg, 0.06) : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 10
                    Rectangle {
                        implicitWidth: 38; implicitHeight: 38; radius: 19
                        gradient: Gradient {
                            GradientStop { position: 0; color: "#64a8ff" }
                            GradientStop { position: 1; color: "#0062d6" }
                        }
                        Txt {
                            anchors.centerIn: parent
                            text: side.user.charAt(0).toUpperCase()
                            color: "white"
                            font.pixelSize: 17
                            font.weight: Font.DemiBold
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Txt { Layout.fillWidth: true; text: side.user; font.weight: Font.DemiBold; elide: Text.ElideRight }
                        Txt { Layout.fillWidth: true; text: "Quantum Linux"; color: Theme.fgMuted; font.pixelSize: Theme.textSmall }
                    }
                }
                MouseArea { id: accArea; anchors.fill: parent; hoverEnabled: true }
            }

            Repeater {
                model: side.host.pages
                Rectangle {
                    id: nav
                    required property var modelData
                    required property int index
                    // a subpage (General → About) keeps its page highlighted
                    readonly property bool on: side.host.current === modelData.id || side.host.page.p === modelData.id
                    // searching also shows subpages and matches the description
                    readonly property string q: side.host.query.toLowerCase()
                    readonly property bool matches: q === "" ? !modelData.p
                        : (modelData.t + " " + (modelData.h ?? "")).toLowerCase().indexOf(q) >= 0
                    // space between groups
                    readonly property bool newGroup: index > 0 && side.host.pages[index - 1].g !== modelData.g
                    visible: matches
                    Layout.fillWidth: true
                    Layout.topMargin: newGroup && side.host.query === "" ? 17 : 0
                    implicitHeight: 34
                    radius: 7
                    // the chosen page is accent blue with white text, like macOS
                    color: on ? Theme.accent : navArea.containsMouse ? Theme.alpha(Theme.fg, 0.05) : "transparent"
                    // selection with a liquid glass shine over the accent blue
                    Glass { active: nav.on }
                    // thin line separating the groups
                    Rectangle {
                        visible: nav.newGroup && side.host.query === ""
                        y: -9
                        x: 8
                        width: parent.width - 16
                        height: 1
                        color: Theme.alpha(Theme.fg, 0.12)
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 8
                        spacing: 12
                        // icon in a rounded color square, as in macOS
                        Rectangle {
                            Layout.preferredWidth: 26; Layout.preferredHeight: 26
                            radius: 7
                            color: nav.modelData.k
                            Icon { anchors.centerIn: parent; text: nav.modelData.i; size: 18; fill: 1; color: "white" }
                        }
                        Txt {
                            Layout.fillWidth: true
                            text: nav.modelData.t
                            color: nav.on ? "white" : Theme.fg
                            font.weight: nav.on ? Font.Medium : Font.Normal
                            elide: Text.ElideRight
                        }
                    }
                    MouseArea {
                        id: navArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: side.host.go(nav.modelData.id)
                    }
                }
            }
        }
    }
}
