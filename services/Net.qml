pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.services

// Network state: devices, Wi-Fi and list of visible networks.
// NetworkManager provides the networks through Quickshell (the same source the
// rest of the shell uses), so no nmcli or text parsing is needed.
Singleton {
    id: root

    readonly property var devices: Networking.devices.values
    readonly property var wifiDevice: devices.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property bool wired: devices.some(d => d.type === DeviceType.Wired && d.connected)
    readonly property bool wifiEnabled: Networking.wifiEnabled
    // Quickshell only lists networks with the scanner on; without it nmcli is used (nmNetworks).
    readonly property var wifi: !wifiEnabled ? null
        : (wifiDevice?.networks.values.find(n => n.connected) ?? nmNetworks.find(n => n.connected) ?? null)
    readonly property real strength: wifi?.signalStrength ?? 0
    readonly property bool online: wired || wifi !== null
    readonly property bool hasDevice: wifiDevice !== null
    readonly property string connectedName: demo ? demoConnected : (wifi?.name ?? "")

    // QUANTUM_DEMO_WIFI replaces the network name in screenshots and videos
    readonly property string demoName: Quickshell.env("QUANTUM_DEMO_WIFI") ?? ""
    readonly property string label: {
        if (wired)
            return I18n.t("Ethernet");
        if (demo)
            return demoConnected || demoName || I18n.t("No connection");
        if (wifi)
            return demoName || wifi.name;
        return wifiEnabled ? I18n.t("No connection") : I18n.t("Wi-Fi off");
    }
    readonly property string icon: {
        if (wired)
            return "lan";
        if (!wifiEnabled)
            return "wifi_off";
        if (!wifi)
            return "wifi_find";
        // signalStrength may come in 0..1 or 0..100 depending on the backend
        const s = strength > 1 ? strength / 100 : strength;
        return s > 0.66 ? "wifi" : s > 0.33 ? "wifi_2_bar" : "wifi_1_bar";
    }

    function toggleWifi(): void {
        Networking.wifiEnabled = !Networking.wifiEnabled;
    }

    // ------------------------------------------------------------------
    // Network list
    // ------------------------------------------------------------------

    // Demo mode (tests and screenshots only): QUANTUM_DEMO_WIFI_LIST=<file> with
    // one network per line: "SSID | signal | security | connected". With this you
    // can test the list without touching the machine's real network.
    readonly property string demoPath: Quickshell.env("QUANTUM_DEMO_WIFI_LIST") ?? ""
    readonly property bool demo: demoPath !== ""
    property var demoNetworks: []
    property string demoConnected: ""

    // Networks NetworkManager sees. They only appear while the scanner is active.
    readonly property var qsNetworks: wifiDevice?.networks.values ?? []
    readonly property var networks: demo ? demoNetworks : (qsNetworks.length > 0 ? qsNetworks : (wifiEnabled ? nmNetworks : []))

    property bool scanning: false
    property bool connecting: false
    property string pendingSsid: ""     // network waiting for the password
    property string password: ""
    property string status: ""          // message for the user
    property bool statusError: false
    property var tracked: null          // network being connected to

    // Security type: "open", "psk", "enterprise", "wep" or "unknown".
    function securityKind(net: var): string {
        const sec = net?.security ?? WifiSecurityType.Unknown;
        if (sec === WifiSecurityType.Open || sec === WifiSecurityType.Owe)
            return "open";
        if (sec === WifiSecurityType.WpaPsk || sec === WifiSecurityType.Wpa2Psk || sec === WifiSecurityType.Sae)
            return "psk";
        if (sec === WifiSecurityType.Wpa2Eap || sec === WifiSecurityType.WpaEap || sec === WifiSecurityType.Leap)
            return "enterprise";
        if (sec === WifiSecurityType.StaticWep || sec === WifiSecurityType.DynamicWep)
            return "wep";
        return "unknown";
    }

    // Network signal in 0..100 (NetworkManager gives it in 0..1).
    function signalOf(net: var): int {
        const s = net?.signalStrength ?? 0;
        return Math.round(s > 1 ? s : s * 100);
    }

    function find(ssid: string): var {
        for (const n of networks) {
            if (n.name === ssid)
                return n;
        }
        return null;
    }

    function setStatus(msg: string, error: bool): void {
        status = msg;
        statusError = error;
    }

    // ------------------------------------------------------------------
    // Scanner
    // ------------------------------------------------------------------

    // Turns the scanner on: that is what makes NetworkManager list networks.
    function startScan(): void {
        if (demo) {
            if (demoNetworks.length === 0)
                demoProc.exec(["cat", demoPath]);
            return;
        }
        const dev = wifiDevice;
        if (!dev)
            return;
        stopScanTimer.stop();
        dev.scannerEnabled = true;
        scanning = true;
        nmRefresh();
    }

    function stopScan(): void {
        const dev = wifiDevice;
        if (!dev || demo)
            return;
        dev.scannerEnabled = false;
        scanning = false;
    }

    // Turning the scanner off on leaving the Wi-Fi page makes NetworkManager empty the list right
    // while the rows are being destroyed (~0.5 s of CPU). It is deferred; startScan() cancels it.
    function stopScanLater(): void { stopScanTimer.restart(); }
    Timer { id: stopScanTimer; interval: 4000; onTriggered: root.stopScan() }

    // "Refresh" button: requests a new scan from NetworkManager and restarts the scanner
    // (if already on, startScan() would do nothing).
    function refresh(): void {
        if (demo) {
            demoNetworks = [];
            demoProc.exec(["cat", demoPath]);
            return;
        }
        const dev = wifiDevice;
        if (!dev || !wifiEnabled)
            return;
        Quickshell.execDetached(["nmcli", "device", "wifi", "rescan"]);
        nmRefreshTimer.restart();
        stopScanTimer.stop();
        dev.scannerEnabled = false;
        scanning = false;
        restartScanTimer.restart();
    }
    Timer { id: restartScanTimer; interval: 300; onTriggered: root.startScan() }

    // ------------------------------------------------------------------
    // Connection
    // ------------------------------------------------------------------

    // Click on a network: connects if possible; if it needs a password, waits for it.
    function select(ssid: string): void {
        const net = find(ssid);
        if (!net) {
            setStatus(I18n.t("The network is no longer available"), true);
            return;
        }
        if (net.connected === true) {
            disconnect(ssid);
            return;
        }
        const kind = securityKind(net);
        if (kind === "open" || net.known === true) {
            connect(net);
            return;
        }
        if (kind === "psk") {
            pendingSsid = ssid;
            password = "";
            setStatus("", false);
            return;
        }
        setStatus(kind === "enterprise"
            ? I18n.t("Enterprise networks are set up in the connection editor")
            : I18n.t("This network cannot be connected from here"), true);
    }

    // Connects with the typed password.
    function connectPending(): void {
        const net = find(pendingSsid);
        if (!net) {
            pendingSsid = "";
            return;
        }
        if (password.trim() === "") {
            setStatus(I18n.t("Enter the network password"), true);
            return;
        }
        if (demo) {
            demoConnect(net.name);
            return;
        }
        const psk = password;
        password = "";
        tracked = net;
        connecting = true;
        setStatus(I18n.t("Connecting to ") + net.name + "…", false);
        net.connectWithPsk(psk);
    }

    function cancelPending(): void {
        pendingSsid = "";
        password = "";
    }

    function connect(net: var): void {
        if (demo) {
            demoConnect(net.name);
            return;
        }
        tracked = net;
        connecting = true;
        setStatus(I18n.t("Connecting to ") + net.name + "…", false);
        net.connect();
    }

    function disconnect(ssid: string): void {
        const net = find(ssid);
        if (!net)
            return;
        if (demo) {
            demoDisconnect(net.name);
            return;
        }
        net.disconnect();
        setStatus(I18n.t("Disconnected from ") + net.name, false);
    }

    // NetworkManager reported that the connection failed.
    function onFailed(reason: int): void {
        connecting = false;
        const net = tracked;
        const ssid = net?.name ?? pendingSsid;
        switch (reason) {
        case ConnectionFailReason.NoSecrets:
            pendingSsid = ssid;
            password = "";
            setStatus(I18n.t("Enter the password to connect"), false);
            return;
        case ConnectionFailReason.WifiAuthTimeout:
            setStatus(I18n.t("The password is wrong or the signal is too weak"), true);
            break;
        case ConnectionFailReason.WifiNetworkLost:
            setStatus(I18n.t("The network is no longer available"), true);
            break;
        case ConnectionFailReason.WifiClientDisconnected:
            setStatus(I18n.t("Lost connection to the network"), true);
            break;
        case ConnectionFailReason.WifiClientFailed:
            setStatus(I18n.t("Could not connect to the network"), true);
            break;
        default:
            setStatus(I18n.t("Could not connect to ") + ssid, true);
        }
        // If the network needs a password, leave it ready to retry.
        if (net && securityKind(net) === "psk")
            pendingSsid = ssid;
        Sounds.play("error-network");
        if (!Shell.controlCenterOpen) Sounds.toast(I18n.t("Wi-Fi"), status, "network-error");
    }

    // ------------------------------------------------------------------
    // nmcli: state and network list without depending on Quickshell's scanner
    // ------------------------------------------------------------------

    property var nmNetworks: []

    // Fields of `nmcli -t`: separated by ":" and the ":" in the SSID come as "\:".
    function nmSplit(line: string): var {
        const out = [];
        let cur = "";
        for (let i = 0; i < line.length; i++) {
            const c = line[i];
            if (c === "\\" && i + 1 < line.length)
                cur += line[++i];
            else if (c === ":") {
                out.push(cur);
                cur = "";
            } else
                cur += c;
        }
        out.push(cur);
        return out;
    }

    function nmSecurity(sec: string): int {
        if (sec === "" || sec === "--")
            return WifiSecurityType.Open;
        if (sec.includes("802.1X"))
            return WifiSecurityType.Wpa2Eap;
        if (sec.includes("SAE") || sec.includes("WPA3"))
            return WifiSecurityType.Sae;
        if (sec.includes("WEP"))
            return WifiSecurityType.StaticWep;
        return WifiSecurityType.Wpa2Psk;
    }

    function parseNm(text: string): var {
        const parts = text.split("\n===\n");
        const known = new Set();
        for (const raw of (parts[1] ?? "").split("\n")) {
            const f = nmSplit(raw);
            if (f[1] === "802-11-wireless")
                known.add(f[0]);
        }
        const best = {};
        for (const raw of parts[0].split("\n")) {
            if (!raw)
                continue;
            const f = nmSplit(raw);
            const name = f[1] ?? "";
            if (!name)
                continue;
            const active = f[0] === "*";
            const signal = parseInt(f[2]) || 0;
            const prev = best[name];
            if (prev && (prev.connected || (!active && prev.signalStrength * 100 >= signal)))
                continue;
            best[name] = {
                name: name,
                signalStrength: signal / 100,
                security: nmSecurity(f[3] ?? ""),
                connected: active,
                known: known.has(name),
                connect: function() { root.nmConnect(this.name, ""); },
                connectWithPsk: function(psk) { root.nmConnect(this.name, psk); },
                disconnect: function() { root.nmDisconnect(this.name); }
            };
        }
        return Object.values(best).sort((a, b) => b.signalStrength - a.signalStrength);
    }

    function nmRefresh(): void {
        if (demo || nmProc.running || !wifiEnabled)
            return;
        nmProc.exec(["sh", "-c",
            "nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list --rescan no; echo; echo ===; nmcli -t -f NAME,TYPE con show"]);
    }

    function nmConnect(ssid: string, psk: string): void {
        const cmd = ["nmcli", "device", "wifi", "connect", ssid];
        if (psk !== "")
            cmd.push("password", psk);
        nmConnectProc.exec(cmd);
    }

    function nmDisconnect(ssid: string): void {
        Quickshell.execDetached(["nmcli", "connection", "down", "id", ssid]);
        nmRefreshTimer.restart();
    }

    Timer {
        id: nmPollTimer
        interval: 10000
        repeat: true
        running: !root.demo && root.wifiEnabled && root.hasDevice
        triggeredOnStart: true
        onTriggered: root.nmRefresh()
    }
    Timer { id: nmRefreshTimer; interval: 1500; onTriggered: root.nmRefresh() }

    Process {
        id: nmProc
        stdout: StdioCollector {
            id: nmOut
            waitForEnd: true
        }
        onExited: code => {
            if (code === 0)
                root.nmNetworks = root.parseNm(nmOut.text);
        }
    }

    Process {
        id: nmConnectProc
        stderr: StdioCollector {
            id: nmConnectErr
            waitForEnd: true
        }
        onExited: code => {
            root.connecting = false;
            if (code === 0) {
                root.pendingSsid = "";
                root.setStatus(I18n.t("Connected to ") + (root.tracked?.name ?? ""), false);
            } else {
                const bad = /secrets|password/i.test(nmConnectErr.text);
                if (bad && root.tracked)
                    root.pendingSsid = root.tracked.name;
                root.setStatus(I18n.t("Could not connect to ") + (root.tracked?.name ?? ""), true);
            }
            root.nmRefresh();
        }
    }

    // ------------------------------------------------------------------
    // Demo mode
    // ------------------------------------------------------------------

    // File format: "SSID | signal | security | connected" (one per line).
    function parseDemo(text: string): var {
        const out = [];
        for (const raw of text.split("\n")) {
            const line = raw.trim();
            if (!line || line.startsWith("#"))
                continue;
            const f = line.split("|").map(s => s.trim());
            const name = f[0] ?? "";
            if (!name)
                continue;
            const signal = Math.max(0, Math.min(100, parseInt(f[1]) || 0));
            const sec = (f[2] ?? "").toUpperCase();
            const active = (f[3] ?? "").toLowerCase().startsWith("s");
            out.push({
                name: name,
                signalStrength: signal / 100,
                security: sec === "" ? WifiSecurityType.Open
                    : (sec === "WPA3" ? WifiSecurityType.Sae : WifiSecurityType.Wpa2Psk),
                connected: active,
                known: active,
                connect: function() { root.demoConnect(this.name); },
                connectWithPsk: function() { root.demoConnect(this.name); }
            });
        }
        return out;
    }

    function demoConnect(ssid: string): void {
        demoConnected = ssid;
        demoNetworks = demoNetworks.map(n => {
            const copy = Object.assign({}, n);
            copy.connected = n.name === ssid;
            copy.known = copy.connected;
            return copy;
        });
        pendingSsid = "";
        password = "";
        setStatus(I18n.t("Connected to ") + ssid, false);
    }

    function demoDisconnect(ssid: string): void {
        demoConnected = "";
        demoNetworks = demoNetworks.map(n => {
            const copy = Object.assign({}, n);
            copy.connected = false;
            copy.known = false;
            return copy;
        });
        setStatus(I18n.t("Disconnected from ") + ssid, false);
    }

    // ------------------------------------------------------------------

    // The scanner only works while the Wi-Fi page is open.
    Connections {
        target: Shell
        function onWifiPageChanged(): void {
            if (Shell.wifiPage)
                root.startScan();
            else
                root.stopScan();
        }
    }

    // Notices of the network being connected to
    Connections {
        target: root.tracked
        function onStateChanged(): void {
            const net = root.tracked;
            if (!net)
                return;
            if (net.state === ConnectionState.Connected) {
                root.connecting = false;
                root.pendingSsid = "";
                root.setStatus(I18n.t("Connected to ") + net.name, false);
            } else if (net.state === ConnectionState.Disconnected) {
                root.connecting = false;
            }
        }
        function onConnectionFailed(reason: int): void {
            root.onFailed(reason);
        }
    }

    // Reading the demo list
    Process {
        id: demoProc
        stdout: StdioCollector {
            id: demoOut
            waitForEnd: true
        }
        stderr: StdioCollector {
            id: demoErr
            waitForEnd: true
        }
        onExited: code => {
            if (code !== 0) {
                root.demoNetworks = [];
                root.setStatus(I18n.t("Could not read the test network list"), true);
                return;
            }
            root.demoNetworks = root.parseDemo(demoOut.text);
        }
    }

    // Automation and tests: qs -c quantum ipc call net <function>
    IpcHandler {
        target: "net"
        function scan(): void { root.startScan(); }
        function stop(): void { root.stopScan(); }
        function select(ssid: string): void { root.select(ssid); }
        function password(text: string): void { root.password = text; }
        function connect(): void { root.connectPending(); }
        function cancel(): void { root.cancelPending(); }
        function count(): int { return root.networks.length; }
        function status(): string { return root.status; }
    }
}
