import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components
import "../lock/cards"

// Centro de notificaciones (como macOS): se abre con el reloj de la barra o Super+N.
// Avisos acumulados arriba; calendario y clima debajo.
PanelWindow {
    id: win

    readonly property bool open: Shell.notifCenterOpen
    visible: open
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-panel"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Normal
    color: "transparent"

    MouseArea { anchors.fill: parent; onClicked: Shell.notifCenterOpen = false }

    Loader {
        active: win.open
        anchors { top: parent.top; bottom: parent.bottom; right: parent.right; margins: 8 }
        width: 400
        sourceComponent: Flickable {
            contentHeight: col.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            focus: true
            Keys.onEscapePressed: Shell.notifCenterOpen = false

            MouseArea { width: parent.width; height: col.implicitHeight }   // los clics dentro no cierran

            ColumnLayout {
                id: col
                width: parent.width
                spacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: head.implicitHeight + 20
                    radius: Theme.radius
                    color: Theme.glassPanel
                    RowLayout {
                        id: head
                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 14 }
                        Txt { Layout.fillWidth: true; text: I18n.t("Notificaciones"); font.weight: Font.Bold }
                        PillButton {
                            visible: Notifs.count > 0
                            text: I18n.t("Borrar todo")
                            implicitHeight: 26
                            onClicked: Notifs.clearAll()
                        }
                        Txt { visible: Notifs.count === 0; text: I18n.t("No hay notificaciones"); color: Theme.fg; opacity: 0.7 }
                    }
                }

                Repeater {
                    model: Notifs.list.slice().reverse()
                    NotifCard {
                        required property var modelData
                        Layout.fillWidth: true
                        notif: modelData
                        popup: true
                    }
                }

                CalendarCard { Layout.fillWidth: true; rowHeight: 48; implicitHeight: 410 }
                WeatherCard { Layout.fillWidth: true; implicitHeight: 200 }
            }
        }
    }
}
