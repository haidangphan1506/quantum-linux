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

    // Toma un inhibidor «delay» de logind y bloquea cuando llega PrepareForSleep
    Process {
        running: Settings.power.lockOnSleep
        command: ["bash", Quickshell.shellDir + "/scripts/sleep-lock.sh"]
    }

    IpcHandler {
        target: "power"
        function idle(what: string, on: bool): void { root.idle(what, on); }
    }
}
