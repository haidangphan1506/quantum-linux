pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Vigila los servicios de los que depende Quantum (red, Bluetooth, audio, portapapeles).
// Si uno pasa de «activo» a «parado» o «fallido», suena error-service y sale un toast;
// si vuelve a estar activo, suena recovered. Solo avisa, no reinicia nada.
Singleton {
    id: root

    // scope: "system" (systemctl), "user" (systemctl --user) o "proc" (pgrep -f match)
    readonly property var watched: [
        { scope: "system", unit: "NetworkManager", label: I18n.t("Red (NetworkManager)"), icon: "network-error" },
        { scope: "system", unit: "bluetooth", label: I18n.t("Bluetooth"), icon: "bluetooth-disabled" },
        { scope: "user", unit: "pipewire", label: I18n.t("Audio (PipeWire)"), icon: "audio-card" },
        { scope: "user", unit: "wireplumber", label: I18n.t("Audio (WirePlumber)"), icon: "audio-card" },
        { scope: "proc", match: "[w]l-paste --watch", label: I18n.t("Portapapeles"), icon: "edit-paste" },
    ]

    property var state: ({})      // etiqueta -> active | inactive | failed | missing
    property var _down: ({})      // etiqueta -> true mientras está caído (para avisar al volver)

    // Cada 30 s. Shell.qml lo llama al arrancar para empezar a vigilar.
    function check(): void { if (!probe.running) probe.running = true; }
    Timer { interval: 30000; running: true; repeat: true; onTriggered: root.check() }

    // Una sola llamada a systemctl por ámbito (systemctl show) en vez de dos por unidad
    function script(): string {
        // una sola llamada a systemctl por ámbito: «unidad|LoadState|ActiveState» por servicio
        const show = scope => {
            const units = root.watched.filter(w => w.scope === scope).map(w => w.unit + ".service");
            return "systemctl " + (scope === "user" ? "--user " : "") + "show -p Id,LoadState,ActiveState " + units.join(" ") + " 2>/dev/null; echo";
        };
        const procs = root.watched.filter(w => w.scope === "proc")
            .map(w => "pgrep -f '" + w.match + "' >/dev/null && echo 'proc|" + w.match + "|active' || echo 'proc|" + w.match + "|inactive'");
        return [show("system"), show("user")].concat(procs).join("; ");
    }

    // salida de script() → { unidad o match: estado }
    function parse(text: string): var {
        const res = {};
        for (const block of text.split("\n\n")) {
            const v = {};
            for (const line of block.split("\n")) {
                const p = line.trim().split("|");
                if (p[0] === "proc" && p.length === 3) { res[p[1]] = p[2]; continue; }
                const eq = line.indexOf("=");
                if (eq > 0) v[line.slice(0, eq)] = line.slice(eq + 1).trim();
            }
            if (v.Id) res[v.Id.replace(/\.service$/, "")] = v.LoadState === "not-found" ? "missing" : v.ActiveState;
        }
        return res;
    }

    Process {
        id: probe
        command: ["sh", "-c", root.script()]
        stdout: StdioCollector {
            onStreamFinished: {
                const next = Object.assign({}, root.state);
                const now = root.parse(text);
                for (const w of root.watched) {
                    const st = now[w.unit ?? w.match];
                    if (!st) continue;
                    const prev = next[w.unit ?? w.match];
                    next[w.unit ?? w.match] = st;
                    if (st === "missing") continue;
                    const ok = st === "active";
                    if (prev === undefined) {
                        // primera lectura: solo avisa si ya está fallido (parado puede ser normal)
                        if (st === "failed") root.report(w, st);
                    } else if (prev === "active" && !ok) {
                        root.report(w, st);
                    } else if (prev !== "active" && ok && root._down[w.unit ?? w.match]) {
                        root.recovered(w);
                    }
                    root._down[w.unit ?? w.match] = !ok && (prev === "active" || st === "failed" || root._down[w.unit ?? w.match]);
                }
                root.state = next;
            }
        }
    }

    function hint(w: var): string {
        if (w.scope === "proc") return I18n.t("Revisa que esté en marcha.");
        return "systemctl" + (w.scope === "user" ? " --user" : "") + " restart " + w.unit;
    }

    function report(w: var, st: string): void {
        const title = w.label + (st === "failed" ? I18n.t(" falló") : I18n.t(" se detuvo"));
        Sounds.play("error-service");
        Sounds.toast(I18n.t("Servicio con error"), title + ". " + hint(w), "dialog-error");
    }

    function recovered(w: var): void {
        root._down[w.unit ?? w.match] = false;
        Sounds.play("recovered");
        Sounds.toast(I18n.t("Servicio recuperado"), w.label + I18n.t(" volvió a funcionar."), "dialog-information");
    }

    // Pruebas: qs -c caelestia ipc call health status
    IpcHandler {
        target: "health"
        function check(): void { root.check(); }
        function status(): string { return JSON.stringify(root.state); }
    }
}