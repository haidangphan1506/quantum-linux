pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Energía: qué hacer con la inactividad (avisa tools/idle) y bloquear antes de suspender.
Singleton {
    id: root

    function idle(what: string, on: bool): void {
        if (what === "lock") {
            if (on && !Shell.locked) Shell.lock();
        } else if (what === "screen") {
            Shell.screenPower(!on);
        } else if (what === "sleep" && on) {
            Quickshell.execDetached(["systemctl", "suspend"]);
        }
    }

    // shell.qml llama a init() para que el singleton exista desde el arranque
    function init(): void {}

    // Bloquear antes de suspender lo hace quantumd (tema «guard»); sin él, el script
    DaemonTopic { id: daemonGuard; topic: "guard" }
    readonly property bool guarded: daemonGuard.live && daemonGuard.value?.sleepGuard === true
    // margen al arrancar para que el daemon conteste antes de lanzar el script
    property bool waited: false
    Timer { running: true; interval: 3000; onTriggered: root.waited = true }
    Process {
        running: Settings.power.lockOnSleep && root.waited && !root.guarded
        command: ["bash", Quickshell.shellDir + "/scripts/sleep-lock.sh"]
    }

    IpcHandler {
        target: "power"
        function idle(what: string, on: bool): void { root.idle(what, on); }
    }
}
