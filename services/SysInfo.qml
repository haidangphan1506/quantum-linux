pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Uso del sistema en tiempo real: CPU, RAM, disco, temperaturas (CPU/GPU/SSD),
// red, carga y tiempo encendido. Solo mide mientras alguien lo usa:
//  - `active`: «Acerca de» / panel de rendimiento
//  - `cardUsers`: las tarjetas de uso (bloqueo y widgets; cada una suma 1)
//  - `barUsers`: la barra superior (contador, cada monitor suma 1)
//  - `detail`: el panel desplegable de la barra (añade la lista de procesos)
Singleton {
    id: root

    property bool active: false
    property int barUsers: 0
    property int cardUsers: 0
    property bool detail: false
    readonly property bool running: active || barUsers > 0 || cardUsers > 0 || detail

    property real cpu: 0            // 0..1
    property real cpuMhz: 0
    property int cores: 0
    property real ram: 0            // 0..1
    property real ramUsedGb: 0
    property real ramTotalGb: 0
    property real swapUsedGb: 0
    property real swapTotalGb: 0
    property real disk: 0           // 0..1
    property real diskUsedGb: 0
    property real diskTotalGb: 0
    property real temp: 0           // °C de la CPU (0 si no hay sensor)
    property real gpuTemp: 0
    property real ssdTemp: 0
    property real netDown: 0        // bytes/s
    property real netUp: 0
    property real uptime: 0         // segundos
    property string load: ""        // "0.52  0.61  0.70"
    property var cpuHistory: []     // últimos 30 valores (0..1)
    property var ramHistory: []
    property var tempHistory: []    // °C
    property var procs: []          // [{ name, cpu, mem }] (solo con `detail`): los 5 que más CPU usan
    property var apps: []           // [{ name, cpu, mem, count }]: suma de todos los procesos de cada programa (solo con `detail`)

    // GPU (AMD, sysfs: gpu_busy_percent); gpuOk = false si no hay datos
    property bool gpuOk: false
    property real gpuBusy: 0        // 0..1
    property real gpuMhz: 0
    property real gpuMaxMhz: 0
    property real gpuVramUsedGb: 0
    property real gpuVramTotalGb: 0
    property real gpuPower: 0       // W
    property string gpuPerf: ""     // auto / low / high / manual …
    property var gpuHistory: []

    function fmtRate(b: real): string {
        if (b >= 1048576) return (b / 1048576).toFixed(1) + " MB/s";
        if (b >= 1024) return Math.round(b / 1024) + " KB/s";
        return Math.round(b) + " B/s";
    }

    function fmtUptime(s: real): string {
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return (d > 0 ? d + " " + I18n.t("d") + " " : "") + (d > 0 || h > 0 ? h + " " + I18n.t("h") + " " : "") + m + " " + I18n.t("min");
    }

    // Nivel según la temperatura: 0 normal, 1 caliente, 2 muy caliente
    function tempLevel(t: real): int {
        return t >= 85 ? 2 : t >= 70 ? 1 : 0;
    }

    function setTemp(v: real): void {
        root.temp = v;
        root.tempHistory = root.tempHistory.concat([v]).slice(-30);
    }

    // Estado de la GPU: d.gpu es null si el equipo no tiene una GPU AMD con gpu_busy_percent
    function applyGpu(g: var): void {
        root.gpuOk = g !== null;
        if (!root.gpuOk) return;
        root.gpuBusy = Math.max(0, Math.min(1, g.busy / 100));
        root.gpuHistory = root.gpuHistory.concat([root.gpuBusy]).slice(-30);
        root.gpuMhz = g.mhz;
        root.gpuMaxMhz = g.maxMhz;
        root.gpuVramUsedGb = g.vramUsed / 1073741824;
        root.gpuVramTotalGb = g.vramTotal / 1073741824;
        root.gpuPower = (g.power ?? 0) / 1e6;
        root.gpuPerf = g.perf;
    }

    // CPU, RAM, red, temperaturas y GPU: los mide quantumd (rust/crates/quantum-system) cada 1,5 s
    DaemonTopic {
        topic: "sysinfo"
        active: root.running
        fallback: [Quickshell.shellDir + "/scripts/rust-run.sh", "quantum-helper", "sysinfo"]
        onReceived: d => {
            const gb = 1073741824;
            // null en la primera lectura: hacen falta dos para saber el uso
            if (d.cpu !== null) root.cpu = d.cpu;
            if (d.net) { root.netDown = d.net.down; root.netUp = d.net.up; }
            root.cores = d.cores;
            root.cpuHistory = d.cpuHistory;
            root.ram = d.ram;
            root.ramUsedGb = d.ramUsed / gb;
            root.ramTotalGb = d.ramTotal / gb;
            root.ramHistory = d.ramHistory;
            root.swapUsedGb = d.swapUsed / gb;
            root.swapTotalGb = d.swapTotal / gb;
            if (d.cpuTemp !== null) root.setTemp(d.cpuTemp);
            root.gpuTemp = d.gpuTemp ?? 0;
            root.ssdTemp = d.ssdTemp ?? 0;
            root.applyGpu(d.gpu);
            if (d.disk) {
                root.diskTotalGb = d.disk.total / 1e9;
                root.diskUsedGb = d.disk.used / 1e9;
                root.disk = d.disk.total > 0 ? d.disk.used / d.disk.total : 0;
            }
        }
    }

    // Lo que solo se ve con un panel abierto
    DaemonTopic {
        topic: "sysinfo-detail"
        active: root.active || root.detail
        fallback: [Quickshell.shellDir + "/scripts/rust-run.sh", "quantum-helper", "sysinfo", "detail"]
        onReceived: d => {
            root.uptime = d.uptime;
            root.load = d.load.join("  ");
            if (d.cpuMhz !== null) root.cpuMhz = d.cpuMhz;
            root.procs = d.procs;
            root.apps = d.apps;
        }
    }
}
