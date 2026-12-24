pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Copias de seguridad: lanza scripts/backup.sh a mano o una vez al día.
Singleton {
    id: root

    readonly property bool running: proc.running
    property string error: ""
    property real last: 0          // segundos (época) de la última copia correcta

    function run(): void {
        if (proc.running || !Settings.backup.dest) return;
        error = "";
        proc.command = ["bash", Quickshell.shellDir + "/scripts/backup.sh", Settings.backup.dest];
        proc.running = true;
    }
    function init(): void {}

    Process {
        id: proc
        stderr: StdioCollector { onStreamFinished: root.error = text.trim().split("\n").pop() }
        onExited: code => {
            if (code === 0) { root.error = ""; lastFile.reload(); }
            else Quickshell.execDetached(["notify-send", "-a", "Quantum", I18n.t("La copia de seguridad falló"), root.error]);
        }
    }
    FileView {
        id: lastFile
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quantum/backup-last"
        printErrors: false
        onLoaded: root.last = Number(text().trim()) || 0
    }
    // automática: revisa cada hora si ya pasó un día (si falta el disco, reintenta la próxima)
    Timer {
        interval: 3600 * 1000
        repeat: true
        running: Settings.backup.auto && Settings.backup.dest !== ""
        onTriggered: if (Date.now() / 1000 - root.last > 86400) root.run()
    }
}
