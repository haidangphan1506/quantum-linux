pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services

// Tiempo de uso: cada 10 s suma a la app con foco (no cuenta bloqueado ni ausente).
// Se guarda solo en este equipo, 30 días, y solo si está activado en Privacidad.
Singleton {
    id: root

    property var days: ({})        // { "2026-01-31": { "<appId>": segundos } }
    property bool loaded: false

    function dayKey(date: var): string { return Qt.formatDate(date, "yyyy-MM-dd"); }
    function init(): void {}
    function clear(): void {
        days = {};
        file.setText("{}");
    }
    function tick(): void {
        const app = ToplevelManager.activeToplevel?.appId ?? "";
        if (!loaded || !app || Shell.locked || Shell.away) return;
        const all = Object.assign({}, days), key = dayKey(new Date());
        const today = Object.assign({}, all[key] ?? {});
        today[app] = (today[app] ?? 0) + 10;
        all[key] = today;
        for (const k of Object.keys(all).sort().slice(0, -30)) delete all[k];
        days = all;
    }

    Timer { interval: 10000; repeat: true; running: Settings.privacy.screenTime; onTriggered: root.tick() }
    Timer { interval: 60000; repeat: true; running: Settings.privacy.screenTime; onTriggered: file.setText(JSON.stringify(root.days)) }

    Process { running: true; command: ["sh", "-c", "mkdir -p \"${XDG_STATE_HOME:-$HOME/.local/state}/quantum\""] }
    FileView {
        id: file
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quantum/screentime.json"
        printErrors: false
        atomicWrites: true
        onLoaded: {
            try { root.days = JSON.parse(text()); } catch (e) {}
            root.loaded = true;
        }
        onLoadFailed: root.loaded = true
    }
}
