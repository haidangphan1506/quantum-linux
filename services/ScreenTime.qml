pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services

// Tiempo de uso: cuenta desde cada cambio de ventana con foco hasta el siguiente cambio, bloqueo o
// ausencia (no cuenta bloqueado ni ausente). Se mira solo cuando hay un evento, no cada 10 s; un
// temporizador de 60 s guarda lo contado para no perder más de un minuto si el shell se cae.
// Se guarda solo en este equipo, 30 días, y solo si está activado en Privacidad.
Singleton {
    id: root

    property var days: ({})        // { "2026-01-31": { "<appId>": segundos } }
    property bool loaded: false

    // Tramo en curso: app con foco desde «since» (ms). «seg» dice si ese tramo cuenta; se decide
    // al abrirlo, así el tramo anterior a un bloqueo se cuenta aunque el bloqueo ya esté activo.
    property string app: ""
    property double since: 0
    property bool seg: false

    function dayKey(date: var): string { return Qt.formatDate(date, "yyyy-MM-dd"); }
    function init(): void {}
    function clear(): void {
        days = {};
        file.setText("{}");
        roll(app);
    }

    // Suma al día de hoy lo que duró el tramo abierto (si contaba), sin cerrarlo
    function account(): void {
        const now = Date.now();
        const secs = Math.round((now - since) / 1000);
        if (!seg || !app || secs <= 0 || !Settings.privacy.screenTime) return;
        const all = Object.assign({}, days), key = dayKey(new Date(now));
        const today = Object.assign({}, all[key] ?? {});
        today[app] = (today[app] ?? 0) + secs;
        all[key] = today;
        for (const k of Object.keys(all).sort().slice(0, -30)) delete all[k];
        days = all;
    }

    // Cierra el tramo (lo cuenta) y abre uno nuevo para «next» (o la misma app si no se pasa)
    function roll(next): void {
        account();
        if (next !== undefined) app = next;
        since = Date.now();
        seg = !!app && loaded && Settings.privacy.screenTime && !Shell.locked && !Shell.away;
    }

    Connections {
        target: ToplevelManager
        function onActiveToplevelChanged(): void { root.roll(ToplevelManager.activeToplevel?.appId ?? ""); }
    }
    // Bloquear o quedarse ausente corta el tramo; al volver, el tiempo cuenta de nuevo desde aquí
    Connections {
        target: Shell
        function onLockedChanged(): void { root.roll(); }
        function onAwayChanged(): void { root.roll(); }
    }
    // Guarda lo contado; el tramo en curso se cierra y se vuelve a abrir. Corre siempre para que el
    // tramo no quede viejo, pero sin Privacidad activa no cuenta ni escribe nada.
    Timer {
        interval: 60000; repeat: true; running: true
        onTriggered: {
            root.roll();
            if (Settings.privacy.screenTime) file.setText(JSON.stringify(root.days));
        }
    }

    Process { running: true; command: ["sh", "-c", "mkdir -p \"${XDG_STATE_HOME:-$HOME/.local/state}/quantum\""] }
    FileView {
        id: file
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quantum/screentime.json"
        printErrors: false
        atomicWrites: true
        onLoaded: {
            try { root.days = JSON.parse(text()); } catch (e) {}
            root.loaded = true;
            root.roll(ToplevelManager.activeToplevel?.appId ?? "");
        }
        onLoadFailed: {
            root.loaded = true;
            root.roll(ToplevelManager.activeToplevel?.appId ?? "");
        }
    }
}
