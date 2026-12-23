pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth
import qs.services

Singleton {
    id: root

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool available: adapter !== null
    readonly property bool enabled: adapter?.enabled ?? false
    readonly property bool discovering: adapter?.discovering ?? false
    readonly property var all: adapter ? adapter.devices.values : []
    readonly property var connected: all.filter(d => d.connected)

    // Devices for the Bluetooth page: paired first, then those
    // found with a real name (ones with only the MAC are hidden).
    readonly property var paired: all.filter(d => d.paired || d.bonded)
        .sort((a, b) => (b.connected - a.connected) || a.name.localeCompare(b.name))
    readonly property var nearby: all.filter(d => !(d.paired || d.bonded) && root.named(d))
        .sort((a, b) => a.name.localeCompare(b.name))

    readonly property string label: !available ? I18n.t("Not available") : !enabled ? I18n.t("Off") : connected.length > 0 ? connected[0].name : I18n.t("On")
    readonly property string icon: !enabled ? "bluetooth_disabled" : connected.length > 0 ? "bluetooth_connected" : "bluetooth"

    // Message of the last action (like Net.status)
    property string status: ""
    property bool statusError: false
    // Device being paired, to connect it when done
    property var pairingTarget: null

    function toggle(): void {
        if (adapter)
            adapter.enabled = !adapter.enabled;
    }

    // BlueZ uses the MAC (AA-BB-...) as the name when it does not know the real one
    function named(d: var): bool {
        return d.name !== "" && !/^([0-9A-F]{2}[:-]){5}[0-9A-F]{2}$/i.test(d.name);
    }

    function startScan(): void {
        if (adapter && adapter.enabled && !adapter.discovering)
            adapter.discovering = true;
    }

    function stopScan(): void {
        if (adapter && adapter.discovering)
            adapter.discovering = false;
    }

    // "Refresh" button: restarts the search to list nearby devices again.
    function refresh(): void {
        if (!adapter || !adapter.enabled)
            return;
        adapter.discovering = false;
        restartScanTimer.restart();
    }
    Timer { id: restartScanTimer; interval: 300; onTriggered: root.startScan() }

    function setStatus(text: string, error: bool): void {
        status = text;
        statusError = error;
        statusTimer.restart();
    }

    function busy(d: var): bool {
        return d.pairing || d.state === BluetoothDeviceState.Connecting || d.state === BluetoothDeviceState.Disconnecting;
    }

    // Click on a device: connect/disconnect, or pair if new
    function activate(d: var): void {
        if (!d || busy(d))
            return;
        if (d.connected) {
            d.disconnect();
            setStatus(I18n.t("Disconnected from ") + d.name, false);
        } else if (d.paired || d.bonded) {
            d.connect();
        } else {
            pairingTarget = d;
            d.trusted = true;
            d.pair();
            setStatus(I18n.t("Pairing with ") + d.name + "…", false);
        }
    }

    function forget(d: var): void {
        if (!d)
            return;
        const n = d.name;
        d.forget();
        setStatus(I18n.t("Forgot: ") + n, false);
    }

    function deviceIcon(d: var): string {
        const i = d.icon || "";
        if (i.includes("headset") || i.includes("headphone"))
            return "headphones";
        if (i.includes("audio") || i.includes("speaker"))
            return "speaker";
        if (i.includes("phone"))
            return "smartphone";
        if (i.includes("keyboard"))
            return "keyboard";
        if (i.includes("mouse"))
            return "mouse";
        if (i.includes("gaming") || i.includes("joystick"))
            return "sports_esports";
        if (i.includes("computer"))
            return "computer";
        if (i.includes("watch"))
            return "watch";
        return "bluetooth";
    }

    function hint(d: var): string {
        if (d.pairing)
            return I18n.t("Pairing…");
        if (d.state === BluetoothDeviceState.Connecting)
            return I18n.t("Connecting…");
        if (d.state === BluetoothDeviceState.Disconnecting)
            return I18n.t("Disconnecting…");
        if (d.connected)
            return d.batteryAvailable ? I18n.t("Connected") + " · " + Math.round(d.battery * 100) + "%" : I18n.t("Connected");
        if (d.paired || d.bonded)
            return I18n.t("Paired");
        return I18n.t("Click to pair");
    }

    Timer {
        id: statusTimer
        interval: 6000
        onTriggered: root.status = ""
    }

    // When pairing finishes: connect (or report the failure)
    Connections {
        target: root.pairingTarget
        function onPairingChanged(): void {
            const d = root.pairingTarget;
            if (!d || d.pairing)
                return;
            root.pairingTarget = null;
            if (d.paired || d.bonded) {
                d.connect();
                root.setStatus(I18n.t("Paired with ") + d.name, false);
            } else {
                root.setStatus(I18n.t("Could not pair with ") + d.name, true);
                Sounds.play("error-network");
                if (!Shell.controlCenterOpen && !Shell.personalizeOpen) Sounds.toast(I18n.t("Bluetooth"), root.status, "bluetooth-disabled");
            }
        }
    }

    // The search only runs while the Bluetooth page is open
    Connections {
        target: Shell
        function onBtPageChanged(): void {
            if (Shell.btPage)
                root.startScan();
            else
                root.stopScan();
        }
    }

    // If the adapter is turned on with the page open, start searching
    Connections {
        target: root.adapter
        function onEnabledChanged(): void {
            if (root.adapter.enabled && Shell.btPage)
                root.startScan();
        }
    }

    // Automation and tests: qs -c caelestia ipc call bt <function>
    IpcHandler {
        target: "bt"
        function scan(): void { root.startScan(); }
        function stop(): void { root.stopScan(); }
        function count(): int { return root.paired.length + root.nearby.length; }
        function status(): string { return root.status; }
    }
}
