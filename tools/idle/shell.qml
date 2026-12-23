import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// Separate process to detect inactivity (screensaver). Quickshell's IdleMonitor
// hangs (SIGSEGV) when destroyed, and in the main shell that happened on every reload
// or on close. Here it lives alone, almost never reloads, and notifies the shell over IPC:
//   qs -c caelestia ipc call screensaver idle true|false
// It is started by modules/screensaver/Screensaver.qml (qs -p ... -n -d: a single instance).
ShellRoot {
    id: root
    property int timeout: 600
    property bool enabled: true

    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/settings.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const s = JSON.parse(text()).screensaver ?? {};
                root.timeout = Math.max(5, s.timeout ?? 600);
                root.enabled = s.enabled ?? true;
            } catch (e) {}
        }
    }

    IdleMonitor {
        id: idle
        enabled: root.enabled
        timeout: root.timeout
        respectInhibitors: false
        onIsIdleChanged: Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "screensaver", "idle", isIdle ? "true" : "false"])
    }
}
