pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Laptop screen brightness (brightnessctl). On desktop PCs
// there is no device and `available` stays false.
Singleton {
    id: root

    property bool available: false
    property real value: 0
    signal changed

    function set(v: real): void {
        if (!available)
            return;
        value = Math.max(0.01, Math.min(1, v));
        setProc.command = ["brightnessctl", "-c", "backlight", "set", Math.round(value * 100) + "%"];
        setProc.running = true;
        changed();
    }

    function step(delta: real): void {
        set(value + delta);
    }

    Process {
        id: readProc
        running: true
        command: ["brightnessctl", "-c", "backlight", "-m", "info"]
        stdout: StdioCollector {
            onStreamFinished: {
                // format: device,class,current,percent%,max
                const parts = text.trim().split(",");
                if (parts.length >= 5) {
                    root.available = true;
                    root.value = parseInt(parts[2]) / parseInt(parts[4]);
                }
            }
        }
    }

    Process {
        id: setProc
    }
}
