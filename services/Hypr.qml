pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Órdenes a Hyprland a través de quantumd (tema «hypr», rust/PROTOCOL.md): sin abrir procesos.
// Sin daemon, o con uno anterior que no conoce el tema, se usa hyprctl como antes. Es el único
// sitio de services/ que lo llama.
Singleton {
    id: root

    function activate(address: string, warp: bool): void {
        run("activate", { address: address, warp: warp }, `cael_activate('${address}', ${warp})`);
    }
    // address vacía = la ventana activa
    function minimize(address: string): void { run("minimize", { address: address }, `cael_minimize('${address}')`); }
    function toggleSize(address: string): void { run("toggle_size", { address: address }, `cael_toggle_size('${address}')`); }
    function closeWindow(address: string): void { run("close", { address: address }, `cael_close('${address}')`); }
    function hideOthers(address: string): void { run("hide_others", { address: address }, `cael_hide_others('${address}')`); }
    function showAll(): void { run("show_all", null, "cael_show_all()"); }
    function refit(side: string, delta: int): void { run("refit", { side: side, delta: delta }, `cael_refit('${side}', ${delta})`); }

    // Lua tal cual (hyprctl eval / dispatch)
    function run(method: string, params: var, code: string): void {
        send(method, params, ["hyprctl", "eval", code]);
    }
    function lua(code: string): void { run("eval", { code: code }, code); }
    function dispatch(code: string): void { send("dispatch", { code: code }, ["hyprctl", "dispatch", code]); }
    function setCursor(theme: string, size: int): void {
        send("set_cursor", { theme: theme, size: size }, ["hyprctl", "setcursor", theme, String(size)]);
    }

    function send(method: string, params: var, argv: var): void {
        if (!Daemon.connected) {
            Daemon.open();
            Quickshell.execDetached(argv);
            return;
        }
        Daemon.call("hypr", method, params, (data, error) => {
            if (!error)
                return;
            // solo si seguro que no se ejecutó: repetir un toggle lo desharía
            if (unsent(error.code))
                Quickshell.execDetached(argv);
            else
                console.warn("hypr", method, error.code, error.message);
        });
    }
    function unsent(code: string): bool { return ["unknown-topic", "unknown-method", "busy"].includes(code); }

    // Dispositivos de entrada (como «hyprctl devices -j»); done(objeto | null)
    property var devicesDone: null
    function devices(done: var): void {
        const fallback = () => { root.devicesDone = done; devProc.running = true; };
        if (!Daemon.connected) {
            Daemon.open();
            fallback();
            return;
        }
        Daemon.call("hypr", "devices", null, (data, error) => error ? fallback() : done(data));
    }
    Process {
        id: devProc
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let data = null;
                try { data = JSON.parse(text); } catch (e) {}
                root.devicesDone?.(data);
            }
        }
    }
}
