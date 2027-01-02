pragma Singleton

import QtQuick
import Quickshell
import qs.services

// Copias de seguridad: las hace quantumd (tema «backup»), también la diaria automática.
Singleton {
    id: root

    property bool running: false
    property int progress: 0       // 0..100
    property string error: ""
    property real last: 0          // segundos (época) de la última copia correcta
    property int failures: -1      // -1 = aún no se sabe

    function run(): void {
        if (running || !Settings.backup.dest) return;
        error = "";
        Daemon.call("backup", "run", null, (data, err) => {
            if (err) root.error = err.message;
        });
    }
    function init(): void {}

    DaemonTopic {
        topic: "backup"
        onReceived: d => {
            root.running = d.running;
            root.progress = d.progress;
            root.error = d.error;
            root.last = d.last;
            if (root.failures >= 0 && d.failures > root.failures)
                Quickshell.execDetached(["notify-send", "-a", "Quantum", I18n.t("La copia de seguridad falló"), d.error]);
            root.failures = d.failures;
        }
    }
}
