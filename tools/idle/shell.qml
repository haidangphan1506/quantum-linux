import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Proceso aparte para detectar inactividad. IdleMonitor de Quickshell se cuelga
// (SIGSEGV) al destruirse, y en el shell principal eso pasaba en cada recarga o al
// cerrarlo. Aquí vive solo y avisa al shell por IPC:
//   qs -c caelestia ipc call screensaver idle true|false
//   qs -c caelestia ipc call power idle lock|screen|sleep true|false
// Además, un IdleMonitor cuyo tiempo cambia después de creado deja de avisar: por eso
// se crean cuando ya se leyeron los ajustes y, si cambian, el proceso se reinicia.
// Lo arranca modules/screensaver/Screensaver.qml (qs -p ... -n -d: una sola instancia).
ShellRoot {
    id: root
    property var cfg: null          // null hasta leer los ajustes

    function parse(json: string): var {
        let s = {}, p = {};
        try {
            const all = JSON.parse(json);
            s = all.screensaver ?? {};
            p = all.power ?? {};
        } catch (e) {
            return null;
        }
        return {
            saver: (s.enabled ?? true) ? Math.max(5, s.timeout ?? 600) : 0,
            lock: p.lockAfter ?? 900,
            screen: p.screenOffAfter ?? 1200,
            sleep: p.sleepAfter ?? 0,
        };
    }
    function apply(next: var): void {
        if (!next) return;
        if (!cfg) { cfg = next; return; }
        if (JSON.stringify(next) === JSON.stringify(cfg)) return;
        Quickshell.execDetached(["sh", "-c", "sleep 1; exec qs -p \"$1\" -n -d", "sh", Quickshell.shellDir + "/shell.qml"]);
        Qt.quit();
    }
    function send(args: var): void {
        Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call"].concat(args));
    }

    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/settings.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.apply(root.parse(text()))
        onLoadFailed: root.apply(root.parse("{}"))
    }

    // El salvapantallas ignora los inhibidores; bloquear, apagar la pantalla y
    // suspender los respetan (un video no se corta).
    component Watch: IdleMonitor {
        required property int seconds
        required property var args
        enabled: seconds > 0
        timeout: Math.max(5, seconds)
        onIsIdleChanged: root.send(args.concat([isIdle ? "true" : "false"]))
    }
    LazyLoader {
        active: root.cfg !== null
        Scope {
            Watch { seconds: root.cfg.saver; args: ["screensaver", "idle"]; respectInhibitors: false }
            Watch { seconds: root.cfg.lock; args: ["power", "idle", "lock"] }
            Watch { seconds: root.cfg.screen; args: ["power", "idle", "screen"] }
            Watch { seconds: root.cfg.sleep > 0 ? Math.max(60, root.cfg.sleep) : 0; args: ["power", "idle", "sleep"] }
        }
    }
}
