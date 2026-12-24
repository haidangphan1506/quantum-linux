import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Proceso aparte para detectar inactividad. IdleMonitor de Quickshell se cuelga
// (SIGSEGV) al destruirse, y en el shell principal eso pasaba en cada recarga o al
// cerrarlo. Aquí vive solo, casi nunca se recarga, y avisa al shell por IPC:
//   qs -c caelestia ipc call screensaver idle true|false
//   qs -c caelestia ipc call power idle lock|screen|sleep true|false
// Lo arranca modules/screensaver/Screensaver.qml (qs -p ... -n -d: una sola instancia).
ShellRoot {
    id: root
    property int timeout: 600
    property bool enabled: true
    property int lockAfter: 900
    property int screenOffAfter: 1200
    property int sleepAfter: 0

    function send(args: var): void {
        Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call"].concat(args));
    }

    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/settings.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const all = JSON.parse(text());
                const s = all.screensaver ?? {}, p = all.power ?? {};
                root.timeout = Math.max(5, s.timeout ?? 600);
                root.enabled = s.enabled ?? true;
                root.lockAfter = p.lockAfter ?? 900;
                root.screenOffAfter = p.screenOffAfter ?? 1200;
                root.sleepAfter = p.sleepAfter ?? 0;
            } catch (e) {}
        }
    }

    // Monitores fijos (nunca se crean ni destruyen). El salvapantallas ignora los
    // inhibidores; bloquear, apagar la pantalla y suspender los respetan (un video no se corta).
    IdleMonitor {
        enabled: root.enabled
        timeout: root.timeout
        respectInhibitors: false
        onIsIdleChanged: root.send(["screensaver", "idle", isIdle ? "true" : "false"])
    }
    IdleMonitor {
        enabled: root.lockAfter > 0
        timeout: Math.max(5, root.lockAfter)
        respectInhibitors: true
        onIsIdleChanged: root.send(["power", "idle", "lock", isIdle ? "true" : "false"])
    }
    IdleMonitor {
        enabled: root.screenOffAfter > 0
        timeout: Math.max(5, root.screenOffAfter)
        respectInhibitors: true
        onIsIdleChanged: root.send(["power", "idle", "screen", isIdle ? "true" : "false"])
    }
    IdleMonitor {
        enabled: root.sleepAfter > 0
        timeout: Math.max(60, root.sleepAfter)
        respectInhibitors: true
        onIsIdleChanged: root.send(["power", "idle", "sleep", isIdle ? "true" : "false"])
    }
}
