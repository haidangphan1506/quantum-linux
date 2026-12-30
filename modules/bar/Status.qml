import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import qs.services
import qs.components

// Red, Bluetooth, volumen y batería. Cada ícono tiene su propio globo con la información al pasar
// el mouse; clic en el fondo abre el centro de control (red: clic derecho, las redes).
Rectangle {
    id: root

    readonly property var battery: UPower.displayDevice
    readonly property bool hasBattery: battery?.isLaptopBattery ?? false
    readonly property real pct: battery?.percentage ?? 0
    readonly property bool charging: battery?.state === UPowerDeviceState.Charging
    readonly property bool full: battery?.state === UPowerDeviceState.FullyCharged
    // modo de bajo consumo activo (como macOS: batería amarilla)
    readonly property bool lowPower: PowerProfiles.profile === PowerProfile.PowerSaver
    // verde: enchufado/cargando o lleno · amarillo: bajo consumo · rojo/ámbar: batería baja · resto: normal
    readonly property color tint: charging || full ? Theme.success
        : lowPower ? "#FFCC00"
        : pct <= 0.2 ? Theme.error
        : pct <= 0.4 ? Theme.tertiary
        : Theme.fg
    // cargando: mismo ícono con rayo, pero con el nivel real (20/30/50/60/80/90/full)
    readonly property string batIcon: {
        if (charging) {
            const lv = pct;
            const n = lv < 0.25 ? "20" : lv < 0.4 ? "30" : lv < 0.55 ? "50" : lv < 0.7 ? "60" : lv < 0.85 ? "80" : lv < 0.95 ? "90" : "full";
            return "battery_charging_" + n;
        }
        if (full || pct > 0.95) return "battery_full";
        return "battery_" + Math.min(6, Math.floor(pct * 7)) + "_bar";
    }
    readonly property string batTip: I18n.t("Batería") + ": " + Math.round(pct * 100) + "%"
        + (charging ? " · " + I18n.t("cargando") : "") + (lowPower ? " · " + I18n.t("ahorro de energía") : "")

    // Detalle de cada ícono de estado (tooltip al pasar el mouse)
    readonly property var netLines: Net.wired ? [{ icon: "lan", text: I18n.t("Conectado por cable") }]
        : Net.connectedName !== "" ? [
            { icon: "wifi", text: Net.demoName || Net.connectedName },
            { icon: "signal_cellular_alt", text: I18n.t("Señal") + " " + (Net.wifi ? Net.signalOf(Net.wifi) + "%" : "—") }
        ]
        : [{ icon: Net.wifiEnabled ? "wifi_find" : "wifi_off", text: Net.wifiEnabled ? I18n.t("Sin conexión") : I18n.t("Wi-Fi apagado") }]
    readonly property var btLines: !Bt.available ? [{ icon: "bluetooth_disabled", text: I18n.t("No disponible") }]
        : !Bt.enabled ? [{ icon: "bluetooth_disabled", text: I18n.t("Apagado") }]
        : Bt.connected.length === 0 ? [{ icon: "bluetooth", text: I18n.t("Sin dispositivos conectados") }]
        : Bt.connected.map(d => ({
            icon: Bt.deviceIcon(d),
            text: d.name + (d.batteryAvailable ? " · " + Math.round(d.battery * 100) + "%" : "")
        }))
    // Ícono de estado bajo el mouse (lo calcula el área de toda la barra de estado, que va encima)
    property Item hoverItem: null
    function pickHover(mx: real, my: real): Item {
        for (const it of [netItem, btItem, audioItem]) {
            if (!it.visible)
                continue;
            const p = area.mapToItem(it, mx, my);
            if (p.x >= 0 && p.y >= 0 && p.x <= it.width && p.y <= it.height)
                return it;
        }
        return null;
    }
    readonly property var audioLines: [
        { icon: "speaker", text: Audio.sink ? (Audio.sink.description || Audio.sink.nickname || Audio.sink.name) : I18n.t("Sin salida") },
        { icon: Audio.icon, text: Audio.muted ? I18n.t("Silenciado") : I18n.t("Volumen") + " " + Math.round(Audio.volume * 100) + "%" }
    ]

    implicitWidth: row.implicitWidth + 20
    implicitHeight: 34
    radius: height / 2
    color: area.containsMouse || Shell.controlCenterOpen ? Theme.alpha(Theme.fg, 0.10) : "transparent"
    Behavior on color { ColorAnimation { duration: Theme.animFast } }

    // Fondo: clic → centro de control; rueda → volumen. Va debajo de los íconos, que tienen su propio hover.
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Shell.toggleControlCenter()
        onWheel: e => Audio.setVolume(Audio.volume + (e.angleDelta.y > 0 ? 0.05 : -0.05))
    }

    // Orden como en macOS: batería (% y luego el ícono) · notificaciones (punto rojo) · Wi-Fi · buscar · centro de control
    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 12

        RowLayout {
            visible: root.hasBattery
            spacing: 4
            StatIcon {
                visible: PowerProfiles.profile === PowerProfile.Performance
                icon: "speed"
                size: 17
                fill: 1
                iconColor: Theme.primary
                tip: I18n.t("Modo de rendimiento")
            }
            Txt {
                color: Theme.fg
                text: Math.round(root.pct * 100) + "%"
                font.pixelSize: Theme.textSmall
            }
            Item {
                id: batItem
                implicitWidth: 25
                implicitHeight: 18
                BatteryGlyph {
                    anchors.centerIn: parent
                    pct: root.pct
                    charging: root.charging
                    fillColor: root.charging || root.full || root.lowPower || root.pct <= 0.4 ? root.tint : Theme.fg
                }
                MouseArea { id: batArea; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                HoverTip { target: batItem; hovered: batArea.containsMouse && !Shell.controlCenterOpen; text: root.batTip }
            }
        }
        StatIcon {
            visible: Shell.gameMode
            icon: "sports_esports"
            iconColor: Theme.primary
            fill: 1
            tip: I18n.t("Modo juego activo")
        }
        // Notificaciones: campana con punto rojo si hay pendientes
        Item {
            id: bellItem
            implicitWidth: 18
            implicitHeight: 18
            Icon {
                anchors.fill: parent
                text: Settings.notifications.dnd ? "notifications_off" : "notifications"
                size: 18
                fill: Notifs.count > 0 ? 1 : 0
            }
            Rectangle {
                visible: Notifs.count > 0
                x: parent.width - 8; y: -1
                width: 8; height: 8; radius: 4
                color: "#FF3B30"
            }
            MouseArea {
                id: bellArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Shell.toggleControlCenter()
            }
            HoverTip { target: bellItem; hovered: bellArea.containsMouse && !Shell.controlCenterOpen; text: I18n.t("Notificaciones") + (Notifs.count > 0 ? " (" + Notifs.count + ")" : "") }
        }
        // Bluetooth: clic abre su menú
        Item {
            id: btItem
            visible: Bt.available
            implicitWidth: 18
            implicitHeight: 18
            Icon { anchors.fill: parent; text: Bt.icon; size: 18 }
            MouseArea {
                id: btArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Shell.openBluetooth()
            }
            HoverTip { target: btItem; hovered: btArea.containsMouse && !Shell.btPage; text: "Bluetooth: " + Bt.label }
        }
        // Red: clic izquierdo abre el centro de control, clic derecho las redes
        Item {
            id: netItem
            implicitWidth: 18
            implicitHeight: 18
            Icon { anchors.fill: parent; text: Net.icon; size: 18 }
            MouseArea {
                id: netArea
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: e => e.button === Qt.RightButton ? Shell.openWifi() : Shell.toggleControlCenter()
            }
            HoverTip { target: netItem; hovered: netArea.containsMouse && !Shell.controlCenterOpen; text: I18n.t("Red") + ": " + Net.label }
        }
        // Buscar (Spotlight)
        Item {
            id: searchItem
            implicitWidth: 18
            implicitHeight: 18
            Icon { anchors.fill: parent; text: "search"; size: 18 }
            MouseArea {
                id: searchArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Shell.toggleSpotlight()
            }
            HoverTip { target: searchItem; hovered: searchArea.containsMouse; text: I18n.t("Buscar") }
        }
        // Centro de control
        Item {
            id: ccItem
            implicitWidth: 18
            implicitHeight: 18
            ControlGlyph { anchors.centerIn: parent }
            MouseArea {
                id: ccArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Shell.toggleControlCenter()
            }
            HoverTip { target: ccItem; hovered: ccArea.containsMouse && !Shell.controlCenterOpen; text: I18n.t("Centro de control") }
        }
    }
}
