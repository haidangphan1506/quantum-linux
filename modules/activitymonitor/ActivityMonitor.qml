import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services

// Activity Monitor: monitor de rendimiento al estilo macOS (CPU / Memoria / Energía / Disco / Red).
// Módulo del shell (como Ajustes del Sistema): solo existe mientras está abierto.
// Datos: apps/activitymonitor/collector.py (1 línea JSON por intervalo, lee /proc).
Scope {
    id: app

    // ------------------------------------------------------------------ tema (estilo macOS)
    readonly property bool dark: Theme.dark
    readonly property color win: dark ? "#1e1e1e" : "#ececec"
    readonly property color bar: dark ? "#2b2b2b" : "#dcdcdc"
    readonly property color content: dark ? "#1e1e1e" : "#ffffff"
    readonly property color altRow: dark ? "#252525" : "#f4f5f5"
    readonly property color fg: dark ? "#e8e8e8" : "#1d1d1f"
    readonly property color muted: dark ? "#9a9a9e" : "#6e6e73"
    readonly property color line: dark ? "#3a3a3c" : "#d2d2d6"
    readonly property color accent: "#0a84ff"
    readonly property color cUser: "#0a84ff"
    readonly property color cSys: "#ff453a"
    readonly property color cGreen: "#32d74b"
    readonly property color cOrange: "#ff9f0a"
    readonly property string uiFont: "Inter"
    readonly property string iconFont: "Material Symbols Rounded"

    // ------------------------------------------------------------------ estado
    readonly property var tabs: [
        { id: "cpu", title: "CPU" }, { id: "mem", title: "Memory" }, { id: "energy", title: "Energy" },
        { id: "disk", title: "Disk" }, { id: "net", title: "Network" }, { id: "brave", title: "Brave" }
    ]
    property string tab: "cpu"
    property string sortKey: "cpu"
    property bool sortDesc: true
    property string query: ""
    property int crashes: 0          // caídas seguidas del collector (sin datos entre medias)
    property bool recovering: false  // reiniciado tras una caída: el siguiente dato confirma que volvió
    property string selKey: ""   // "p:<pid>" proceso o "g:<app>" grupo
    property bool grouped: true   // agrupar procesos por aplicación
    property var expanded: ({})   // grupos desplegados (nombre de grupo -> bool)
    property var pending: null    // confirmación pendiente: {force, rkey, title, lines, pids}
    property var menu: null      // menú contextual abierto: {rkey, x, y}
    property var tabLabels: ({})  // pid -> nombre de pestaña o extensión de Brave
    property var tabList: []      // pestañas abiertas en Brave: {title, url}
    property string listStatus: ""
    property string mapStatus: ""
    property var d: null
    readonly property int histLen: 90
    property var hUser: []
    property var hSys: []
    property var hMem: []
    property var hA: []     // lectura / recibido
    property var hB: []     // escritura / enviado
    property var stats: []
    property int tick: 0

    function push(arr: var, v: real): var {
        const a = arr.length >= histLen ? arr.slice(1) : arr.slice();
        a.push(v);
        return a;
    }

    // columnas por pestaña: key, título, ancho, alineación, formato
    readonly property var columns: ({
        cpu: [
            { k: "cpu", t: "% CPU", w: 90, f: "pct" }, { k: "threads", t: "Threads", w: 80, f: "int" },
            { k: "pid", t: "PID", w: 80, f: "int" }, { k: "user", t: "User", w: 110, f: "str" }],
        mem: [
            { k: "mem", t: "Memory", w: 110, f: "bytes" }, { k: "threads", t: "Threads", w: 80, f: "int" },
            { k: "pid", t: "PID", w: 80, f: "int" }, { k: "user", t: "User", w: 110, f: "str" }],
        energy: [
            { k: "cpu", t: "Energy Impact", w: 120, f: "dec" }, { k: "state", t: "State", w: 70, f: "str" },
            { k: "pid", t: "PID", w: 80, f: "int" }, { k: "user", t: "User", w: 110, f: "str" }],
        disk: [
            { k: "wrTotal", t: "Bytes Written", w: 110, f: "bytes" }, { k: "rdTotal", t: "Bytes Read", w: 110, f: "bytes" },
            { k: "wr", t: "Writes/s", w: 90, f: "rate" }, { k: "rd", t: "Reads/s", w: 90, f: "rate" },
            { k: "pid", t: "PID", w: 70, f: "int" }, { k: "user", t: "User", w: 100, f: "str" }],
        brave: [],
        net: [
            { k: "threads", t: "Threads", w: 80, f: "int" }, { k: "state", t: "State", w: 70, f: "str" },
            { k: "pid", t: "PID", w: 80, f: "int" }, { k: "user", t: "User", w: 110, f: "str" }]
    })
    readonly property var cols: columns[tab]
    readonly property real fixedW: cols.reduce((s, x) => s + x.w, 0)

    function fmtBytes(n: real): string {
        const u = ["B", "KB", "MB", "GB", "TB"];
        let i = 0;
        while (n >= 1024 && i < 4) { n /= 1024; i++; }
        return (i === 0 ? Math.round(n) : n.toFixed(n >= 100 ? 0 : 1)) + " " + u[i];
    }
    function fmt(v: var, f: string): string {
        switch (f) {
        case "pct": return v.toFixed(1);
        case "dec": return v.toFixed(1);
        case "bytes": return fmtBytes(v);
        case "rate": return v > 0 ? fmtBytes(v) + "/s" : "0";
        case "int": return String(v);
        default: return String(v);
        }
    }
    function fmtUptime(s: real): string {
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return (d ? d + "d " : "") + h + "h " + m + "m";
    }

    function ingest(s: var): void {
        d = s;
        hUser = push(hUser, s.cpu.user);
        hSys = push(hSys, s.cpu.system);
        hMem = push(hMem, s.mem.pressure);
        hA = push(hA, tab === "net" ? s.net.rx : s.disk.read);
        hB = push(hB, tab === "net" ? s.net.tx : s.disk.write);
        refreshRows();
        refreshStats();
        tick++;
    }

    // el historial de disco y de red es distinto: se reinicia al cambiar de pestaña
    onTabChanged: {
        hA = []; hB = [];
        const first = columns[tab].length ? columns[tab][0].k : "name";
        sortKey = first === "wrTotal" ? "wrTotal" : (first === "threads" ? "pid" : first);
        sortDesc = !(sortKey === "pid");
        if (d) { refreshRows(); refreshStats(); }
    }
    onSortKeyChanged: if (d) refreshRows()
    onSortDescChanged: if (d) refreshRows()
    onQueryChanged: if (d) refreshRows()
    onGroupedChanged: { selKey = ""; if (d) refreshRows(); }

    ListModel { id: rows }

    // fila del modelo: procesos y cabeceras de grupo comparten las mismas claves
    // nombre de la pestaña o extensión que ejecuta un proceso, con su tipo delante
    function labelOf(p: var): string {
        if (!p || p.pid === undefined) return "";
        const t = tabLabels[p.pid];
        if (t) return (p.kind ? p.kind + " · " : "") + t;
        return p.kind || "";
    }
    function applyTabs(line: string): void {
        let r = null;
        try { r = JSON.parse(line); } catch (e) { return; }
        tabLabels = r && r.ok ? r.labels : {};
        mapStatus = r && r.ok ? "mapped " + Object.keys(tabLabels).length + " processes" : "map failed: " + (r ? r.error : "");
        if (d) refreshRows();
    }
    function applyList(line: string): void {
        let r = null;
        try { r = JSON.parse(line); } catch (e) { return; }
        tabList = r && r.ok ? r.tabs : [];
        listStatus = r && r.ok ? tabList.length + " tabs open"
                               : "Brave debug port unavailable (start Brave with --remote-debugging-port=9222)";
        if (d) refreshStats();
    }
    function mapTabs(): void {
        if (tabsMapProc.running) return;
        mapStatus = "mapping…";
        tabsMapProc.running = true;
    }

    function rowOf(p: var, indent: int, isGroup: bool, gcount: int, open: bool): var {
        return {
            rkey: (isGroup ? "g:" + p.name : "p:" + p.pid),
            pid: p.pid, name: p.name, user: p.user, app: p.app,
            cpu: p.cpu, mem: p.mem, threads: p.threads, state: p.state,
            rd: p.rd, wr: p.wr, rdTotal: p.rdTotal, wrTotal: p.wrTotal,
            isGroup: isGroup, gcount: gcount, open: open, indent: indent, shell: !!p.shell, ptype: isGroup ? "" : app.labelOf(p)
        };
    }
    // totales de un grupo (pid = la más baja, para ordenar)
    function aggregate(g: string, ps: var): var {
        const s = { pid: Infinity, name: g, app: g, user: ps[0].user, state: "", shell: false,
                    threads: 0, cpu: 0, mem: 0, rd: 0, wr: 0, rdTotal: 0, wrTotal: 0 };
        for (const p of ps) {
            s.pid = Math.min(s.pid, p.pid);
            if (p.shell) s.shell = true;
            if (p.user !== s.user) s.user = "—";
            s.threads += p.threads; s.cpu += p.cpu; s.mem += p.mem;
            s.rd += p.rd; s.wr += p.wr; s.rdTotal += p.rdTotal; s.wrTotal += p.wrTotal;
        }
        return s;
    }
    function toggleGroup(g: string): void {
        expanded[g] = !expanded[g];
        if (d) refreshRows();
    }
    // objetivo de una fila: proceso o grupo; protegido si incluye procesos del propio shell
    function targetOf(rkey: string): var {
        if (rkey.startsWith("g:")) {
            const g = rkey.slice(2);
            const ps = d ? d.procs.filter(p => (p.app || p.name) === g) : [];
            return { label: g, count: ps.length, protected: ps.some(p => p.shell),
                     pids: ps.filter(p => !p.shell).map(p => p.pid),
                     names: ps.map(p => p.name + "  (PID " + p.pid + ")") };
        }
        const p = d ? d.procs.find(x => "p:" + x.pid === rkey) : null;
        if (!p) return { label: "", count: 0, protected: true, pids: [], names: [] };
        return { label: p.name, count: 1, protected: !!p.shell, pids: [p.pid],
                 names: [p.name + "  (PID " + p.pid + ")"] };
    }
    // pide confirmación antes de enviar la señal (nunca para procesos protegidos)
    function requestKill(force: bool, rkey: string): void {
        menu = null;
        if (rkey === "") return;
        const t = targetOf(rkey);
        if (t.protected || t.pids.length === 0) return;
        const n = t.pids.length, isGroup = rkey.startsWith("g:");
        const what = isGroup
            ? n + (n === 1 ? " process" : " processes") + " of “" + t.label + "”"
            : "“" + t.label + "”";
        pending = {
            force: force, rkey: rkey,
            title: (force ? "Force quit " : "Terminate ") + what + "?",
            lines: t.names.slice(0, 10).join("\n") + (n > 10 ? "\n… and " + (n - 10) + " more" : ""),
            pids: t.pids
        };
    }
    function confirmKill(): void {
        if (!pending) return;
        send((pending.force ? "kill " : "term ") + pending.pids.join(","));
        pending = null;
    }
    function openMenu(rkey: string, x: real, y: real): void {
        selKey = rkey;
        menu = { rkey: rkey, x: x, y: y };
    }

    function refreshRows(): void {
        const q = query.trim().toLowerCase();
        let list = d.procs;
        if (q)
            list = list.filter(p => p.name.toLowerCase().includes(q) || String(p.pid) === q
                                 || p.user.toLowerCase().includes(q) || p.app.toLowerCase().includes(q));
        const k = sortKey, dir = sortDesc ? -1 : 1;
        const cmp = (a, b) => {
            const x = a[k], y = b[k];
            const r = typeof x === "string" ? x.localeCompare(y) : x - y;
            return r !== 0 ? dir * r : a.pid - b.pid;
        };
        const out = [];
        if (!grouped) {
            for (const p of list.slice().sort(cmp)) out.push(rowOf(p, 0, false, 0, false));
        } else {
            // agrupa por app; sin app solo agrupa los procesos que comparten nombre
            const map = new Map();
            for (const p of list) {
                const g = p.app || p.name;
                if (!map.has(g)) map.set(g, []);
                map.get(g).push(p);
            }
            const entries = [];
            for (const [g, ps] of map) {
                if (ps.length === 1 && !ps[0].app) entries.push({ agg: ps[0], ps: null });
                else entries.push({ agg: aggregate(g, ps), ps: ps });
            }
            entries.sort((a, b) => cmp(a.agg, b.agg));
            for (const e of entries) {
                if (!e.ps) { out.push(rowOf(e.agg, 0, false, 0, false)); continue; }
                const open = q !== "" || !!expanded[e.agg.name];   // al buscar se despliegan todos
                out.push(rowOf(e.agg, 0, true, e.ps.length, open));
                if (open)
                    for (const p of e.ps.slice().sort(cmp)) out.push(rowOf(p, 1, false, 0, false));
            }
        }
        // actualiza en sitio para conservar el scroll
        for (let i = 0; i < out.length; i++) {
            if (i < rows.count) rows.set(i, out[i]);
            else rows.append(out[i]);
        }
        if (rows.count > out.length)
            rows.remove(out.length, rows.count - out.length);
    }

    function refreshStats(): void {
        const s = d;
        const f1 = v => v.toFixed(2) + "%";
        switch (tab) {
        case "brave":
            stats = [["Tabs open:", tabList.length, app.cUser],
                     ["Brave processes:", d ? d.procs.filter(p => p.app === "Brave").length : 0, ""]];
            break;
        case "cpu":
            stats = [["System:", f1(s.cpu.system), app.cSys], ["User:", f1(s.cpu.user), app.cUser], ["Idle:", f1(s.cpu.idle), ""],
                     ["Threads:", s.nthreads, ""], ["Processes:", s.nproc, ""]];
            break;
        case "mem":
            stats = [["Physical Memory:", fmtBytes(s.mem.total), ""], ["Memory Used:", fmtBytes(s.mem.used), ""],
                     ["Cached Files:", fmtBytes(s.mem.cached), ""], ["Swap Used:", fmtBytes(s.mem.swapUsed), ""],
                     ["Swap Total:", fmtBytes(s.mem.swapTotal), ""]];
            break;
        case "energy":
            stats = [["Battery:", s.battery ? s.battery.pct + "%" : "—", ""], ["Status:", s.battery ? s.battery.status : "AC power", ""],
                     ["Load (1 min):", s.load[0].toFixed(2), ""], ["Load (5 min):", s.load[1].toFixed(2), ""],
                     ["Uptime:", fmtUptime(s.uptime), ""]];
            break;
        case "disk":
            stats = [["Reads in:", Math.round(s.disk.rops), app.cUser], ["Writes out:", Math.round(s.disk.wops), app.cSys],
                     ["Data read/s:", fmtBytes(s.disk.read) + "/s", app.cUser], ["Data written/s:", fmtBytes(s.disk.write) + "/s", app.cSys],
                     ["Total read / written:", fmtBytes(s.disk.readTotal) + " / " + fmtBytes(s.disk.writeTotal), ""]];
            break;
        default:
            stats = [["Data received/s:", fmtBytes(s.net.rx) + "/s", app.cUser], ["Data sent/s:", fmtBytes(s.net.tx) + "/s", app.cSys],
                     ["Packets in/s:", Math.round(s.net.rp), ""], ["Packets out/s:", Math.round(s.net.tp), ""],
                     ["Total received / sent:", fmtBytes(s.net.rxTotal) + " / " + fmtBytes(s.net.txTotal), ""]];
        }
    }

    Process {
        id: collector
        running: false                  // lo enciende/apaga Shell.activityOpen (ver Connections abajo)
        stdinEnabled: true
        // binario de rust/ si está compilado (quantum-helper activity); si no, el script en Python
        command: ["sh", "-c", "[ -x \"$0\" ] && exec \"$0\" activity; exec python3 -I \"$1\"",
            Quickshell.shellDir + "/rust/target/release/quantum-helper",
            Quickshell.shellDir + "/apps/activitymonitor/collector.py"]
        stdout: SplitParser {
            onRead: line => {
                try { app.ingest(JSON.parse(line)); } catch (e) { console.warn("activitymonitor:", e); return; }
                // volvió a dar datos tras reiniciarse: avisar y borrar el contador de caídas
                if (app.recovering) {
                    app.recovering = false;
                    app.crashes = 0;
                    Sounds.play("recovered");
                    Sounds.toast(I18n.t("Monitor de actividad"), I18n.t("Volvió a funcionar."), "dialog-information");
                }
            }
        }
        onStarted: write("interval 2\n")
        onExited: {
            if (!Shell.activityOpen) { app.crashes = 0; app.recovering = false; return; }
            app.crashes++;
            Sounds.play("error-service");
            if (app.crashes <= 3) {
                // se cayó: aviso y reinicio automático (1,5 s)
                app.recovering = true;
                Sounds.toast(I18n.t("Monitor de actividad"), I18n.t("Se detuvo. Reiniciando…"), "dialog-warning");
                restart.start();
            } else {
                // tres caídas seguidas: no insistir; se reintenta al volver a abrirlo
                app.recovering = false;
                Sounds.toast(I18n.t("Monitor de actividad"), I18n.t("No se puede recuperar. Ábrelo de nuevo."), "dialog-error");
                app.crashes = 0;
            }
        }
    }
    // pestañas de Brave: lista desde /json/list cada 15 s con la ventana abierta (no abre nada)
    Process {
        id: tabsListProc
        running: false
        command: ["python3", "-I", Quickshell.shellDir + "/apps/activitymonitor/browser_tabs.py", "list"]
        stdout: SplitParser { onRead: line => app.applyList(line) }
    }
    // análisis tab -> proceso: solo al pulsar «Map tabs» (abre una pestaña temporal y la cierra)
    Process {
        id: tabsMapProc
        running: false
        command: ["python3", "-I", Quickshell.shellDir + "/apps/activitymonitor/browser_tabs.py", "map"]
        stdout: SplitParser { onRead: line => app.applyTabs(line) }
    }
    Timer {
        interval: 15000
        repeat: true
        running: Shell.activityOpen
        triggeredOnStart: true
        onTriggered: if (!tabsListProc.running) tabsListProc.running = true
    }
    Timer { id: restart; interval: 1500; onTriggered: collector.running = Shell.activityOpen }
    Connections {
        target: Shell
        function onActivityOpenChanged(): void {
            app.crashes = 0;
            app.recovering = false;
            collector.running = Shell.activityOpen;
        }
    }
    function send(cmd: string): void { if (collector.running) collector.write(cmd + "\n"); }

    // ------------------------------------------------------------------ ventana
    LazyLoader {
        active: Shell.activityOpen

    FloatingWindow {
        id: window
        title: "Activity Monitor"
        visible: true
        onVisibleChanged: if (!visible) Shell.activityOpen = false
        implicitWidth: 960
        implicitHeight: 720
        minimumSize: Qt.size(700, 480)
        color: app.win

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // ---------------------------------------------------------- barra superior
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 56
                color: app.bar
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 10

                    // botón «detener proceso»
                    Rectangle {
                        implicitWidth: 34; implicitHeight: 28; radius: 6
                        color: stopArea.containsMouse ? Qt.rgba(1, 1, 1, app.dark ? 0.12 : 0.6) : "transparent"
                        opacity: app.selKey !== "" ? 1 : 0.4
                        Text {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: "cancel"
                            font.family: app.iconFont; font.pixelSize: 20
                            color: app.fg
                        }
                        MouseArea {
                            id: stopArea
                            anchors.fill: parent; hoverEnabled: true
                            cursorShape: app.selKey !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: app.requestKill(!!(mouse.modifiers & Qt.ShiftModifier), app.selKey)
                        }
                    }

                    ColumnLayout {
                        spacing: 0
                        Text { textFormat: Text.PlainText; text: "Activity Monitor"; color: app.fg; font.family: app.uiFont; font.pixelSize: 13; font.weight: Font.DemiBold }
                        Text { textFormat: Text.PlainText; text: app.grouped ? "Grouped by Application" : "All Processes"; color: app.muted; font.family: app.uiFont; font.pixelSize: 11 }
                    }

                    Item { Layout.fillWidth: true }

                    // pestañas (control segmentado)
                    Rectangle {
                        implicitWidth: segRow.implicitWidth + 4
                        implicitHeight: 28
                        radius: 7
                        color: app.dark ? "#1c1c1e" : "#c9c9cc"
                        Row {
                            id: segRow
                            anchors.centerIn: parent
                            spacing: 0
                            Repeater {
                                model: app.tabs
                                Rectangle {
                                    required property var modelData
                                    width: 78; height: 24; radius: 5
                                    color: app.tab === modelData.id ? (app.dark ? "#636366" : "#ffffff") : "transparent"
                                    Text {
                                        textFormat: Text.PlainText
                                        anchors.centerIn: parent
                                        text: modelData.title
                                        font.family: app.uiFont; font.pixelSize: 12
                                        font.weight: app.tab === modelData.id ? Font.DemiBold : Font.Normal
                                        color: app.fg
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.tab = modelData.id }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // agrupar por aplicación
                    Rectangle {
                        implicitWidth: 34; implicitHeight: 28; radius: 6
                        color: app.grouped ? (app.dark ? "#636366" : "#ffffff")
                                           : (groupArea.containsMouse ? Qt.rgba(1, 1, 1, app.dark ? 0.12 : 0.6) : "transparent")
                        Text {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: "apps"
                            font.family: app.iconFont; font.pixelSize: 20
                            color: app.fg
                        }
                        MouseArea {
                            id: groupArea
                            anchors.fill: parent; hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: app.grouped = !app.grouped
                        }
                    }

                    // búsqueda
                    Rectangle {
                        implicitWidth: 190; implicitHeight: 26; radius: 7
                        color: app.dark ? "#1c1c1e" : "#f6f6f6"
                        border.width: search.activeFocus ? 2 : 1
                        border.color: search.activeFocus ? app.accent : app.line
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 6
                            Text { textFormat: Text.PlainText; text: "search"; font.family: app.iconFont; font.pixelSize: 16; color: app.muted }
                            TextInput {
                                id: search
                                Layout.fillWidth: true
                                font.family: app.uiFont; font.pixelSize: 12
                                color: app.fg; clip: true
                                selectionColor: app.accent
                                onTextChanged: app.query = text
                                Text {
                                    textFormat: Text.PlainText
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !search.text
                                    text: "Search"; color: app.muted
                                    font.family: app.uiFont; font.pixelSize: 12
                                }
                            }
                        }
                    }
                }
            }

            // ---------------------------------------------------------- cabecera de la tabla
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 24
                visible: app.tab !== "brave"
                color: app.content
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
                Row {
                    anchors.fill: parent
                    Item {
                        width: Math.max(180, parent.width - app.fixedW); height: parent.height
                        HeaderCell { anchors.fill: parent; title: "Process Name"; key: "name"; alignLeft: true }
                    }
                    Repeater {
                        model: app.cols
                        Item {
                            required property var modelData
                            width: modelData.w; height: 24
                            HeaderCell { anchors.fill: parent; title: parent.modelData.t; key: parent.modelData.k; alignLeft: parent.modelData.f === "str" }
                        }
                    }
                }
            }

            // ---------------------------------------------------------- pestañas de Brave
            Rectangle {
                visible: app.tab === "brave"
                Layout.fillWidth: true
                implicitHeight: 40
                color: app.content
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14; anchors.rightMargin: 14
                    spacing: 10
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: app.listStatus + (app.mapStatus !== "" ? "  ·  " + app.mapStatus : "")
                        elide: Text.ElideRight
                        color: app.muted; font.family: app.uiFont; font.pixelSize: 11
                    }
                    Rectangle {
                        implicitWidth: 180; implicitHeight: 26; radius: 6
                        color: mapArea.containsMouse ? app.accent : (app.dark ? "#2c2c2e" : "#e5e5ea")
                        Text {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: tabsMapProc.running ? "Mapping…" : "Map tabs to processes"
                            font.family: app.uiFont; font.pixelSize: 11
                            color: mapArea.containsMouse ? "white" : app.fg
                        }
                        MouseArea {
                            id: mapArea
                            anchors.fill: parent; hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: app.mapTabs()
                        }
                    }
                }
            }
            ListView {
                id: tabView
                visible: app.tab === "brave"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: app.tabList
                boundsBehavior: Flickable.StopAtBounds
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: tabView.width
                    height: 38
                    color: index % 2 ? app.altRow : app.content
                    Column {
                        anchors.left: parent.left; anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 12; anchors.rightMargin: 12
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: modelData.title
                            elide: Text.ElideRight
                            color: app.fg; font.family: app.uiFont; font.pixelSize: 12
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: modelData.url
                            elide: Text.ElideRight
                            color: app.muted; font.family: app.uiFont; font.pixelSize: 10
                        }
                    }
                }
            }

            // ---------------------------------------------------------- filas
            ListView {
                id: list
                visible: app.tab !== "brave"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: rows
                boundsBehavior: Flickable.StopAtBounds
                reuseItems: true
                Rectangle { anchors.fill: parent; z: -1; color: app.content }

                delegate: Rectangle {
                    id: row
                    required property int index
                    required property int pid
                    required property string name
                    required property string rkey
                    required property bool isGroup
                    required property int gcount
                    required property bool open
                    required property int indent
                    required property bool shell
                    required property string ptype
                    required property var model
                    readonly property bool sel: app.selKey === rkey
                    width: list.width
                    height: 22
                    color: sel ? app.accent : (isGroup ? (app.dark ? "#2a2a2c" : "#e6e6ea") : (index % 2 ? app.altRow : app.content))

                    // fondo: va primero para que el triángulo de grupo reciba su propio clic
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            app.selKey = row.rkey;
                            if (mouse.button === Qt.RightButton) {
                                const p = row.mapToItem(list.parent, mouse.x, mouse.y);
                                app.openMenu(row.rkey, p.x, p.y);
                            }
                        }
                    }

                    Row {
                        anchors.fill: parent
                        Item {
                            width: Math.max(180, row.width - app.fixedW); height: row.height
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10 + row.indent * 18
                                anchors.rightMargin: 6
                                spacing: 4
                                Text {
                                    textFormat: Text.PlainText
                                    visible: row.isGroup
                                    text: row.open ? "expand_more" : "chevron_right"
                                    font.family: app.iconFont; font.pixelSize: 16
                                    color: row.sel ? "white" : app.muted
                                    MouseArea {
                                        anchors.fill: parent; anchors.margins: -4
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: app.toggleGroup(row.name)
                                    }
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    Layout.fillWidth: true
                                    verticalAlignment: Text.AlignVCenter
                                    text: row.name
                                    elide: Text.ElideRight
                                    font.family: app.uiFont; font.pixelSize: 12
                                    font.weight: row.isGroup ? Font.DemiBold : Font.Normal
                                    color: row.sel ? "white" : app.fg
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    visible: row.ptype !== ""
                                    text: row.ptype
                                    Layout.maximumWidth: 340
                                    elide: Text.ElideRight
                                    font.family: app.uiFont; font.pixelSize: 10
                                    color: row.sel ? "white" : app.muted
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    visible: row.shell
                                    text: "lock"
                                    font.family: app.iconFont; font.pixelSize: 14
                                    color: row.sel ? "white" : app.muted
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    visible: row.isGroup
                                    text: row.gcount
                                    font.family: app.uiFont; font.pixelSize: 11
                                    color: row.sel ? "white" : app.muted
                                }
                            }
                        }
                        Repeater {
                            model: app.cols
                            Item {
                                required property var modelData
                                width: modelData.w; height: row.height
                                Text {
                                    textFormat: Text.PlainText
                                    anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 10
                                    verticalAlignment: Text.AlignVCenter
                                    horizontalAlignment: parent.modelData.f === "str" ? Text.AlignLeft : Text.AlignRight
                                    text: (row.isGroup && parent.modelData.k === "pid") ? "" : app.fmt(row.model[parent.modelData.k], parent.modelData.f)
                                    elide: Text.ElideRight
                                    font.family: app.uiFont; font.pixelSize: 12
                                    font.features: { "tnum": 1 }
                                    color: row.sel ? "white" : app.fg
                                }
                            }
                        }
                    }
                }
            }

            // ---------------------------------------------------------- panel inferior
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 168
                color: app.win
                Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: app.line }

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 18

                    // estadísticas
                    ColumnLayout {
                        Layout.preferredWidth: 300
                        Layout.maximumWidth: 300
                        Layout.minimumWidth: 300
                        Layout.fillHeight: true
                        spacing: 4
                        Repeater {
                            model: app.stats
                            RowLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle { visible: modelData[2] !== ""; implicitWidth: 8; implicitHeight: 8; radius: 4; color: modelData[2] || "transparent" }
                                Text { textFormat: Text.PlainText; text: modelData[0]; color: app.muted; font.family: app.uiFont; font.pixelSize: 12 }
                                Item { Layout.fillWidth: true }
                                Text {
                                    textFormat: Text.PlainText
                                    text: String(modelData[1]); color: app.fg
                                    font.family: app.uiFont; font.pixelSize: 12; font.weight: Font.DemiBold
                                }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }

                    Rectangle { Layout.fillHeight: true; implicitWidth: 1; color: app.line }

                    // gráfica
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 4
                        Text {
                            textFormat: Text.PlainText
                            text: ({ cpu: "CPU LOAD", mem: "MEMORY PRESSURE", energy: "CPU LOAD", disk: "DISK ACTIVITY", net: "NETWORK DATA", brave: "" })[app.tab]
                            color: app.muted; font.family: app.uiFont; font.pixelSize: 10; font.weight: Font.DemiBold
                        }
                        Rectangle {
                            visible: app.tab !== "brave"
                            Layout.fillWidth: true; Layout.fillHeight: true
                            radius: 6
                            color: app.content
                            border.width: 1; border.color: app.line
                            Chart {
                                anchors.fill: parent; anchors.margins: 1
                                tick: app.tick
                                mode: app.tab === "mem" ? "single" : (app.tab === "cpu" || app.tab === "energy" ? "stacked" : "lines")
                                a: app.tab === "mem" ? app.hMem : (app.tab === "cpu" || app.tab === "energy" ? app.hSys : app.hA)
                                b: app.tab === "cpu" || app.tab === "energy" ? app.hUser : app.hB
                                colorA: app.tab === "mem" ? app.cGreen : (app.tab === "cpu" || app.tab === "energy" ? app.cSys : app.cUser)
                                colorB: app.tab === "cpu" || app.tab === "energy" ? app.cUser : app.cSys
                                fixedMax: app.tab === "mem" || app.tab === "cpu" || app.tab === "energy" ? 100 : 0
                            }
                        }
                    }
                }
            }
        }
        // capa de menú contextual y diálogo de confirmación (encima de la lista)
        Item {
            id: overlay
            anchors.fill: parent
            z: 10
            visible: app.menu !== null || app.pending !== null

            // clic fuera: cierra el menú; con el diálogo abierto no deja pasar nada
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onClicked: if (app.pending === null) app.menu = null
            }
            Rectangle {
                anchors.fill: parent
                color: app.pending !== null ? Qt.rgba(0, 0, 0, 0.35) : "transparent"
            }

            // menú contextual
            Rectangle {
                id: menuBox
                readonly property var t: app.menu ? app.targetOf(app.menu.rkey) : null
                visible: app.menu !== null && app.pending === null
                x: app.menu ? Math.max(0, Math.min(app.menu.x, overlay.width - width - 6)) : 0
                y: app.menu ? Math.max(0, Math.min(app.menu.y, overlay.height - height - 6)) : 0
                width: 240
                height: menuCol.implicitHeight + 12
                radius: 8
                color: app.bar
                border.width: 1; border.color: app.line

                Column {
                    id: menuCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                    anchors.margins: 6
                    spacing: 2
                    Text {
                        textFormat: Text.PlainText
                        visible: menuBox.t !== null
                        leftPadding: 10; topPadding: 4; bottomPadding: 4
                        text: menuBox.t ? menuBox.t.label + (menuBox.t.count > 1 ? "  ·  " + menuBox.t.count + " processes" : "") : ""
                        width: 228; elide: Text.ElideRight
                        font.family: app.uiFont; font.pixelSize: 11; font.weight: Font.DemiBold
                        color: app.muted
                    }
                    Repeater {
                        model: [
                            { label: "Terminate", force: false, danger: false },
                            { label: "Force Quit", force: true, danger: true }
                        ]
                        Rectangle {
                            required property var modelData
                            readonly property bool ok: !!menuBox.t && !menuBox.t.protected
                            width: 228; height: 26; radius: 5
                            color: ma.containsMouse && ok ? app.accent : "transparent"
                            opacity: ok ? 1 : 0.4
                            Text {
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left; anchors.leftMargin: 10
                                text: parent.modelData.label
                                font.family: app.uiFont; font.pixelSize: 12
                                color: ma.containsMouse && parent.ok ? "white" : (parent.modelData.danger ? app.cSys : app.fg)
                            }
                            MouseArea {
                                id: ma
                                anchors.fill: parent; hoverEnabled: true
                                cursorShape: parent.ok ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: if (parent.ok) app.requestKill(parent.modelData.force, app.menu.rkey)
                            }
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: !!menuBox.t && menuBox.t.protected
                        leftPadding: 10; topPadding: 4
                        width: 228; wrapMode: Text.Wrap
                        text: "Protected: part of the running shell"
                        font.family: app.uiFont; font.pixelSize: 11
                        color: app.muted
                    }
                }
            }

            // diálogo de confirmación
            Rectangle {
                id: dialog
                visible: app.pending !== null
                anchors.centerIn: parent
                width: 440
                height: dlgCol.implicitHeight + 36
                radius: 12
                color: app.bar
                border.width: 1; border.color: app.line

                ColumnLayout {
                    id: dlgCol
                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                    anchors.margins: 18
                    spacing: 10
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        text: app.pending ? app.pending.title : ""
                        wrapMode: Text.Wrap
                        color: app.fg; font.family: app.uiFont; font.pixelSize: 14; font.weight: Font.DemiBold
                    }
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        visible: text !== ""
                        text: app.pending ? app.pending.lines : ""
                        wrapMode: Text.WrapAnywhere
                        color: app.muted; font.family: app.uiFont; font.pixelSize: 11
                    }
                    Text {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        visible: app.pending !== null && app.pending.force
                        text: "Force quitting can lose unsaved data."
                        wrapMode: Text.Wrap
                        color: app.cSys; font.family: app.uiFont; font.pixelSize: 12
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            implicitWidth: Math.max(96, cl.implicitWidth + 28); implicitHeight: 28; radius: 6
                            color: cma.containsMouse ? Qt.rgba(1, 1, 1, app.dark ? 0.12 : 0.6) : "transparent"
                            border.width: 1; border.color: app.line
                            Text {
                                textFormat: Text.PlainText
                                id: cl
                                anchors.centerIn: parent
                                text: "Cancel"
                                font.family: app.uiFont; font.pixelSize: 12; font.weight: Font.DemiBold
                                color: app.fg
                            }
                            MouseArea {
                                id: cma
                                anchors.fill: parent; hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: app.pending = null
                            }
                        }
                        Rectangle {
                            readonly property bool force: !!(app.pending && app.pending.force)
                            implicitWidth: Math.max(96, tl.implicitWidth + 28); implicitHeight: 28; radius: 6
                            color: force ? app.cSys : app.accent
                            Text {
                                textFormat: Text.PlainText
                                id: tl
                                anchors.centerIn: parent
                                text: parent.force ? "Force Quit" : "Terminate"
                                font.family: app.uiFont; font.pixelSize: 12; font.weight: Font.DemiBold
                                color: "white"
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: app.confirmKill()
                            }
                        }
                    }
                }
            }
        }
    }

    }

    // ------------------------------------------------------------------ componentes
    component HeaderCell: Item {
        id: hc
        property string title
        property string key
        property bool alignLeft: false
        readonly property bool active: app.sortKey === key
        Text {
            textFormat: Text.PlainText
            anchors.fill: parent
            anchors.leftMargin: 10; anchors.rightMargin: 10
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: hc.alignLeft ? Text.AlignLeft : Text.AlignRight
            text: hc.title + (hc.active ? (app.sortDesc ? "  ▾" : "  ▴") : "")
            elide: Text.ElideRight
            font.family: app.uiFont; font.pixelSize: 11
            font.weight: hc.active ? Font.DemiBold : Font.Normal
            color: hc.active ? app.fg : app.muted
        }
        Rectangle { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 1; height: 14; color: app.line }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (app.sortKey === hc.key) app.sortDesc = !app.sortDesc;
                else { app.sortKey = hc.key; app.sortDesc = hc.key !== "name" && hc.key !== "user"; }
            }
        }
    }

    // Gráfica de historial: apilada (CPU), línea única rellena (memoria) o dos líneas (disco/red)
    component Chart: Canvas {
        id: ch
        property int tick: 0
        property string mode: "lines"
        property var a: []
        property var b: []
        property color colorA: "red"
        property color colorB: "blue"
        property real fixedMax: 0
        onTickChanged: requestPaint()
        onModeChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            // rejilla
            ctx.strokeStyle = app.dark ? "#2e2e30" : "#ececee";
            ctx.lineWidth = 1;
            for (let i = 1; i < 4; i++) {
                const y = Math.round(height * i / 4) + 0.5;
                ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(width, y); ctx.stroke();
            }
            const n = app.histLen;
            const step = width / (n - 1);
            let max = fixedMax;
            if (!max) {
                for (const v of ch.a.concat(ch.b)) max = Math.max(max, v);
                max = Math.max(max * 1.15, 1024);
            }
            const X = (i, len) => width - (len - 1 - i) * step;
            const Y = v => height - Math.min(1, v / max) * (height - 2) - 1;
            function area(vals, base, color, alpha) {
                if (vals.length < 2) return;
                ctx.beginPath();
                for (let i = 0; i < vals.length; i++) {
                    const y = Y(vals[i] + (base ? base[i] : 0));
                    i === 0 ? ctx.moveTo(X(i, vals.length), y) : ctx.lineTo(X(i, vals.length), y);
                }
                ctx.lineTo(X(vals.length - 1, vals.length), height);
                ctx.lineTo(X(0, vals.length), height);
                ctx.closePath();
                ctx.globalAlpha = alpha; ctx.fillStyle = color; ctx.fill(); ctx.globalAlpha = 1;
            }
            function stroke(vals, base, color) {
                if (vals.length < 2) return;
                ctx.beginPath();
                for (let i = 0; i < vals.length; i++) {
                    const y = Y(vals[i] + (base ? base[i] : 0));
                    i === 0 ? ctx.moveTo(X(i, vals.length), y) : ctx.lineTo(X(i, vals.length), y);
                }
                ctx.strokeStyle = color; ctx.lineWidth = 1.5; ctx.stroke();
            }
            if (mode === "stacked") {
                // sistema abajo, usuario encima
                const len = Math.min(a.length, b.length);
                const sys = a.slice(-len);
                const usr = b.slice(-len);
                area(usr, sys, colorB, 0.55); stroke(usr, sys, colorB);
                area(sys, null, colorA, 0.65); stroke(sys, null, colorA);
            } else if (mode === "single") {
                area(a, null, colorA, 0.45); stroke(a, null, colorA);
            } else {
                area(a, null, colorA, 0.25); stroke(a, null, colorA);
                area(b, null, colorB, 0.25); stroke(b, null, colorB);
            }
        }
    }
}
