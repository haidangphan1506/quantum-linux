import QtQuick
import Quickshell.Io
import qs.services

// Suscripción a un tema de quantumd. El módulo solo trabaja mientras haya alguna activa:
//   DaemonTopic { topic: "sysinfo"; active: panel.visible; onReceived: d => root.apply(d) }
// Con «fallback», si pasan 5 s sin daemon se lanza esa orden, que escribe el mismo JSON (una
// línea por estado), hasta que vuelva la conexión.
QtObject {
    id: root

    required property string topic      // fijo: no se cambia después de crearlo
    property bool active: true
    property list<string> fallback: []
    property var value: null            // último estado; se conserva si se pierde la conexión
    readonly property bool live: active && received_ && Daemon.connected   // «value» está al día

    signal received(data: var)
    signal fallbackError(message: string)

    property bool received_: false
    function deliver(data: var): void {
        received_ = true;
        value = data;
        received(data);
    }

    onActiveChanged: active ? Daemon.attach(root) : Daemon.detach(root)
    Component.onCompleted: if (active) Daemon.attach(root)
    Component.onDestruction: Daemon.detach(root)
    property Connections link_: Connections {
        target: Daemon
        function onConnectedChanged(): void { root.received_ = false; }
    }

    readonly property bool alone_: active && !Daemon.connected && fallback.length > 0
    onAlone_Changed: if (!alone_) proc_.running = false
    property Timer grace_: Timer {
        interval: 5000
        repeat: true                    // también lo relanza si se cae
        running: root.alone_ && !root.proc_.running
        onTriggered: root.proc_.running = true
    }
    property Process proc_: Process {
        command: root.fallback
        stdout: SplitParser {
            onRead: line => {
                try { root.deliver(JSON.parse(line)); } catch (e) { console.warn(root.topic, e); }
            }
        }
        stderr: SplitParser { onRead: line => { console.warn(root.topic, line); root.fallbackError(line); } }
    }
}
