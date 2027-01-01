pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Vigila los servicios de los que depende Quantum (red, Bluetooth, audio, portapapeles).
// Los datos vienen del tema «health» de quantumd (systemd por D-Bus, solo cuando algo cambia).
// Si uno pasa de «activo» a «parado» o «fallido», suena error-service y sale un toast;
// si vuelve a estar activo, suena recovered. Solo avisa, no reinicia nada.
Singleton {
    id: root

    // scope: "system" (systemctl), "user" (systemctl --user) o "proc" (pgrep -f match)
    readonly property var watched: [
        { scope: "system", unit: "iwd", label: I18n.t("Red (iwd)"), icon: "network-error" },
        { scope: "system", unit: "bluetooth", label: I18n.t("Bluetooth"), icon: "bluetooth-disabled" },
        { scope: "user", unit: "pipewire", label: I18n.t("Audio (PipeWire)"), icon: "audio-card" },
        { scope: "user", unit: "wireplumber", label: I18n.t("Audio (WirePlumber)"), icon: "audio-card" },
        { scope: "proc", match: "wl-paste --watch", label: I18n.t("Portapapeles"), icon: "edit-paste" },
    ]

    property var state: ({})      // etiqueta -> active | inactive | failed | missing
    property var _down: ({})      // etiqueta -> true mientras está caído (para avisar al volver)

    // Sin trabajo al arrancar: el tema se suscribe al crearse este objeto (llamar para crearlo).
    function init(): void { }

    DaemonTopic {
        topic: "health"
        onReceived: d => root.apply(d)
    }

    // d → { unidad o proceso: estado }; solo llega completo cuando algo cambia
    function apply(now: var): void {
        const next = Object.assign({}, root.state);
        for (const w of root.watched) {
            const key = w.unit ?? w.match;
            const st = now[key];
            if (!st) continue;
            const prev = next[key];
            next[key] = st;
            if (st === "missing") continue;
            const ok = st === "active";
            if (prev === undefined) {
                // primera lectura: solo avisa si ya está fallido (parado puede ser normal)
                if (st === "failed") root.report(w, st);
            } else if (prev === "active" && !ok) {
                root.report(w, st);
            } else if (prev !== "active" && ok && root._down[key]) {
                root.recovered(w);
            }
            root._down[key] = !ok && (prev === "active" || st === "failed" || root._down[key]);
        }
        root.state = next;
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

    // quantumd se revisa por la conexión del shell, no por systemd: avisa si lleva 10 s sin
    // responder a quien lo usa (un reinicio de 1 s no cuenta).
    readonly property var daemon: ({ scope: "user", unit: "quantumd", label: "quantumd", icon: "dialog-error" })

    function daemonState(st: string): void {
        root.state = Object.assign({}, root.state, { quantumd: st });
    }

    Timer {
        interval: 10000
        repeat: true
        running: !Daemon.connected
        onTriggered: {
            if (root._down.quantumd || Object.keys(Daemon.topics).length === 0)
                return;
            root._down.quantumd = true;
            root.daemonState("inactive");
            root.report(root.daemon, "inactive");
        }
    }

    Connections {
        target: Daemon
        function onConnectedChanged(): void {
            if (!Daemon.connected)
                return;
            root.daemonState("active");
            if (root._down.quantumd)
                root.recovered(root.daemon);
        }
    }

    // Pruebas: qs -c caelestia ipc call health status
    IpcHandler {
        target: "health"
        function status(): string { return JSON.stringify(root.state); }
    }
}