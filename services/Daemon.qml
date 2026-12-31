pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Conexión única con quantumd (rust/PROTOCOL.md). Solo se conecta cuando alguien la usa y, si
// se corta, reintenta cada vez más despacio (1 s … 30 s). Para recibir datos: DaemonTopic.qml.
Singleton {
    id: root

    readonly property int version: 1
    property bool connected: false      // saludo recibido
    property string error: ""           // por qué no hay conexión

    property var topics: ({})           // tema -> [DaemonTopic]
    property var last: ({})             // tema -> último estado
    property var calls: ({})            // id -> { line, done }
    property int nextId: 1
    property int delay: 1000
    property var stopped: []            // temas cuyo módulo falló, a la espera de reintento

    // Llama a un método; done(datos, error), con error = null o { code, message }.
    // Sin conexión lo intenta una vez y, si no puede, falla con code = "disconnected".
    function call(topic: string, method: string, params: var, done: var): void {
        const id = nextId++;
        const line = { type: "call", id: id, topic: topic, method: method, params: params ?? null };
        calls[id] = { line: line, done: done };
        if (connected) send(line);
        else open();
    }

    function attach(t: var): void {
        const list = topics[t.topic] ?? (topics[t.topic] = []);
        if (list.includes(t))
            return;
        list.push(t);
        if (!connected) {
            if (!retry.running) open();
        } else if (list.length === 1) {
            send({ type: "subscribe", topic: t.topic });
        } else if (last[t.topic] !== undefined) {
            t.deliver(last[t.topic]);
        }
    }

    function detach(t: var): void {
        const list = topics[t.topic] ?? [];
        const i = list.indexOf(t);
        if (i < 0)
            return;
        list.splice(i, 1);
        if (list.length > 0)
            return;
        delete topics[t.topic];
        delete last[t.topic];
        if (connected)
            send({ type: "unsubscribe", topic: t.topic });
    }

    function send(msg: var): void {
        socket.write(JSON.stringify(Object.assign({ v: version }, msg)) + "\n");
        socket.flush();
    }

    function open(): void {
        retry.stop();
        if (!socket.connected)
            socket.connected = true;
    }

    function lost(why: string): void {
        error = why;
        connected = false;
        last = {};
        stopped = [];
        const pending = calls;
        calls = {};
        if (Object.keys(topics).length > 0 && !retry.running) {
            retry.interval = delay;
            delay = Math.min(30000, delay * 2);
            retry.start();
        }
        for (const id in pending)
            pending[id].done?.(null, { code: "disconnected", message: why });
    }

    function handle(line: string): void {
        let m;
        try { m = JSON.parse(line); } catch (e) { console.warn("quantumd:", e); return; }
        if (m.v !== version) {
            // daemon y shell de versiones distintas: no insistir cada segundo
            console.warn("quantumd: versión de protocolo", m.v, "≠", version);
            delay = 30000;
            socket.connected = false;
            return;
        }
        if (m.type === "event") {
            const list = topics[m.topic];
            if (!list)
                return;     // llegó justo después de cancelar
            last[m.topic] = m.data;
            for (const t of list.slice())
                t.deliver(m.data);
        } else if (m.type === "result" || (m.type === "error" && m.id !== undefined)) {
            const c = calls[m.id];
            delete calls[m.id];
            c?.done?.(m.data ?? null, m.type === "error" ? { code: m.code, message: m.message } : null);
        } else if (m.type === "error") {
            console.warn("quantumd:", m.topic ?? "", m.code, m.message);
            if (m.code === "stopped" && topics[m.topic]) {
                stopped.push(m.topic);
                resume.start();
            }
        } else if (m.type === "hello") {
            error = "";
            connected = true;
            delay = 1000;
            for (const topic in topics)
                send({ type: "subscribe", topic: topic });
            for (const id in calls)
                send(calls[id].line);
        }
    }

    Socket {
        id: socket
        path: Quickshell.env("QUANTUMD_SOCKET") || Quickshell.env("XDG_RUNTIME_DIR") + "/quantumd.sock"
        parser: SplitParser { onRead: line => root.handle(line) }
        onConnectionStateChanged: if (!connected) root.lost("closed")
        onError: e => root.lost("socket " + e)
    }

    Timer { id: retry; onTriggered: root.open() }
    Timer {
        id: resume
        interval: 5000
        onTriggered: {
            const list = root.stopped;
            root.stopped = [];
            for (const topic of list)
                if (root.connected && root.topics[topic])
                    root.send({ type: "subscribe", topic: topic });
        }
    }
}
