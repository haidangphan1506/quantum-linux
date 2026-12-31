pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Estado de la red: Wi-Fi, cable y lista de redes visibles.
// Los datos vienen de iwd por D-Bus a través de `quantum-helper iwd` (rust/src/iwd.rs), que
// avisa con una línea JSON cuando algo cambia. La IP la pone systemd-networkd.
Singleton {
    id: root

    property bool available: false      // iwd en marcha
    property var device: null           // { name, mac, powered, scanning, state }
    property bool wired: false
    readonly property bool hasDevice: device !== null
    readonly property bool wifiEnabled: device?.powered ?? false
    readonly property string ifname: device?.name ?? ""
    readonly property var wifi: wifiEnabled ? (iwdNetworks.find(n => n.connected) ?? null) : null
    readonly property real strength: wifi?.signalStrength ?? 0
    readonly property bool online: wired || wifi !== null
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
        return strength > 0.66 ? "wifi" : strength > 0.33 ? "wifi_2_bar" : "wifi_1_bar";
    }

    function toggleWifi(): void {
        send({ cmd: "power", on: !wifiEnabled });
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

    // Redes que ve iwd: objetos netItem estables (se actualizan en vez de recrearse), así las
    // listas no rehacen sus filas con cada cambio de señal.
    property var iwdNetworks: []
    readonly property var networks: demo ? demoNetworks : (wifiEnabled ? iwdNetworks : [])

    property bool scanWanted: false     // hay una página Wi-Fi abierta
    readonly property bool scanning: device?.scanning ?? false
    property bool connecting: false
    property string pendingSsid: ""     // red que espera la contraseña
    property string password: ""
    property string status: ""          // mensaje para el usuario
    property bool statusError: false
    property var tracked: null          // red con la que se está conectando

    // Tipo de seguridad: "open", "psk" (WPA2/WPA3 personal), "enterprise", "wep" o "unknown".
    function securityKind(net: var): string {
        return net?.security ?? "unknown";
    }

    // Señal de la red en 0..100.
    function signalOf(net: var): int {
        return Math.round((net?.signalStrength ?? 0) * 100);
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

    // Mientras la página Wi-Fi está abierta se pide un escaneo cada 15 s.
    function startScan(): void {
        if (demo) {
            if (demoNetworks.length === 0)
                demoProc.exec(["cat", demoPath]);
            return;
        }
        scanWanted = true;
        refresh();
    }

    function stopScan(): void { scanWanted = false; }

    // Botón «actualizar».
    function refresh(): void {
        if (demo) {
            demoNetworks = [];
            demoProc.exec(["cat", demoPath]);
            return;
        }
        if (wifiEnabled && !connecting)
            send({ cmd: "scan" });
    }
    onWifiEnabledChanged: if (scanWanted) refresh()

    Timer {
        interval: 15000
        repeat: true
        running: root.scanWanted && root.wifiEnabled
        onTriggered: root.refresh()
    }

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
            ? I18n.t("Las redes empresariales necesitan un perfil en /var/lib/iwd")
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
        // WPA exige de 8 a 63 caracteres (64 si es la clave en hexadecimal)
        if (password.length < 8 || password.length > 64) {
            setStatus(I18n.t("La contraseña debe tener entre 8 y 63 caracteres"), true);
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
        send({ cmd: "connect", path: net.path, psk: psk });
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
        send({ cmd: "connect", path: net.path });
    }

    function disconnect(ssid: string): void {
        const net = find(ssid);
        if (!net)
            return;
        if (demo) {
            demoDisconnect(net.name);
            return;
        }
        send({ cmd: "disconnect" });
        setStatus(I18n.t("Desconectado de ") + net.name, false);
    }

    // Borra la red guardada (si está conectada, iwd también la desconecta).
    function forget(ssid: string): void {
        const net = find(ssid);
        if (!net)
            return;
        if (demo)
            demoDisconnect(net.name);
        else
            send({ cmd: "forget", path: net.path });
    }

    // iwd respondió a una orden de conexión.
    function onConnectResult(ok: bool, reason: string): void {
        const net = tracked;
        const ssid = net?.name ?? "";
        connecting = false;
        tracked = null;
        if (ok) {
            pendingSsid = "";
            setStatus(I18n.t("Conectado a ") + ssid, false);
            return;
        }
        switch (reason) {
        case "aborted":     // el usuario se desconectó o apagó el Wi-Fi mientras tanto
            setStatus("", false);
            return;
        case "need-password":
            pendingSsid = ssid;
            password = "";
            setStatus(I18n.t("Escribe la contraseña para conectarte"), false);
            return;
        case "bad-password":
            setStatus(I18n.t("La contraseña no es correcta o la señal es muy débil"), true);
            break;
        case "not-found":
            setStatus(I18n.t("La red ya no está disponible"), true);
            break;
        case "not-configured":
            setStatus(I18n.t("Las redes empresariales necesitan un perfil en /var/lib/iwd"), true);
            break;
        default:
            setStatus(I18n.t("No se pudo conectar a ") + ssid, true);
        }
        // Si la red pide contraseña, la dejamos lista para reintentar.
        if (net && securityKind(net) === "psk" && reason !== "not-found")
            pendingSsid = ssid;
        Sounds.play("error-network");
        if (!Shell.controlCenterOpen) Sounds.toast(I18n.t("Wi-Fi"), status, "network-error");
    }

    // ------------------------------------------------------------------
    // Puente con iwd (quantum-helper iwd): órdenes por stdin, estados por stdout
    // ------------------------------------------------------------------

    Component {
        id: netItem
        QtObject {
            property string path
            property string name
            property string security
            property real signalStrength
            property bool connected
            property bool known
        }
    }

    function send(cmd: var): void {
        if (bridge.running) {
            bridge.write(JSON.stringify(cmd) + "\n");
        } else if (cmd.cmd === "connect") {
            onConnectResult(false, "unavailable");
        }
    }

    function applyState(st: var): void {
        const old = {};
        for (const n of iwdNetworks)
            old[n.path] = n;
        const byPath = {};
        for (const n of st.networks) {
            const item = old[n.path] ?? netItem.createObject(null, { path: n.path, name: n.name });
            item.security = n.security;
            item.signalStrength = n.signal / 100;
            item.known = n.known;
            item.connected = n.connected;
            byPath[n.path] = item;
        }
        // Mismo conjunto y misma red conectada: se conserva el orden, para que las filas no salten.
        const first = st.networks[0];
        const same = iwdNetworks.length === st.networks.length
            && iwdNetworks.every(n => byPath[n.path])
            && (!first?.connected || iwdNetworks[0].path === first.path);
        if (!same)
            iwdNetworks = st.networks.map(n => byPath[n.path]);
        wired = st.wired;
        available = st.available;
        device = st.device;
    }

    function applyResult(r: var): void {
        if (r.op === "connect") {
            // una respuesta de otra red es de un intento que ya se sustituyó
            if (tracked?.path === r.path)
                onConnectResult(r.ok, r.reason);
        } else if (!r.ok && r.op !== "scan") {
            setStatus(I18n.t("No se pudo cambiar el Wi-Fi"), true);
        }
    }

    Process {
        id: bridge
        running: !root.demo
        stdinEnabled: true
        command: [Quickshell.shellDir + "/scripts/rust-run.sh", "quantum-helper", "iwd"]
        stdout: SplitParser {
            onRead: line => {
                let msg;
                try { msg = JSON.parse(line); } catch (e) { console.warn("net:", e); return; }
                if (msg.type === "state") root.applyState(msg);
                else if (msg.type === "result") root.applyResult(msg);
            }
        }
        onRunningChanged: {
            if (running || root.demo)
                return;
            // se cayó o no está compilado (scripts/rust-install.sh)
            root.applyState({ available: false, wired: false, device: null, networks: [] });
            if (root.connecting)
                root.onConnectResult(false, "unavailable");
            bridgeRestart.restart();
        }
    }
    Timer { id: bridgeRestart; interval: 5000; onTriggered: bridge.running = true }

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
                security: sec === "" ? "open" : "psk",
                connected: active,
                known: active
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
