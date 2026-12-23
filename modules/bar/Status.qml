import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import qs.services
import qs.components

// Network, Bluetooth, volume and battery. Each icon has its own info bubble on
// hover; clicking the background opens the control center (network: right click, the networks).
Rectangle {
    id: root

    readonly property var battery: UPower.displayDevice
    readonly property bool hasBattery: battery?.isLaptopBattery ?? false
    readonly property real pct: battery?.percentage ?? 0
    readonly property bool charging: battery?.state === UPowerDeviceState.Charging
    readonly property bool full: battery?.state === UPowerDeviceState.FullyCharged
    // low power mode active (like macOS: yellow battery)
    readonly property bool lowPower: PowerProfiles.profile === PowerProfile.PowerSaver
    // green: plugged/charging or full · yellow: low power · red/amber: low battery · otherwise: normal
    readonly property color tint: charging || full ? Theme.success
        : lowPower ? "#FFCC00"
        : pct <= 0.2 ? Theme.error
        : pct <= 0.4 ? Theme.tertiary
        : Theme.fg
    // charging: same icon with a bolt, but with the real level (20/30/50/60/80/90/full)
    readonly property string batIcon: {
        if (charging) {
            const lv = pct;
            const n = lv < 0.25 ? "20" : lv < 0.4 ? "30" : lv < 0.55 ? "50" : lv < 0.7 ? "60" : lv < 0.85 ? "80" : lv < 0.95 ? "90" : "full";
            return "battery_charging_" + n;
        }
        if (full || pct > 0.95) return "battery_full";
        return "battery_" + Math.min(6, Math.floor(pct * 7)) + "_bar";
    }
    readonly property string batTip: I18n.t("Battery") + ": " + Math.round(pct * 100) + "%"
        + (charging ? " · " + I18n.t("charging") : "") + (lowPower ? " · " + I18n.t("low power mode") : "")

    // Detail of each status icon (hover tooltip)
    readonly property var netLines: Net.wired ? [{ icon: "lan", text: I18n.t("Connected by cable") }]
        : Net.connectedName !== "" ? [
            { icon: "wifi", text: Net.demoName || Net.connectedName },
            { icon: "signal_cellular_alt", text: I18n.t("Signal") + " " + (Net.wifi ? Net.signalOf(Net.wifi) + "%" : "—") }
        ]
        : [{ icon: Net.wifiEnabled ? "wifi_find" : "wifi_off", text: Net.wifiEnabled ? I18n.t("No connection") : I18n.t("Wi-Fi off") }]
    readonly property var btLines: !Bt.available ? [{ icon: "bluetooth_disabled", text: I18n.t("Not available") }]
        : !Bt.enabled ? [{ icon: "bluetooth_disabled", text: I18n.t("Off") }]
        : Bt.connected.length === 0 ? [{ icon: "bluetooth", text: I18n.t("No devices connected") }]
        : Bt.connected.map(d => ({
            icon: Bt.deviceIcon(d),
            text: d.name + (d.batteryAvailable ? " · " + Math.round(d.battery * 100) + "%" : "")
        }))
    // Status icon under the mouse (computed by the whole status bar's area, which is on top)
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
        { icon: "speaker", text: Audio.sink ? (Audio.sink.description || Audio.sink.nickname || Audio.sink.name) : I18n.t("No output") },
        { icon: Audio.icon, text: Audio.muted ? I18n.t("Muted") : I18n.t("Volume") + " " + Math.round(Audio.volume * 100) + "%" }
    ]

    implicitWidth: row.implicitWidth + 20
    implicitHeight: 34
    radius: height / 2
    color: area.containsMouse || Shell.controlCenterOpen ? Theme.alpha(Theme.fg, 0.10) : "transparent"
    Behavior on color { ColorAnimation { duration: Theme.animFast } }

    // Background: click → control center; wheel → volume. Sits below the icons, which have their own hover.
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: Shell.toggleControlCenter()
        onWheel: e => Audio.setVolume(Audio.volume + (e.angleDelta.y > 0 ? 0.05 : -0.05))
    }

    // Order as in macOS: battery (% then icon) · notifications (red dot) · Wi-Fi · search · control center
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
                tip: I18n.t("Performance mode")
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
            tip: I18n.t("Game mode on")
        }
        // Notifications: bell with a red dot if any are pending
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
            HoverTip { target: bellItem; hovered: bellArea.containsMouse && !Shell.controlCenterOpen; text: I18n.t("Notifications") + (Notifs.count > 0 ? " (" + Notifs.count + ")" : "") }
        }
        // Network: left click opens the control center, right click the networks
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
            HoverTip { target: netItem; hovered: netArea.containsMouse && !Shell.controlCenterOpen; text: I18n.t("Network") + ": " + Net.label }
        }
        // Search (Spotlight)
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
            HoverTip { target: searchItem; hovered: searchArea.containsMouse; text: I18n.t("Search") }
        }
        // Control center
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
            HoverTip { target: ccItem; hovered: ccArea.containsMouse && !Shell.controlCenterOpen; text: I18n.t("Control Center") }
        }
    }
}
