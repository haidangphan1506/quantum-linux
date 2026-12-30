import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components
import "../bar"
import "../personalize"

// Menú «Bluetooth» de la barra (como macOS Tahoe): panel de vidrio líquido arriba a la derecha
// con el interruptor, los dispositivos y el acceso a los ajustes. Se abre desde el icono de la
// barra, con clic derecho en el centro de control o con `qs ipc call shell bluetooth`.
// Mientras está abierto, services/Bt.qml busca dispositivos cercanos (Shell.btPage).
PanelWindow {
    id: win

    readonly property bool open: Shell.btPage
    property real progress: 0
    visible: open || progress > 0.001
    onOpenChanged: {
        anim.stop();
        anim.to = open ? 1 : 0;
        anim.duration = Math.round((open ? 260 : 150) * Theme.animMult);
        anim.restart();
        if (open) {
            list.contentY = 0;
            panel.forceActiveFocus();
        }
    }
    NumberAnimation { id: anim; target: win; property: "progress"; easing.type: Easing.OutCubic }
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-panel"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Normal
    color: "transparent"

    MouseArea {
        anchors.fill: parent
        enabled: win.open
        onClicked: Shell.btPage = false
    }

    component Separator: Rectangle {
        x: 14
        width: parent.width - 28
        height: 1
        color: Theme.alpha(Theme.fg, 0.16)
    }

    component DeviceRow: MouseArea {
        id: row
        required property var modelData
        readonly property var dev: modelData
        readonly property bool busy: Bt.busy(dev)

        width: parent.width
        height: 40
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Bt.activate(dev)

        Rectangle {
            anchors.fill: parent
            anchors.leftMargin: 6
            anchors.rightMargin: 6
            radius: 12
            color: Theme.alpha(Theme.fg, row.containsMouse ? 0.14 : 0)
        }
        // círculo: blanco con el icono azul si está conectado
        Rectangle {
            id: badge
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            width: 28
            height: 28
            radius: 14
            color: row.dev.connected ? "white" : Qt.rgba(1, 1, 1, Theme.dark ? 0.18 : 0.55)
            Icon {
                anchors.centerIn: parent
                text: Bt.deviceIcon(row.dev)
                size: 17
                fill: 1
                color: row.dev.connected ? Theme.macBlue : Theme.fg
            }
            SequentialAnimation on opacity {
                running: row.busy
                loops: Animation.Infinite
                alwaysRunToEnd: true
                NumberAnimation { to: 0.35; duration: 500 }
                NumberAnimation { to: 1; duration: 500 }
            }
        }
        Txt {
            anchors.left: badge.right
            anchors.leftMargin: 10
            anchors.right: battery.visible ? battery.left : parent.right
            anchors.rightMargin: battery.visible ? 8 : 16
            anchors.verticalCenter: parent.verticalCenter
            text: row.busy ? row.dev.name + " — " + Bt.hint(row.dev) : row.dev.name
        }
        Row {
            id: battery
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5
            visible: row.dev.connected && row.dev.batteryAvailable
            Txt {
                anchors.verticalCenter: parent.verticalCenter
                text: Math.round(row.dev.battery * 100) + "%"
                font.pixelSize: Theme.textSmall
            }
            BatteryGlyph {
                anchors.verticalCenter: parent.verticalCenter
                pct: row.dev.battery
                charging: false
                fillColor: row.dev.battery <= 0.2 ? Theme.macRed : Theme.fg
            }
        }
    }

    Rectangle {
        id: panel
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: 6
        anchors.rightMargin: 10
        width: 320
        height: header.height + list.height + footer.height
        radius: 22
        // vidrio líquido: casi transparente, con un velo del color de acento (el blur lo pone Hyprland)
        color: Qt.tint(Theme.alpha(Theme.surface, Theme.frosted ? (Theme.dark ? 0.34 : 0.42) : 0.94),
                       Theme.alpha(Theme.accent, Theme.frosted ? 0.14 : 0.04))
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, Theme.dark ? 0.2 : 0.6)
        focus: true
        Keys.onEscapePressed: Shell.btPage = false

        opacity: win.progress
        scale: 0.94 + 0.06 * win.progress
        transformOrigin: Item.TopRight
        transform: Translate { y: (1 - win.progress) * -8 }

        Glass {}
        MouseArea { anchors.fill: parent }  // los clics dentro no cierran el panel

        // ------------------------------------------------ título e interruptor
        Item {
            id: header
            width: parent.width
            height: 46
            Txt {
                x: 16
                anchors.verticalCenter: parent.verticalCenter
                text: "Bluetooth"
                font.weight: Font.Bold
            }
            Toggle {
                anchors.right: parent.right
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                visible: Bt.available
                checked: Bt.enabled
                onColor: Theme.macBlue
                onToggled: c => { if (Bt.adapter) Bt.adapter.enabled = c; }
            }
            Separator { anchors.bottom: parent.bottom }
        }

        // ------------------------------------------------ dispositivos
        Flickable {
            id: list
            y: header.height
            width: parent.width
            height: Math.min(devices.implicitHeight, win.height - header.height - footer.height - 30)
            contentHeight: devices.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: devices
                width: list.width
                topPadding: 4
                bottomPadding: 4

                Txt {
                    x: 16
                    width: parent.width - 32
                    height: 36
                    visible: !Bt.available || !Bt.enabled || (Bt.paired.length === 0 && Bt.nearby.length === 0)
                    text: !Bt.available ? I18n.t("Este equipo no tiene adaptador Bluetooth")
                        : !Bt.enabled ? I18n.t("El Bluetooth está apagado")
                        : I18n.t("Buscando dispositivos…")
                    color: Theme.fgMuted
                }
                Repeater {
                    model: Bt.enabled ? Bt.paired : []
                    delegate: DeviceRow {}
                }
                Txt {
                    x: 16
                    height: 26
                    visible: Bt.enabled && Bt.nearby.length > 0
                    text: I18n.t("Otros dispositivos")
                    color: Theme.fgMuted
                    font.pixelSize: Theme.textSmall
                    font.weight: Font.DemiBold
                }
                Repeater {
                    model: Bt.enabled ? Bt.nearby : []
                    delegate: DeviceRow {}
                }
                Txt {
                    x: 16
                    width: parent.width - 32
                    visible: Bt.status !== ""
                    topPadding: 4
                    bottomPadding: 4
                    wrapMode: Text.WordWrap
                    text: Bt.status
                    color: Bt.statusError ? Theme.error : Theme.fgMuted
                    font.pixelSize: Theme.textSmall
                }
            }
        }

        // ------------------------------------------------ ajustes
        Item {
            id: footer
            y: header.height + list.height
            width: parent.width
            height: 46
            Separator {}
            MouseArea {
                id: settingsArea
                anchors.fill: parent
                anchors.margins: 6
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Shell.personalizePage("bluetooth")
                Rectangle { anchors.fill: parent; radius: 12; color: Theme.alpha(Theme.fg, settingsArea.containsMouse ? 0.14 : 0) }
                Txt {
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t("Ajustes de Bluetooth…")
                }
            }
        }
    }
}
