pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Watches the services Quantum depends on (network, Bluetooth, audio, clipboard).
// If one goes from "active" to "stopped" or "failed", error-service plays and a toast appears;
// if it becomes active again, recovered plays. Only notifies, restarts nothing.
Singleton {
    id: root

    // scope: "system" (systemctl), "user" (systemctl --user) o "proc" (pgrep -f match)
    readonly property var watched: [
        { scope: "system", unit: "NetworkManager", label: I18n.t("Network (NetworkManager)"), icon: "network-error" },
        { scope: "system", unit: "bluetooth", label: I18n.t("Bluetooth"), icon: "bluetooth-disabled" },
        { scope: "user", unit: "pipewire", label: I18n.t("Audio (PipeWire)"), icon: "audio-card" },
        { scope: "user", unit: "wireplumber", label: I18n.t("Audio (WirePlumber)"), icon: "audio-card" },
        { scope: "proc", match: "[w]l-paste --watch", label: I18n.t("Clipboard"), icon: "edit-paste" },
    ]

    property var state: ({})      // label -> active | inactive | failed | missing
    property var _down: ({})      // label -> true while down (to notify when it returns)

    // Every 10 s. Shell.qml calls it at startup to begin watching.
    function check(): void { if (!probe.running) probe.running = true; }
    Timer { interval: 10000; running: true; repeat: true; onTriggered: root.check() }

    function script(): string {
        return root.watched.map((w, i) => {
            if (w.scope === "proc")
                return "pgrep -f '" + w.match + "' >/dev/null && echo " + i + "'|'active || echo " + i + "'|'inactive";
            const sc = w.scope === "user" ? "systemctl --user" : "systemctl";
            return "if [ -n \"$(" + sc + " list-unit-files " + w.unit + ".service --no-legend 2>/dev/null)\" ]; then echo " + i + "'|'$(" + sc + " is-active " + w.unit + " 2>/dev/null); else echo " + i + "'|'missing; fi";
        }).join("; ");
    }

    Process {
        id: probe
        command: ["sh", "-c", root.script()]
        stdout: StdioCollector {
            onStreamFinished: {
                const next = Object.assign({}, root.state);
                for (const line of text.split("\n")) {
                    const parts = line.trim().split("|");
                    const w = root.watched[parseInt(parts[0])];
                    const st = parts[1];
                    if (!w || !st) continue;
                    const prev = next[w.unit ?? w.match];
                    next[w.unit ?? w.match] = st;
                    if (st === "missing") continue;
                    const ok = st === "active";
                    if (prev === undefined) {
                        // first reading: only notify if already failed (stopped may be normal)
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
        if (w.scope === "proc") return I18n.t("Check that it is running.");
        return "systemctl" + (w.scope === "user" ? " --user" : "") + " restart " + w.unit;
    }

    function report(w: var, st: string): void {
        const title = w.label + (st === "failed" ? I18n.t(" failed") : I18n.t(" stopped"));
        Sounds.play("error-service");
        Sounds.toast(I18n.t("Service error"), title + ". " + hint(w), "dialog-error");
    }

    function recovered(w: var): void {
        root._down[w.unit ?? w.match] = false;
        Sounds.play("recovered");
        Sounds.toast(I18n.t("Service recovered"), w.label + I18n.t(" is working again."), "dialog-information");
    }

    // Tests: qs -c caelestia ipc call health status
    IpcHandler {
        target: "health"
        function check(): void { root.check(); }
        function status(): string { return JSON.stringify(root.state); }
    }
}
