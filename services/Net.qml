pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.services

// Estado de la red: dispositivos, Wi-Fi y lista de redes visibles.
// Las redes las da NetworkManager a través de Quickshell (el mismo origen que
// usa el resto del shell), así que no hace falta nmcli ni analizar texto.
Singleton {
    id: root

    readonly property var devices: Networking.devices.values
    readonly property var wifiDevice: devices.find(d => d.type === DeviceType.Wifi) ?? null
    readonly property bool wired: devices.some(d => d.type === DeviceType.Wired && d.connected)
    readonly property bool wifiEnabled: Networking.wifiEnabled
    // Quickshell solo lista redes con el escáner encendido; sin él se usa nmcli (nmNetworks).
    readonly property var wifi: !wifiEnabled ? null
        : (wifiDevice?.networks.values.find(n => n.connected) ?? nmNetworks.find(n => n.connected) ?? null)
    readonly property real strength: wifi?.signalStrength ?? 0
    readonly property bool online: wired || wifi !== null
    readonly property bool hasDevice: wifiDevice !== null
    readonly property string connectedName: demo ? demoConnected : (wifi?.name ?? "")

    // QUANTUM_DEMO_WIFI reemplaza el nombre de la red en capturas y videos
    readonly property string demoName: Quickshell.env("QUANTUM_DEMO_WIFI") ?? ""
    readonly property string label: {
        if (wired)
            return I18n.t("Cable");
        if (demo)
            return demoConnected || demoName || I18n.t("Sin conexión");
        if (wifi)
            return demoName || wifi.name;
        return wifiEnabled ? I18n.t("Sin conexión") : I18n.t("Wi-Fi apagado");
    }
    readonly property string icon: {
        if (wired)
            return "lan";
        if (!wifiEnabled)
            return "wifi_off";
        if (!wifi)
            return "wifi_find";
        // signalStrength puede venir en 0..1 o 0..100 según el backend
        const s = strength > 1 ? strength / 100 : strength;
        return s > 0.66 ? "wifi" : s > 0.33 ? "wifi_2_bar" : "wifi_1_bar";
    }

    function toggleWifi(): void {
        Networking.wifiEnabled = !Networking.wifiEnabled;
    }

    // ------------------------------------------------------------------
    // Lista de redes
    // ------------------------------------------------------------------

    // Modo demo (solo pruebas y capturas): QUANTUM_DEMO_WIFI_LIST=<archivo> con
    // una red por línea: "SSID | señal | seguridad | conectada". Con esto se
    // puede probar la lista sin tocar la red real del equipo.
    readonly property string demoPath: Quickshell.env("QUANTUM_DEMO_WIFI_LIST") ?? ""
    readonly property bool demo: demoPath !== ""
    property var demoNetworks: []
    property string demoConnected: ""

    // Redes que ve NetworkManager. Solo aparecen mientras el escáner está activo.
    readonly property var qsNetworks: wifiDevice?.networks.values ?? []
    readonly property var networks: demo ? demoNetworks : (qsNetworks.length > 0 ? qsNetworks : (wifiEnabled ? nmNetworks : []))

    property bool scanning: false
    property bool connecting: false
    property string pendingSsid: ""     // red que espera la contraseña
    property string password: ""
    property string status: ""          // mensaje para el usuario
    property bool statusError: false
    property var tracked: null          // red con la que se está conectando

    // Tipo de seguridad: "open", "psk", "enterprise", "wep" o "unknown".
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

    // Señal de la red en 0..100 (NetworkManager la da en 0..1).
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
    // Escáner
    // ------------------------------------------------------------------

    // Enciende el escáner: es lo que hace que NetworkManager liste las redes.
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

    // Apagar el escáner al salir de la página Wi-Fi hace que NetworkManager vacíe la lista justo
    // mientras se destruyen las filas (~0,5 s de CPU). Se difiere; startScan() lo cancela.
    function stopScanLater(): void { stopScanTimer.restart(); }
    Timer { id: stopScanTimer; interval: 4000; onTriggered: root.stopScan() }

    // Botón «actualizar»: pide un escaneo nuevo a NetworkManager y reinicia el escáner
    // (si ya estaba encendido, startScan() no haría nada).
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
    // Conexión
    // ------------------------------------------------------------------

    // Clic en una red: se conecta si se puede; si pide contraseña, la espera.
    function select(ssid: string): void {
        const net = find(ssid);
        if (!net) {
            setStatus(I18n.t("La red ya no está disponible"), true);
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
            ? I18n.t("Las redes empresariales se configuran en el editor de conexiones")
            : I18n.t("Esta red no se puede conectar desde aquí"), true);
    }

    // Conecta con la contraseña escrita.
    function connectPending(): void {
        const net = find(pendingSsid);
        if (!net) {
            pendingSsid = "";
            return;
        }
        if (password.trim() === "") {
            setStatus(I18n.t("Escribe la contraseña de la red"), true);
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
        setStatus(I18n.t("Conectando a ") + net.name + "…", false);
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
        setStatus(I18n.t("Conectando a ") + net.name + "…", false);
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
        setStatus(I18n.t("Desconectado de ") + net.name, false);
    }

    // NetworkManager avisó de que la conexión falló.
    function onFailed(reason: int): void {
        connecting = false;
        const net = tracked;
        const ssid = net?.name ?? pendingSsid;
        switch (reason) {
        case ConnectionFailReason.NoSecrets:
            pendingSsid = ssid;
            password = "";
            setStatus(I18n.t("Escribe la contraseña para conectarte"), false);
            return;
        case ConnectionFailReason.WifiAuthTimeout:
            setStatus(I18n.t("La contraseña no es correcta o la señal es muy débil"), true);
            break;
        case ConnectionFailReason.WifiNetworkLost:
            setStatus(I18n.t("La red ya no está disponible"), true);
            break;
        case ConnectionFailReason.WifiClientDisconnected:
            setStatus(I18n.t("Se perdió la conexión con la red"), true);
            break;
        case ConnectionFailReason.WifiClientFailed:
            setStatus(I18n.t("No se pudo conectar a la red"), true);
            break;
        default:
            setStatus(I18n.t("No se pudo conectar a ") + ssid, true);
        }
        // Si la red pide contraseña, la dejamos lista para reintentar.
        if (net && securityKind(net) === "psk")
            pendingSsid = ssid;
        Sounds.play("error-network");
        if (!Shell.controlCenterOpen) Sounds.toast(I18n.t("Wi-Fi"), status, "network-error");
    }

    // ------------------------------------------------------------------
    // nmcli: estado y lista de redes sin depender del escáner de Quickshell
    // ------------------------------------------------------------------

    property var nmNetworks: []

    // Campos de `nmcli -t`: separados por ":" y los ":" del SSID vienen como "\:".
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
                root.setStatus(I18n.t("Conectado a ") + (root.tracked?.name ?? ""), false);
            } else {
                const bad = /secrets|password/i.test(nmConnectErr.text);
                if (bad && root.tracked)
                    root.pendingSsid = root.tracked.name;
                root.setStatus(I18n.t("No se pudo conectar a ") + (root.tracked?.name ?? ""), true);
            }
            root.nmRefresh();
        }
    }

    // ------------------------------------------------------------------
    // Modo demo
    // ------------------------------------------------------------------

    // Formato del archivo: "SSID | señal | seguridad | conectada" (una por línea).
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
        setStatus(I18n.t("Conectado a ") + ssid, false);
    }

    function demoDisconnect(ssid: string): void {
        demoConnected = "";
        demoNetworks = demoNetworks.map(n => {
            const copy = Object.assign({}, n);
            copy.connected = false;
            copy.known = false;
            return copy;
        });
        setStatus(I18n.t("Desconectado de ") + ssid, false);
    }

    // ------------------------------------------------------------------

    // El escáner solo funciona mientras la página de Wi-Fi está abierta.
    Connections {
        target: Shell
        function onWifiPageChanged(): void {
            if (Shell.wifiPage)
                root.startScan();
            else
                root.stopScan();
        }
    }

    // Avisos de la red con la que se está conectando
    Connections {
        target: root.tracked
        function onStateChanged(): void {
            const net = root.tracked;
            if (!net)
                return;
            if (net.state === ConnectionState.Connected) {
                root.connecting = false;
                root.pendingSsid = "";
                root.setStatus(I18n.t("Conectado a ") + net.name, false);
            } else if (net.state === ConnectionState.Disconnected) {
                root.connecting = false;
            }
        }
        function onConnectionFailed(reason: int): void {
            root.onFailed(reason);
        }
    }

    // Lectura de la lista de demostración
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
                root.setStatus(I18n.t("No se pudo leer la lista de redes de prueba"), true);
                return;
            }
            root.demoNetworks = root.parseDemo(demoOut.text);
        }
    }

    // Automatización y pruebas: qs -c quantum ipc call net <función>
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
