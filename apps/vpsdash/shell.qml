import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

// Quantum VPS: dashboard quản lý VPS (service systemd, docker, tiến trình) + monitoring.
// App độc lập (tiến trình Quickshell riêng, như Quantum Store): mở bằng launcher quantum-vps.
// Danh sách máy: ~/.config/quantum/vps.json  {"hosts":[{"name":"my-vps","host":"user@1.2.3.4","port":22,"key":"~/.ssh/id_ed25519"}]}
// Máy "local" luôn có. Dữ liệu: collector.py (local hoặc qua SSH, không cần cài gì trên VPS ngoài python3).
ShellRoot {
    id: app

    readonly property string dir: Quickshell.shellDir
    readonly property string cfgPath: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/vps.json"

    // ------------------------------------------------------------------ ajustes del shell (solo lectura)
    property var settings: ({})
    property var colors: ({})
    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/settings.json"
        watchChanges: true; printErrors: false
        onFileChanged: reload()
        onLoaded: { try { app.settings = JSON.parse(text()); } catch (e) {} }
    }
    FileView {
        path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quantum/colors.json"
        watchChanges: true; printErrors: false
        onFileChanged: reload()
        onLoaded: { try { app.colors = JSON.parse(text()); } catch (e) {} }
    }
    readonly property string lang: settings.ui?.lang === "en" ? "en" : "vi"
    function tr(vi: string, en: string): string { return app.lang === "en" ? en : vi; }

    readonly property bool dark: (colors.mode ?? settings.appearance?.mode ?? "dark") !== "light"
        readonly property color win: dark ? "#141415" : "#f5f5f7"
        readonly property color side: dark ? "#171718" : "#e8e8ea"
        readonly property color card: dark ? "#1a1a1c" : "#ffffff"
        readonly property color cardHover: dark ? "#222225" : "#ececee"
        readonly property color fg: dark ? "#ececee" : "#1d1d1f"
        readonly property color muted: dark ? "#85858b" : "#6e6e73"
        readonly property color line: dark ? "#272729" : "#d8d8dc"
    readonly property color accent: settings.appearance?.accent || "#2f6bff"
    readonly property color good: "#30d158"
    readonly property color warn: "#ff9f0a"
    readonly property color danger: "#ff453a"
    readonly property string iconFont: "Material Symbols Rounded"

    // ------------------------------------------------------------------ máy
    property var hosts: [{ name: "local", host: "local", port: 22, key: "" }]
    property int cur: 0
    readonly property var curHost: hosts[Math.min(cur, hosts.length - 1)]
    FileView {
        id: cfg
        path: app.cfgPath
        printErrors: false
        onLoaded: {
            try {
                const hs = JSON.parse(text()).hosts ?? [];
                app.hosts = [{ name: "local", host: "local", port: 22, key: "" }].concat(hs.filter(h => h.host));
            } catch (e) {}
        }
    }
    function saveHosts() {
        cfg.setText(JSON.stringify({ hosts: hosts.slice(1) }, null, 2) + "\n");
    }
    function addHost(spec: string) {
        spec = spec.trim();
        if (!/^[A-Za-z0-9_.@:-]+$/.test(spec) || spec.startsWith("-")) { toast(tr("Địa chỉ không hợp lệ", "Invalid address"), true); return; }
        hosts = hosts.concat([{ name: spec.split("@").pop(), host: spec, port: 22, key: "" }]);
        saveHosts(); cur = hosts.length - 1;
    }
    function removeHost(i: int) {
        if (i < 1) return;
        hosts = hosts.filter((h, k) => k !== i);
        cur = 0; saveHosts();
    }

    // ------------------------------------------------------------------ dữ liệu
    property var info: ({})
    property var st: null
    property string conn: "connecting"      // connecting | ok | error
    property string errText: ""
    property string page: "overview"        // overview | services | docker | procs
    property string query: ""           // chuỗi lọc đã áp dụng (sau debounce)
    property string typed: ""           // chuỗi đang gõ trong ô tìm kiếm
    onTypedChanged: typed === "" ? (query = "") : searchTimer.restart()
    Timer { id: searchTimer; interval: 220; onTriggered: app.query = app.typed }
    property string tab: "all"          // tab lọc của trang hiện tại (container: theo runtime)
    property string dockState: "all"    // container: all | running | stopped
    property string sortKey: "name"
    property bool machinesOpen: true
    property bool addOpen: false
    readonly property var sortOpts: page === "services" ? ["name", "status"] : page === "docker" ? ["name", "state"] : ["cpu", "mem", "name"]
    function sortLabel(k: string): string {
        return ({ name: tr("Tên", "Name"), status: tr("Trạng thái", "Status"), state: tr("Trạng thái", "State"), cpu: "CPU", mem: "RAM" })[k] ?? k;
    }
    function cycleSort() { sortKey = sortOpts[(sortOpts.indexOf(sortKey) + 1) % sortOpts.length]; }
    onPageChanged: { typed = ""; query = ""; tab = "all"; dockState = "all"; sortKey = sortOpts[0]; confirmReq = null; if (isSec) pollSec(); }
    function cap(s: string): string { return s ? s.charAt(0).toUpperCase() + s.slice(1) : ""; }
    property string logId: ""
    property string logText: ""
    property string toastMsg: ""
    property bool toastErr: false

    function toast(m: string, err: bool) { toastMsg = m; toastErr = err; toastTimer.restart(); }
    Timer { id: toastTimer; interval: 4000; onTriggered: app.toastMsg = "" }

    // ------------------------------------------------------------------ nút cửa sổ (đỏ / vàng / xanh)
    // App tự vẽ header nên không có thanh hyprbars: nút gọi các hàm cửa sổ của Hyprland (minimize.lua).
    function winAction(a: string): void {
        if (a === "close") Qt.quit();
        else if (a === "min") Quickshell.execDetached(["hyprctl", "eval", "cael_minimize('')"]);
        else Quickshell.execDetached(["hyprctl", "eval", "cael_toggle_size('')"]);
    }

    // ------------------------------------------------------------------ bảo mật / web (ufw, fail2ban, nginx, cổng mở)
    property var sec: ({})              // { ports|ufw|f2b|nginx: payload của collector }
    readonly property var tools: info.tools ?? ({})
    readonly property bool isSec: page === "ports" || page === "ufw" || page === "f2b" || page === "nginx"
    readonly property bool listPage: page === "services" || page === "docker" || page === "procs"
    readonly property var secPorts: sec.ports ?? null
    readonly property var secUfw: sec.ufw ?? null
    readonly property var secF2b: sec.f2b ?? null
    readonly property var secNg: sec.nginx ?? null
    readonly property bool hasPending: Object.keys(pending).length > 0
    property string ufwAct: "allow"
    property int f2bJail: 0
    property bool showPermNg: false
    property bool permWrite: true
    property var confirmReq: null       // { title, msg, label, line }
    function askConfirm(title: string, msg: string, label: string, line: string) { confirmReq = { title: title, msg: msg, label: label, line: line }; }
    function pollSec() { if (isSec && conn === "ok" && proc.running) proc.write("sec " + page + "\n"); }
    Timer { interval: 5000; repeat: true; triggeredOnStart: true; running: app.isSec && app.conn === "ok"; onTriggered: app.pollSec() }
    Timer { id: secSoon; interval: 500; onTriggered: app.pollSec() }
    function fixPage() {
        if ((page === "ufw" && !tools.ufw) || (page === "f2b" && !tools.fail2ban) || (page === "nginx" && !tools.nginx)) page = "overview";
    }
    // lệnh cấp sudo không mật khẩu cho đúng các lệnh app cần (chạy một lần trên VPS)
    function sudoSnippet(write: bool): string {
        const t = tools, c = [];
        if (t.ufw) { c.push(t.ufw + " status verbose", t.ufw + " status numbered");
            if (write) c.push(t.ufw + " allow *", t.ufw + " deny *", t.ufw + " --force delete *", t.ufw + " --force enable", t.ufw + " disable", t.ufw + " reload"); }
        if (t.fail2ban) { c.push(t.fail2ban + " status", t.fail2ban + " status *", t.fail2ban + " get * ignoreip");
            if (write) c.push(t.fail2ban + " set * banip *", t.fail2ban + " set * unbanip *", t.fail2ban + " reload"); }
        if (t.nginx) { c.push(t.nginx + " -t"); if (write && t.systemctl) c.push(t.systemctl + " reload nginx"); }
        return "sudo tee /etc/sudoers.d/quantum-vps >/dev/null <<'EOF'\n" + (info.user || "USER") + " ALL=(root) NOPASSWD: " + c.join(", ")
            + "\nEOF\nsudo chmod 440 /etc/sudoers.d/quantum-vps && sudo visudo -cf /etc/sudoers.d/quantum-vps";
    }

    // thao tác đang chờ collector trả lời: { <unit|container|pid>: "restart" | "stop" | … }
    property var pending: ({})
    property bool logLoading: false
    // popup cấu hình service (unit file / thuộc tính / file cấu hình)
    property string cfgUnit: ""
    property bool cfgLoading: false
    property var cfgData: null
    // hiện giá trị bí mật theo từng trường (icon con mắt): mặc định luôn ẩn, lấy giá trị gốc từ collector khi bấm, tự ẩn lại sau 30 s
    property var revealed: ({})         // slot -> giá trị gốc đang hiện
    property var revealBusy: ({})
    property var revealSlots: ({})      // id rN -> slot
    property int revealSeq: 0
    Timer { id: revealTimer; interval: 30000; onTriggered: app.hideAllReveal() }
    function hideAllReveal() { revealed = ({}); revealBusy = ({}); revealSlots = ({}); }
    function toggleReveal(slot: string, tail: string) {
        if (revealed[slot] !== undefined) { const r = Object.assign({}, revealed); delete r[slot]; revealed = r; return; }
        if (revealBusy[slot] || !proc.running || tail === "") return;
        const id = "r" + (++revealSeq);
        revealSlots = Object.assign({}, revealSlots, { [id]: slot });
        revealBusy = Object.assign({}, revealBusy, { [slot]: true });
        proc.write("rv " + id + " " + tail + "\n");
    }
    // lệnh reveal cho một trường key-value (thuộc tính systemd / env / label của container)
    function revealCmdItem(tab: string, k: string): string {
        if (/\s/.test(k)) return "";
        if (cfgKind === "ct") return tab === "env" ? "env " + cfgRt + " " + cfgUnit + " " + k : tab === "labels" ? "label " + cfgRt + " " + cfgUnit + " " + k : "";
        return tab === "props" && k === "Environment" ? "prop " + cfgUnit + " Environment" : "";
    }
    readonly property string cfgKey: cfgKind === "ct" ? cfgRt + ":" + cfgUnit : cfgUnit
    onCfgUnitChanged: hideAllReveal()
    onCfgTabChanged: hideAllReveal()
    property string cfgKind: "svc"      // svc (systemd) | ct (container)
    property string cfgRt: ""           // runtime của container
    property string cfgTab: "unit"      // svc: unit | props | files   ·   ct: overview | net | storage | env | labels | json | files
    readonly property var cfgTabs: {
        if (cfgKind !== "ct") return [{ id: "unit", l: "Unit file", n: -1 }, { id: "props", l: tr("Thuộc tính", "Properties"), n: -1 }, { id: "files", l: tr("File cấu hình", "Config files"), n: cfgData?.files?.length ?? 0 }];
        const all = [{ id: "overview", l: tr("Tổng quan", "Overview") }, { id: "net", l: tr("Cổng & mạng", "Ports & network") }, { id: "storage", l: "Volumes" },
                     { id: "env", l: tr("Biến môi trường", "Environment") }, { id: "labels", l: "Labels" }, { id: "json", l: "JSON" }];
        const t = cfgData ? all.filter(x => x.id === "json" || cfgData.tabs?.[x.id]) : all;
        if ((cfgData?.files?.length ?? 0) > 0) t.push({ id: "files", l: tr("File compose", "Compose files"), n: cfgData.files.length });
        return t;
    }
    function cfgReadLine(n: int): string { return cfgKind === "ct" ? "dcfgread " + cfgRt + " " + cfgUnit + " " + n : "cfgread " + cfgUnit + " " + n; }
    property int cfgFile: -1
    property bool cfgFileLoading: false
    property var cfgFileData: null
    Timer { id: cfgTimer; interval: 20000; onTriggered: if (app.cfgLoading) { app.cfgLoading = false; app.cfgData = { cat: "", groups: [], files: [], err: app.tr("Hết thời gian chờ", "Timed out") }; } }
    // tô màu cú pháp kiểu INI / unit file (đã escape HTML)
    function cfgHtml(line: string): string {
        const esc = s => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/ /g, "&nbsp;");
        const sec = dark ? "#64a8ff" : "#0a64d0", key = dark ? "#ffb340" : "#a85a00", num = dark ? "#8fd18f" : "#1a7a3a", mut = muted.toString();
        if (/^\s*$/.test(line)) return "&nbsp;";
        if (/^\s*[#;]/.test(line)) return line.startsWith("# /") ? "<b style='color:" + sec + "'>" + esc(line) + "</b>" : "<span style='color:" + mut + "'>" + esc(line) + "</span>";
        if (/^\s*\[[^\]]+\]\s*$/.test(line)) return "<b style='color:" + sec + "'>" + esc(line) + "</b>";
        const jm = /^(\s*)("(?:[^"\\]|\\.)*")(\s*:\s*)(.*)$/.exec(line);
        if (jm) return esc(jm[1]) + "<span style='color:" + key + "'>" + esc(jm[2]) + "</span><span style='color:" + mut + "'>" + esc(jm[3]) + "</span>"
            + (/^(-?\d+(\.\d+)?|true|false|null),?$/.test(jm[4]) ? "<span style='color:" + num + "'>" + esc(jm[4]) + "</span>" : esc(jm[4]).replace(/•+/g, s => "<span style='color:" + mut + "'>" + s + "</span>"));
        const m = /^(\s*)([A-Za-z0-9_.\-@\/]+)(\s*[=:]\s*|\s+)(.*)$/.exec(line);
        if (m && (m[3].indexOf("=") >= 0 || m[3].indexOf(":") >= 0))
            return esc(m[1]) + "<span style='color:" + key + "'>" + esc(m[2]) + "</span><span style='color:" + mut + "'>" + esc(m[3]) + "</span>"
                + (/^\d+[A-Za-z%]*$/.test(m[4]) || /^(yes|no|true|false|on|off)$/i.test(m[4]) ? "<span style='color:" + num + "'>" + esc(m[4]) + "</span>" : esc(m[4]).replace(/•+/g, s => "<span style='color:" + mut + "'>" + s + "</span>"));
        return esc(line);
    }
    property string logFilter: "all"    // all | err | warn | ok
    // phân loại từng dòng log: đỏ (lỗi), vàng (cảnh báo), xanh (thành công); còn lại trung tính
    function logLevel(line: string): string {
        if (!line) return "";
        const s = line.toLowerCase();
        if (/\bunban\b/.test(s)) return "ok";
        if (s.includes("không đọc được") || s.includes("hết thời gian")) return "err";
        if (/\b(error|err|failed|failure|fatal|critical|crit|emerg|panic|denied|refused|abort(ed)?|segfault|exception|traceback|killed|oom|unable|cannot|can't|could not|no such)\b/.test(s)) return "err";
        if (/\b(warn|warning|deprecated|retry(ing)?|timeout|timed out|invalid|unauthori[sz]ed|not found|ignored?|disconnect(ed)?|connection closed|too many|ban|found|notice|slow|stopping|stopped|reset)\b/.test(s)) return "warn";
        if (/\b(started|success(ful(ly)?)?|accepted|ready|listening|finished|reached|reloaded|loaded|enabled|passed|done|completed?|unban|syntax is ok|ok|running|active)\b/.test(s)) return "ok";
        return "";
    }
    readonly property var logParsed: logText === "" ? [] : logText.replace(/\n$/, "").split("\n").map((t, i) => ({ t: t, n: i + 1, lv: logLevel(t) }))
    readonly property var logShown: logFilter === "all" ? logParsed : logParsed.filter(x => x.lv === logFilter)
    readonly property var logCounts: ({ err: logParsed.filter(x => x.lv === "err").length, warn: logParsed.filter(x => x.lv === "warn").length, ok: logParsed.filter(x => x.lv === "ok").length })
    readonly property color logRed: dark ? "#ff6b61" : "#d70015"
    readonly property color logYellow: dark ? "#ffd60a" : "#a67c00"
    readonly property color logGreen: dark ? "#32d74b" : "#1a8f3a"
    function logColor(lv: string): color { return lv === "err" ? logRed : lv === "warn" ? logYellow : lv === "ok" ? logGreen : fg; }
    function clearPending(key: string) { const p = Object.assign({}, pending); delete p[key]; pending = p; }
    Timer { id: pendTimer; interval: 65000; onTriggered: app.pending = ({}) }
    Timer { id: logTimer; interval: 20000; onTriggered: if (app.logLoading) { app.logLoading = false; app.logText = app.tr("(hết thời gian chờ log)", "(timed out waiting for logs)"); } }
    function send(line: string) {
        if (!proc.running) return;
        const p = line.trim().split(/\s+/), key = p[p.length - 1];
        if (p[0] === "logs" || p[0] === "dlogs" || (p[0] === "nginx" && p[1] === "test")) {
            logId = key; logText = ""; logFilter = "all"; logLoading = true; logTimer.restart();   // mở khung log ngay, hiện loading
        } else if (p[0] === "dcfg") {
            cfgKind = "ct"; cfgRt = p[1]; cfgUnit = key; cfgData = null; cfgTab = "overview"; cfgFile = -1; cfgFileData = null; cfgFileLoading = false; cfgLoading = true; cfgTimer.restart();
        } else if (p[0] === "cfg") {
            cfgKind = "svc"; cfgRt = ""; cfgUnit = key; cfgData = null; cfgTab = "unit"; cfgFile = -1; cfgFileData = null; cfgFileLoading = false; cfgLoading = true; cfgTimer.restart();
        } else if (p[0] === "cfgread" || p[0] === "dcfgread") {
            cfgFile = parseInt(key); cfgFileData = null; cfgFileLoading = true;
        } else {
            pending = Object.assign({}, pending, { [key]: p[0] === "kill" ? "kill" : p[1] });
            pendTimer.restart();
        }
        proc.write(line + "\n");
    }
    function pendLabel(act: string): string {
        return ({ start: "Starting…", stop: "Stopping…", restart: "Restarting…", enable: "Enabling…", disable: "Disabling…", kill: "Killing…" })[act] ?? "…";
    }
    // tooltip (vẽ ở lớp phủ của vùng trang để không bị ListView cắt)
    property string tipText: ""
    property real tipX: 0
    property real tipY: 0
    property real tipH: 0
    function showTip(item: Item, text: string) { const p = item.mapToItem(pageArea, item.width / 2, 0); tipX = p.x; tipY = p.y; tipH = item.height; tipText = text; }
    function hideTip() { tipText = ""; }
    // Kết nối: chỉ báo "không kết nối được" sau 30 s vẫn chưa có dữ liệu; trong lúc đó tự thử lại (2 s/lần).
    readonly property int connectTimeout: 30
    property int elapsed: 0             // giây đã chờ kết nối
    property int attempt: 0             // số lần thử lại
    property bool restarting: false     // true khi chủ động dừng tiến trình để nối lại (bỏ qua onExited)
    function reconnect() {
        st = null; info = ({}); conn = "connecting"; errText = ""; logId = ""; logLoading = false; cfgUnit = ""; pending = ({}); sec = ({}); confirmReq = null; hideTip(); attempt = 0; elapsed = 0;
        retryTimer.stop(); giveUp.restart();
        if (proc.running) { restarting = true; proc.running = false; }
        startTimer.restart();
    }
    Timer { id: giveUp; interval: app.connectTimeout * 1000
        onTriggered: if (app.conn !== "ok") { app.conn = "error"; retryTimer.stop(); proc.running = false; } }
    Timer { id: retryTimer; interval: 2000; onTriggered: startTimer.restart() }
    Timer { interval: 1000; repeat: true; running: app.conn === "connecting"; onTriggered: app.elapsed++ }
    onCurChanged: reconnect()
    Timer {
        id: startTimer; interval: 150
        onTriggered: {
            if (proc.running) { startTimer.restart(); return; }   // chờ tiến trình cũ thoát hẳn rồi mới nối lại
            const h = app.curHost;
            proc.command = h.host === "local"
                ? ["python3", "-I", app.dir + "/collector.py", "local"]
                : ["python3", "-I", app.dir + "/collector.py", h.host, String(h.port ?? 22), h.key ?? ""];
            proc.running = true;
        }
    }
    Process {
        id: proc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: l => {
                let m; try { m = JSON.parse(l); } catch (e) { return; }
                if (m.t === "hello") { app.info = m; app.fixPage(); }
                else if (m.t === "reveal") {
                    const slot = app.revealSlots[m.key];
                    const b = Object.assign({}, app.revealBusy); delete b[slot]; app.revealBusy = b;
                    if (m.value === null || m.value === undefined) app.toast(m.err || app.tr("Không lấy được giá trị", "Could not get the value"), true);
                    else { app.revealed = Object.assign({}, app.revealed, { [slot]: m.value }); revealTimer.restart(); }
                }
                else if (m.t === "cfg") { if (m.id === app.cfgUnit) { app.cfgData = m; app.cfgLoading = false; } }
                else if (m.t === "cfgfile") { if (m.id === app.cfgUnit && m.n === app.cfgFile) { app.cfgFileData = m; app.cfgFileLoading = false; } }
                else if (m.t === "sec") { const s = Object.assign({}, app.sec); s[m.scope] = m; app.sec = s; }
                else if (m.t === "stat") { app.st = m; app.conn = "ok"; app.attempt = 0; giveUp.stop(); retryTimer.stop(); }
                else if (m.t === "logs") { if (m.id === app.logId) { app.logText = m.text || app.tr("(trống)", "(empty)"); app.logLoading = false; } }
                else if (m.t === "result") { if (m.id) app.clearPending(m.id); if (app.isSec) secSoon.restart(); app.toast(m.msg || (m.ok ? "OK" : "Error"), !m.ok); }
            }
        }
        stderr: SplitParser { onRead: l => { app.errText = l; } }
        onExited: code => {
            if (app.restarting) { app.restarting = false; return; }
            if (app.conn === "error") return;
            if (app.conn === "ok") { app.conn = "connecting"; app.elapsed = 0; giveUp.restart(); }   // mất kết nối giữa chừng: thử nối lại
            app.attempt++; retryTimer.restart();
        }
    }
    Component.onCompleted: startTimer.start()

    // ------------------------------------------------------------------ tiện ích
    function bytes(b: real): string {
        const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0;
        while (b >= 1024 && i < 4) { b /= 1024; i++; }
        return (i > 1 ? b.toFixed(1) : Math.round(b)) + " " + u[i];
    }
    function dur(s: real): string {
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        return (d ? d + "d " : "") + h + "h " + m + "m";
    }
    function level(p: real): color { return p >= 90 ? danger : p >= 70 ? warn : good; }
    function svcTone(s): string { return s.active === "failed" ? "bad" : s.active === "activating" || s.active === "deactivating" ? "busy" : s.active === "active" ? (s.sub === "running" ? "good" : "muted") : "muted"; }
    function svcLabel(s): string { return s.active === "active" ? cap(s.sub) : cap(s.active); }
    function dockTone(c): string { return c.state === "running" ? "good" : c.state === "restarting" ? "busy" : c.state === "dead" ? "bad" : "muted"; }
    function svcTab(s): string { return s.active === "failed" ? "failed" : s.active === "active" ? "running" : "inactive"; }
    readonly property var svcAll: st?.services ?? []
    readonly property var svcList: {
        const q = query.toLowerCase();
        const r = svcAll.filter(s => (tab === "all" || svcTab(s) === tab) && (!q || s.unit.toLowerCase().includes(q) || s.desc.toLowerCase().includes(q)));
        const rank = s => s.active === "failed" ? 0 : s.active === "active" ? 1 : 2;
        return r.sort((a, b) => (sortKey === "status" ? rank(a) - rank(b) : 0) || a.unit.localeCompare(b.unit));
    }
    readonly property var dockAll: st?.docker ?? []
    readonly property var dockList: {
        const q = query.toLowerCase();
        const r = dockAll.filter(c => (tab === "all" || c.rt === tab) && (dockState === "all" || (dockState === "running") === (c.state === "running")) && (!q || c.name.toLowerCase().includes(q) || c.image.toLowerCase().includes(q)));
        return r.sort((a, b) => (sortKey === "state" ? (a.state === "running" ? 0 : 1) - (b.state === "running" ? 0 : 1) : 0) || a.name.localeCompare(b.name));
    }
    readonly property var procList: {
        const q = query.toLowerCase();
        const all = (st?.procs ?? []).slice();
        const r = q ? all.filter(p => p.name.toLowerCase().includes(q) || p.user.toLowerCase().includes(q) || String(p.pid) === q) : all.slice(0, 20);
        return r.sort((a, b) => sortKey === "mem" ? b.mem - a.mem : sortKey === "name" ? a.name.localeCompare(b.name) : b.cpu - a.cpu);
    }
    readonly property int failedCount: svcAll.filter(s => s.active === "failed").length
    readonly property var tabs: {
        if (page === "services") return [
            { id: "all", label: tr("Tất cả", "All services"), n: svcAll.length },
            { id: "running", label: "Running", n: svcAll.filter(s => svcTab(s) === "running").length },
            { id: "failed", label: "Failed", n: failedCount },
            { id: "inactive", label: "Inactive", n: svcAll.filter(s => svcTab(s) === "inactive").length }];
        if (page === "docker") return [{ id: "all", label: tr("Tất cả", "All"), n: dockAll.length }].concat(
            (info.runtimes ?? []).map(r => ({ id: r, label: cap(r), n: dockAll.filter(c => c.rt === r).length })));
        return [{ id: "all", label: tr("Top tiến trình", "Top processes"), n: -1 }];
    }
    readonly property int shownCount: page === "services" ? svcList.length : page === "docker" ? dockList.length : procList.length
    readonly property string pageTitle: ({ overview: tr("Tổng quan", "Overview"), services: tr("Service hệ thống", "System services"), docker: tr("Service container", "Container services"), procs: tr("Tiến trình", "Processes"),
        ports: tr("Cổng đang mở", "Listening ports"), ufw: "UFW Firewall", f2b: "Fail2ban", nginx: "Nginx" })[page]

    IpcHandler {
        target: "vps"
        function page(p: string): void { app.page = p; }
        function search(q: string): void { app.typed = q; }
        function tab(t: string): void { app.tab = t; }
        function host(i: int): void { app.cur = i; }
        function state(): string { return "conn=" + app.conn + " elapsed=" + app.elapsed + " attempt=" + app.attempt + " st=" + (app.st ? "yes" : "no") + " pending=" + JSON.stringify(app.pending) + " logLoading=" + app.logLoading + " sec=" + Object.keys(app.sec).join(",") + " cfg=" + (app.cfgData ? ((app.cfgData.cat ?? "").split("\n").length + "L/" + (app.cfgData.groups ?? []).length + "G/" + (app.cfgData.files ?? []).length + "F/tabs:" + Object.keys(app.cfgData.tabs ?? {}).join("+") + (app.cfgData.err ? "/ERR:" + app.cfgData.err : "")) : "-") + " kind=" + app.cfgKind + " cfgfile=" + (app.cfgFileData ? (app.cfgFileData.text.length + (app.cfgFileData.error ? "E:" + app.cfgFileData.error : "")) : "-") + " log=" + app.logParsed.length + "/" + JSON.stringify(app.logCounts) + " tools=" + Object.keys(app.tools).filter(k => app.tools[k]).join(","); }
        function logs(unit: string): void { app.send("logs " + unit); }
        function logfilter(f: string): void { app.logFilter = f; }
        function cfg(unit: string): void { app.send("cfg " + unit); }
        function dcfg(rt: string, name: string): void { app.send("dcfg " + rt + " " + name); }
        function cfgtab(t: string): void { app.cfgTab = t; }
        function cfgread(n: int): void { app.send(app.cfgReadLine(n)); }
        function close(): void { Qt.quit(); }
    }

    // ------------------------------------------------------------------ cửa sổ
    FloatingWindow {
        id: window
        title: "Quantum VPS"
        visible: true
        onVisibleChanged: if (!visible) Qt.quit()
        implicitWidth: 1180
        implicitHeight: 740
        minimumSize: Qt.size(900, 540)
        color: app.win

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // ====================================================== thanh bên
            Rectangle {
                Layout.fillHeight: true
                implicitWidth: 236
                color: app.side
                Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: app.line }
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 0; spacing: 0

                    // thương hiệu
                    Item {
                        Layout.fillWidth: true; implicitHeight: 56
                        DragZone { }
                        Row {
                            anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 18; spacing: 14
                            WinButtons { anchors.verticalCenter: parent.verticalCenter }
                            Rectangle { width: 22; height: 22; radius: 6; color: app.accent
                                Sym { anchors.centerIn: parent; text: "dns"; size: 14; color: "#fff" } }
                            Txt { anchors.verticalCenter: parent.verticalCenter; text: "Quantum VPS"; size: 14; bold: true }
                        }
                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true; Layout.margins: 12; Layout.topMargin: 16; spacing: 2
                        Txt { text: "MENU"; size: 10; bold: true; color: app.muted; Layout.leftMargin: 8; Layout.bottomMargin: 6 }
                        NavItem { icon: "home"; label: app.tr("Tổng quan", "Overview"); active: app.page === "overview"; onClicked: app.page = "overview" }
                        Item { implicitHeight: 6 }
                        Txt { text: "SERVICES"; size: 10; bold: true; color: app.muted; Layout.leftMargin: 8; Layout.bottomMargin: 6 }
                        NavItem { icon: "settings_suggest"; label: app.tr("Service hệ thống", "System services"); active: app.page === "services"; badge: app.failedCount > 0 ? String(app.failedCount) : ""; onClicked: app.page = "services" }
                        NavItem { icon: "deployed_code"; label: app.tr("Service container", "Container services"); active: app.page === "docker"; badge: app.dockAll.length > 0 ? String(app.dockAll.length) : ""; badgeColor: app.muted; onClicked: app.page = "docker" }
                        NavItem { icon: "memory"; label: app.tr("Tiến trình", "Processes"); active: app.page === "procs"; onClicked: app.page = "procs" }

                        Item { implicitHeight: 6 }
                        Txt { text: "SECURITY & WEB"; size: 10; bold: true; color: app.muted; Layout.leftMargin: 8; Layout.bottomMargin: 6 }
                        NavItem { icon: "lan"; label: app.tr("Cổng đang mở", "Open ports"); active: app.page === "ports"; onClicked: app.page = "ports" }
                        NavItem { icon: "local_fire_department"; label: "Firewall (ufw)"; visible: !!app.tools.ufw; active: app.page === "ufw"; onClicked: app.page = "ufw" }
                        NavItem { icon: "shield"; label: "Fail2ban"; visible: !!app.tools.fail2ban; active: app.page === "f2b"; onClicked: app.page = "f2b" }
                        NavItem { icon: "language"; label: "Nginx"; visible: !!app.tools.nginx; active: app.page === "nginx"; onClicked: app.page = "nginx" }

                        Item { implicitHeight: 12 }
                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: app.line }
                        Item { implicitHeight: 12 }
                        Txt { text: "OTHER"; size: 10; bold: true; color: app.muted; Layout.leftMargin: 8; Layout.bottomMargin: 6 }
                        NavItem { icon: "sync"; label: app.tr("Kết nối lại", "Reconnect"); onClicked: app.reconnect() }
                        NavItem { icon: "tune"; label: app.tr("Mở vps.json", "Open vps.json"); onClicked: Quickshell.execDetached(["xdg-open", app.cfgPath]) }
                    }
                    Item { Layout.fillHeight: true }
                    Txt {
                        visible: app.info.host !== undefined; text: (app.info.os ?? "") + " · " + (app.info.kernel ?? ""); size: 10; color: app.muted
                        Layout.leftMargin: 20; Layout.bottomMargin: 14; Layout.fillWidth: true; Layout.rightMargin: 12; elide: Text.ElideRight
                    }
                }
            }

            // ====================================================== nội dung
            ColumnLayout {
                Layout.fillWidth: true; Layout.fillHeight: true; spacing: 0

                // ---- thanh trên: breadcrumb + hành động
                Item {
                    Layout.fillWidth: true; implicitHeight: 56
                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
                    DragZone { }
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 20; anchors.rightMargin: 20; spacing: 8
                        // tab máy chủ (local / vps / …) ở góc trên
                        Repeater {
                            model: app.hosts
                            delegate: Rectangle {
                                id: mt
                                required property var modelData
                                required property int index
                                readonly property bool on: app.cur === index
                                implicitWidth: mtr.implicitWidth + 24; implicitHeight: 32; radius: 8
                                color: on ? app.cardHover : (mtm.containsMouse ? Qt.rgba(1, 1, 1, app.dark ? 0.04 : 0) : "transparent")
                                border.width: on ? 1 : 0; border.color: app.line
                                MouseArea { id: mtm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: app.cur = mt.index }
                                Row {
                                    id: mtr; anchors.centerIn: parent; spacing: 8
                                    Sym { text: mt.index === 0 ? "computer" : "dns"; size: 16; color: mt.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                    Txt { text: mt.modelData.name; size: 13; bold: mt.on; color: mt.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                    Rectangle { visible: mt.on; width: 7; height: 7; radius: 4; anchors.verticalCenter: parent.verticalCenter
                                        color: app.conn === "ok" ? app.good : app.conn === "error" ? app.danger : app.warn }
                                    Sym { visible: mt.index > 0 && mtm.containsMouse; text: "close"; size: 14; color: app.muted; anchors.verticalCenter: parent.verticalCenter
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.removeHost(mt.index) } }
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Btn { icon: "cable"; tip: app.tr("Thêm VPS mới qua SSH (user@host)", "Add a new VPS over SSH (user@host)"); text: app.tr("Kết nối máy", "Connect machine"); onClicked: app.addOpen = !app.addOpen }
                        Btn { primary: true; icon: "refresh"; tip: app.tr("Kết nối lại và tải lại dữ liệu", "Reconnect and reload data"); text: app.tr("Làm mới", "Refresh"); onClicked: app.reconnect() }
                    }
                }

                // ---- vùng trang
                Item {
                    id: pageArea
                    Layout.fillWidth: true; Layout.fillHeight: true

                    // trạng thái kết nối: loading (tối đa 30 s) → lỗi
                    ColumnLayout {
                        anchors.centerIn: parent; spacing: 12
                        visible: app.conn !== "ok"
                        Item {
                            Layout.alignment: Qt.AlignHCenter; implicitWidth: 56; implicitHeight: 56
                            // vòng loading
                            Canvas {
                                id: spin; anchors.fill: parent; visible: app.conn === "connecting"
                                property real a: 0
                                NumberAnimation on a { from: 0; to: 6.2832; duration: 1100; loops: Animation.Infinite; running: app.conn === "connecting" }
                                onAChanged: requestPaint()
                                onPaint: {
                                    const c = getContext("2d"); c.reset(); c.lineCap = "round"; c.lineWidth = 4;
                                    c.strokeStyle = Qt.rgba(0.5, 0.5, 0.55, 0.22);
                                    c.beginPath(); c.arc(28, 28, 22, 0, 6.2832); c.stroke();
                                    c.strokeStyle = app.accent;
                                    c.beginPath(); c.arc(28, 28, 22, a, a + 1.9); c.stroke();
                                }
                            }
                            Sym { anchors.centerIn: parent; visible: app.conn === "connecting"; text: "dns"; size: 20; color: app.accent }
                            Sym { anchors.centerIn: parent; visible: app.conn === "error"; text: "cloud_off"; size: 46; color: app.danger }
                        }
                        Txt { Layout.alignment: Qt.AlignHCenter; size: 16; bold: true
                            text: app.conn === "error" ? app.tr("Không kết nối được", "Connection failed") : app.tr("Đang kết nối tới ", "Connecting to ") + app.curHost.name + "…" }
                        Txt { Layout.alignment: Qt.AlignHCenter; size: 12; color: app.muted
                            text: app.conn === "error" ? app.tr("Không phản hồi sau ", "No response after ") + app.connectTimeout + "s"
                                : app.elapsed + "s / " + app.connectTimeout + "s" + (app.attempt > 0 ? "  ·  " + app.tr("thử lại lần ", "retry ") + app.attempt : "") }
                        Bar { visible: app.conn === "connecting"; Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 220; pct: 100 * app.elapsed / app.connectTimeout
                            implicitHeight: 4 }
                        Txt { Layout.alignment: Qt.AlignHCenter; visible: app.errText !== ""; text: app.errText; size: 11; color: app.muted; Layout.maximumWidth: 480; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter }
                        Btn { Layout.alignment: Qt.AlignHCenter; visible: app.conn === "error"; icon: "refresh"; text: app.tr("Thử lại", "Retry"); onClicked: app.reconnect() }
                    }

                    // ---------------- Tổng quan
                    Flickable {
                        anchors.fill: parent; visible: app.conn === "ok" && app.page === "overview"
                        contentHeight: ov.implicitHeight + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: ov
                            x: 24; y: 20; width: parent.width - 48; spacing: 14
                            RowLayout {
                                Layout.fillWidth: true
                                Txt { text: app.curHost.name; size: 22; bold: true }
                                Item { Layout.fillWidth: true }
                                Txt { text: "uptime " + app.dur(app.st?.uptime ?? 0) + "   ·   load " + (app.st?.load ?? []).join("  "); size: 12; color: app.muted }
                            }
                            GridLayout {
                                Layout.fillWidth: true; columns: 2; columnSpacing: 12; rowSpacing: 12
                                ChartCard {
                                    title: "CPU  ·  " + (app.info.cores ?? 0) + " cores"
                                    value: (app.st?.cpu ?? 0).toFixed(0) + "%"; valueColor: app.level(app.st?.cpu ?? 0)
                                    sub: "load " + (app.st?.load ?? []).join("  ")
                                    ceil: 100; fmt: v => Math.round(v) + "%"
                                    series: [{ label: "CPU", color: "#2f6bff", data: app.st?.hist.cpu ?? [] }]
                                }
                                ChartCard {
                                    title: "RAM"
                                    value: (100 * (app.st?.mem.used ?? 0) / (app.st?.mem.total ?? 1)).toFixed(0) + "%"
                                    valueColor: app.level(100 * (app.st?.mem.used ?? 0) / (app.st?.mem.total ?? 1))
                                    sub: app.bytes(app.st?.mem.used ?? 0) + " / " + app.bytes(app.st?.mem.total ?? 1) + "  ·  cache " + app.bytes(app.st?.mem.cached ?? 0)
                                    ceil: 100; fmt: v => Math.round(v) + "%"
                                    series: [{ label: "RAM", color: "#bf5af2", data: app.st?.hist.mem ?? [] }]
                                }
                                ChartCard {
                                    title: app.tr("Ổ đĩa · đọc/ghi", "Disk I/O")
                                    value: "↓ " + app.bytes(app.st?.dr ?? 0) + "/s"
                                    sub: "↑ " + app.bytes(app.st?.dw ?? 0) + "/s " + app.tr("ghi", "write")
                                    ceil: 0; fmt: v => app.bytes(v) + "/s"
                                    series: [{ label: app.tr("Đọc", "Read"), color: "#30d158", data: app.st?.hist.dr ?? [] },
                                             { label: app.tr("Ghi", "Write"), color: "#ff9f0a", data: app.st?.hist.dw ?? [] }]
                                }
                                ChartCard {
                                    title: app.tr("Mạng", "Network")
                                    value: "↓ " + app.bytes(app.st?.rx ?? 0) + "/s"
                                    sub: "↑ " + app.bytes(app.st?.tx ?? 0) + "/s"
                                    ceil: 0; fmt: v => app.bytes(v) + "/s"
                                    series: [{ label: app.tr("Tải xuống", "Down"), color: "#64d2ff", data: app.st?.hist.rx ?? [] },
                                             { label: app.tr("Tải lên", "Up"), color: "#ffd60a", data: app.st?.hist.tx ?? [] }]
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true; radius: 12; color: app.card; border.width: 1; border.color: app.line; implicitHeight: coreCol.implicitHeight + 28
                                ColumnLayout {
                                    id: coreCol; anchors.fill: parent; anchors.margins: 14; spacing: 8
                                    Txt { text: app.tr("Từng lõi CPU", "Per-core CPU"); size: 12; bold: true; color: app.muted }
                                    Flow {
                                        Layout.fillWidth: true; spacing: 6
                                        Repeater {
                                            model: app.st?.cores ?? []
                                            delegate: Rectangle {
                                                required property real modelData
                                                width: 38; height: 42; radius: 6; color: app.dark ? "#101011" : "#f0f0f3"; clip: true
                                                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: parent.height * modelData / 100; color: app.level(modelData); opacity: 0.8
                                                    Behavior on height { NumberAnimation { duration: 400 } } }
                                                Txt { anchors.centerIn: parent; text: Math.round(modelData); size: 11; bold: true }
                                            }
                                        }
                                    }
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true; radius: 12; color: app.card; border.width: 1; border.color: app.line; implicitHeight: dkCol.implicitHeight + 28
                                ColumnLayout {
                                    id: dkCol; anchors.fill: parent; anchors.margins: 14; spacing: 10
                                    Txt { text: app.tr("Ổ đĩa", "Disks"); size: 12; bold: true; color: app.muted }
                                    Repeater {
                                        model: app.st?.disks ?? []
                                        delegate: RowLayout {
                                            required property var modelData
                                            Layout.fillWidth: true; spacing: 12
                                            Txt { text: modelData.mp; size: 12; Layout.preferredWidth: 110; elide: Text.ElideRight }
                                            Bar { Layout.fillWidth: true; pct: 100 * modelData.used / modelData.total }
                                            Txt { text: app.bytes(modelData.used) + " / " + app.bytes(modelData.total); size: 12; color: app.muted; Layout.preferredWidth: 150; horizontalAlignment: Text.AlignRight }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- Services / Docker / Tiến trình: tab + công cụ + bảng
                    ColumnLayout {
                        anchors.fill: parent; spacing: 0
                        visible: app.conn === "ok" && app.listPage

                        // tab
                        Item {
                            Layout.fillWidth: true; implicitHeight: 44
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
                            Row {
                                anchors.left: parent.left; anchors.leftMargin: 20; height: parent.height; spacing: 4
                                Repeater {
                                    model: app.tabs
                                    delegate: Item {
                                        required property var modelData
                                        readonly property bool on: app.tab === modelData.id
                                        width: tl.implicitWidth + 24; height: 44
                                        Row {
                                            id: tl; anchors.centerIn: parent; spacing: 6
                                            Txt { text: modelData.label; size: 13; bold: parent.parent.on; color: parent.parent.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                            Txt { visible: (modelData.n ?? -1) >= 0; text: modelData.n; size: 11; color: modelData.id === "failed" && modelData.n > 0 ? app.danger : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                        }
                                        Rectangle { visible: parent.on; anchors.bottom: parent.bottom; width: parent.width; height: 2; color: app.fg }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.tab = modelData.id }
                                    }
                                }
                            }
                        }

                        // công cụ
                        Item {
                            Layout.fillWidth: true; implicitHeight: 56
                            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 20; anchors.rightMargin: 20; spacing: 8
                                FilterBox { hint: app.page === "services" ? app.tr("Tìm theo tên, mô tả…", "Search by name, description…") : app.page === "docker" ? app.tr("Tìm container, image…", "Search container, image…") : app.tr("Tên, user hoặc PID…", "Name, user or PID…") }
                                Btn { icon: "swap_vert"; tip: app.tr("Bấm để đổi tiêu chí sắp xếp", "Click to change sort order"); text: app.tr("Sắp xếp: ", "Sort: ") + app.sortLabel(app.sortKey); onClicked: app.cycleSort() }
                                Row {
                                    visible: app.page === "docker"; spacing: 4
                                    Repeater {
                                        model: [{ id: "all", l: app.tr("Tất cả", "All") }, { id: "running", l: "Running" }, { id: "stopped", l: "Stopped" }]
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: ch.implicitWidth + 20; height: 32; radius: 8
                                            color: app.dockState === modelData.id ? app.cardHover : "transparent"; border.width: 1; border.color: app.dockState === modelData.id ? app.muted : app.line
                                            Txt { id: ch; anchors.centerIn: parent; text: modelData.l; size: 12; color: app.dockState === modelData.id ? app.fg : app.muted }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.dockState = modelData.id }
                                        }
                                    }
                                }
                                Item { Layout.fillWidth: true }
                                Txt { text: app.shownCount + (app.page === "services" ? " services" : app.page === "docker" ? " containers" : app.tr(" tiến trình", " processes")); size: 12; color: app.muted }
                            }
                        }

                        // ---- bảng Services
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 0
                            visible: app.page === "services"
                            THead {
                                HCell { icon: "settings_suggest"; text: "Service"; w: 270 }
                                HCell { icon: "bolt"; text: app.tr("Trạng thái", "Status"); w: 140 }
                                HCell { icon: "power_settings_new"; text: app.tr("Khởi động", "Boot"); w: 110 }
                                HCell { icon: "notes"; text: app.tr("Mô tả", "Description") }
                                HCell { w: 160; last: true }
                            }
                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; boundsBehavior: Flickable.StopAtBounds
                                model: app.svcList
                                delegate: TRow {
                                    id: row
                                    required property var modelData
                                    readonly property string pa: app.pending[modelData.unit] ?? ""
                                    Cell { w: 270; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.unit.replace(/\.service$/, ""); size: 13; bold: true; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 140; Pill { text: row.pa ? app.pendLabel(row.pa) : app.svcLabel(modelData); tone: row.pa ? "busy" : app.svcTone(modelData) } }
                                    Cell { w: 110; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.enabled || "—"; size: 12; color: modelData.enabled === "enabled" ? app.fg : app.muted
                                        TipArea { anchors.fill: parent; enabled: (modelData.enabled === "enabled" || modelData.enabled === "disabled") && !row.pa
                                            tip: modelData.enabled === "enabled" ? app.tr("Tự khởi động cùng hệ thống · bấm để TẮT", "Starts at boot · click to DISABLE") : modelData.enabled === "disabled" ? app.tr("Không tự khởi động · bấm để BẬT", "Does not start at boot · click to ENABLE") : ""
                                            onClicked: app.send("svc " + (modelData.enabled === "enabled" ? "disable " : "enable ") + modelData.unit) } } }
                                    Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.desc; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 160; Row { spacing: 2; anchors.verticalCenter: parent.verticalCenter
                                        IconBtn { icon: "description"; hot: row.hov; tip: app.tr("Xem cấu hình: unit file, thuộc tính, file cấu hình", "View config: unit file, properties, config files"); onClicked: app.send("cfg " + modelData.unit) }
                                        IconBtn { visible: modelData.active === "active"; icon: "restart_alt"; hot: row.hov; locked: !!row.pa; busy: row.pa === "restart"
                                            tip: app.tr("Khởi động lại service", "Restart service"); onClicked: app.send("svc restart " + modelData.unit) }
                                        IconBtn { icon: modelData.active === "active" ? "stop_circle" : "play_circle"; danger: modelData.active === "active"; hot: row.hov
                                            locked: !!row.pa; busy: row.pa === "stop" || row.pa === "start"
                                            tip: modelData.active === "active" ? app.tr("Dừng service", "Stop service") : app.tr("Khởi động service", "Start service")
                                            onClicked: app.send("svc " + (modelData.active === "active" ? "stop " : "start ") + modelData.unit) }
                                        IconBtn { icon: "article"; hot: row.hov; locked: !!row.pa; tip: app.tr("Xem log (journalctl)", "View logs (journalctl)"); onClicked: app.send("logs " + modelData.unit) } } }
                                }
                            }
                        }

                        // ---- bảng Docker
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 0
                            visible: app.page === "docker"
                            THead {
                                HCell { icon: "deployed_code"; text: "Container"; w: 230 }
                                HCell { icon: "terminal"; text: "Runtime"; w: 100 }
                                HCell { icon: "bolt"; text: app.tr("Trạng thái", "Status"); w: 140 }
                                HCell { icon: "layers"; text: "Image" }
                                HCell { icon: "schedule"; text: app.tr("Thời gian", "Uptime"); w: 170 }
                                HCell { w: 160; last: true }
                            }
                            Txt { visible: app.dockList.length === 0; text: (app.info.runtimes ?? []).length === 0 ? app.tr("Máy này chưa có runtime container (docker, podman, kiri, nerdctl).", "No container runtime found (docker, podman, kiri, nerdctl).") : app.tr("Không có container.", "No containers."); color: app.muted; size: 13; Layout.margins: 20 }
                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; boundsBehavior: Flickable.StopAtBounds
                                model: app.dockList
                                delegate: TRow {
                                    id: row
                                    required property var modelData
                                    readonly property string pa: app.pending[modelData.name] ?? ""
                                    Cell { w: 230; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.name; size: 13; bold: true; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 100; Rectangle { anchors.verticalCenter: parent.verticalCenter; implicitWidth: rtl.implicitWidth + 14; implicitHeight: 22; radius: 6; color: app.cardHover; border.width: 1; border.color: app.line
                                        Txt { id: rtl; anchors.centerIn: parent; text: modelData.rt; size: 11; color: app.muted } } }
                                    Cell { w: 140; Pill { text: row.pa ? app.pendLabel(row.pa) : app.cap(modelData.state); tone: row.pa ? "busy" : app.dockTone(modelData) } }
                                    Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.image; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 170; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.status; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 160; Row { spacing: 2; anchors.verticalCenter: parent.verticalCenter
                                        IconBtn { icon: "description"; hot: row.hov; tip: app.tr("Xem cấu hình container: tổng quan, cổng, volumes, biến môi trường…", "View container config: overview, ports, volumes, environment…")
                                            onClicked: app.send("dcfg " + modelData.rt + " " + modelData.name) }
                                        IconBtn { visible: modelData.state === "running"; icon: "restart_alt"; hot: row.hov; locked: !!row.pa; busy: row.pa === "restart"
                                            tip: app.tr("Khởi động lại container", "Restart container"); onClicked: app.send("dock restart " + modelData.rt + " " + modelData.name) }
                                        IconBtn { icon: modelData.state === "running" ? "stop_circle" : "play_circle"; danger: modelData.state === "running"; hot: row.hov
                                            locked: !!row.pa; busy: row.pa === "stop" || row.pa === "start"
                                            tip: modelData.state === "running" ? app.tr("Dừng container", "Stop container") : app.tr("Khởi động container", "Start container")
                                            onClicked: app.send("dock " + (modelData.state === "running" ? "stop " : "start ") + modelData.rt + " " + modelData.name) }
                                        IconBtn { icon: "article"; hot: row.hov; locked: !!row.pa; tip: app.tr("Xem log container", "View container logs"); onClicked: app.send("dlogs " + modelData.rt + " " + modelData.name) } } }
                                }
                            }
                        }

                        // ---- bảng Tiến trình
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 0
                            visible: app.page === "procs"
                            THead {
                                HCell { icon: "memory"; text: app.tr("Tiến trình", "Process") }
                                HCell { icon: "person"; text: "User"; w: 130 }
                                HCell { icon: "tag"; text: "PID"; w: 90 }
                                HCell { icon: "speed"; text: "CPU"; w: 170 }
                                HCell { icon: "memory_alt"; text: "RAM"; w: 100 }
                                HCell { w: 70; last: true }
                            }
                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; boundsBehavior: Flickable.StopAtBounds
                                model: app.procList
                                delegate: TRow {
                                    id: row
                                    required property var modelData
                                    readonly property string pa: app.pending[String(modelData.pid)] ?? ""
                                    Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.name; size: 13; bold: true; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 130; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.user; size: 12; color: app.muted } }
                                    Cell { w: 90; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.pid; size: 12; color: app.muted } }
                                    Cell { w: 170; Row { spacing: 8; anchors.verticalCenter: parent.verticalCenter
                                        Bar { width: 70; anchors.verticalCenter: parent.verticalCenter; pct: Math.min(100, modelData.cpu) }
                                        Txt { text: modelData.cpu.toFixed(1) + "%"; size: 12; color: app.level(modelData.cpu) } } }
                                    Cell { w: 100; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.mem.toFixed(1) + "%"; size: 12 } }
                                    Cell { w: 70; IconBtn { anchors.verticalCenter: parent.verticalCenter; icon: "close"; danger: true; hot: row.hov; locked: !!row.pa; busy: !!row.pa
                                        tip: app.tr("Kết thúc tiến trình (SIGTERM)", "Terminate process (SIGTERM)"); onClicked: app.send("kill " + modelData.pid) } }
                                }
                            }
                        }
                    }

                    // ---------------- Bảo mật / web: cổng mở, ufw, fail2ban, nginx
                    Flickable {
                        anchors.fill: parent; visible: app.conn === "ok" && app.isSec
                        contentHeight: secCol.implicitHeight + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: secCol
                            x: 24; y: 20; width: parent.width - 48; spacing: 14

                            // ===== Cổng đang mở
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 14; visible: app.page === "ports"
                                readonly property var items: app.secPorts?.items ?? []
                                readonly property int pub: items.filter(p => p.exposure === "public").length
                                SecHeader {
                                    icon: "lan"; title: app.tr("Cổng đang mở (LISTEN)", "Listening ports")
                                    sub: parent.items.length + app.tr(" cổng · tên tiến trình chỉ hiện khi user có quyền đọc", " ports · process names need read permission")
                                    stateText: parent.pub + app.tr(" mở ra ngoài", " public"); state: parent.pub > 0 ? "warn" : "good"
                                }
                                Loading { visible: app.secPorts === null }
                                TableCard {
                                    visible: app.secPorts !== null
                                    THead {
                                        HCell { icon: "tag"; text: app.tr("Cổng", "Port"); w: 100 }
                                        HCell { icon: "swap_horiz"; text: "Proto"; w: 90 }
                                        HCell { icon: "dns"; text: app.tr("Địa chỉ bind", "Bind address") }
                                        HCell { icon: "public"; text: app.tr("Phạm vi", "Scope"); w: 130 }
                                        HCell { icon: "memory"; text: "Process"; w: 200 }
                                        HCell { w: 70; last: true }
                                    }
                                    Repeater {
                                        model: app.secPorts?.items ?? []
                                        delegate: TRow {
                                            id: prow
                                            required property var modelData
                                            Cell { w: 100; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.port; size: 13; bold: true } }
                                            Cell { w: 90; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.proto; size: 12; color: app.muted } }
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.addrs.join(", "); size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 130; Pill { text: modelData.exposure === "public" ? "Public" : modelData.exposure === "local" ? "Local" : "Private"; tone: modelData.exposure === "public" ? "warn" : modelData.exposure === "local" ? "good" : "muted" } }
                                            Cell { w: 200; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.proc ? modelData.proc + " (" + modelData.pid + ")" : "—"; size: 12; color: modelData.proc ? app.fg : app.muted } }
                                            Cell { w: 70; IconBtn { anchors.verticalCenter: parent.verticalCenter; visible: modelData.exposure === "public" && !!app.tools.ufw; icon: "block"; danger: true; hot: prow.hov
                                                tip: app.tr("Chặn cổng này bằng ufw", "Block this port with ufw")
                                                onClicked: app.askConfirm(app.tr("Chặn cổng ", "Block port ") + modelData.port + "/" + modelData.proto,
                                                    app.tr("Thêm rule ufw DENY cho ", "Add a ufw DENY rule for ") + modelData.port + "/" + modelData.proto + (modelData.port === 22 ? app.tr("\n\nCẢNH BÁO: đây là cổng SSH, có thể mất kết nối.", "\n\nWARNING: this is the SSH port.") : ""),
                                                    app.tr("Chặn", "Block"), "ufw rule deny " + modelData.port + "/" + (modelData.proto === "udp" ? "udp" : "tcp") + " any") } }
                                        }
                                    }
                                }
                            }

                            // ===== UFW
                            ColumnLayout {
                                id: ufwPage; Layout.fillWidth: true; spacing: 14; visible: app.page === "ufw"
                                readonly property var u: app.secUfw ?? ({})
                                SecHeader {
                                    icon: "local_fire_department"; title: "UFW Firewall"
                                    sub: parent.u.perm ? (parent.u.defaults ?? "") + (parent.u.logging ? "  ·  logging " + parent.u.logging : "") : app.tr("Cần quyền sudo để đọc rule", "sudo needed to read rules")
                                    stateText: !app.secUfw ? "" : parent.u.perm ? (parent.u.active ? "Active" : "Inactive") : (parent.u.unit === "active" ? "Service active" : (parent.u.unit ?? ""))
                                    state: parent.u.perm ? (parent.u.active ? "good" : "bad") : "muted"
                                    Btn { visible: !!ufwPage.u.perm; icon: "sync"; busy: app.hasPending; text: "Reload"; tip: app.tr("Nạp lại rule ufw", "Reload ufw rules"); onClicked: app.send("ufw reload") }
                                    Btn { visible: !!ufwPage.u.perm; icon: ufwPage.u.active ? "toggle_on" : "toggle_off"; text: ufwPage.u.active ? app.tr("Tắt", "Disable") : app.tr("Bật", "Enable")
                                        tip: ufwPage.u.active ? app.tr("Tắt firewall (cần xác nhận)", "Disable firewall (asks first)") : app.tr("Bật firewall", "Enable firewall")
                                        onClicked: ufwPage.u.active ? app.askConfirm(app.tr("Tắt UFW?", "Disable UFW?"), app.tr("Firewall sẽ tắt: mọi cổng trên VPS không còn được lọc.", "Firewall will be off: no ports are filtered."), app.tr("Tắt", "Disable"), "ufw disable")
                                            : app.askConfirm(app.tr("Bật UFW?", "Enable UFW?"), app.tr("Đảm bảo đã có rule cho SSH (22) trước khi bật, nếu không bạn sẽ mất kết nối.", "Make sure SSH (22) is allowed first or you will be locked out."), app.tr("Bật", "Enable"), "ufw enable") }
                                }
                                Loading { visible: app.secUfw === null }
                                Txt { visible: !!app.secUfw && !app.secUfw.installed; text: app.tr("ufw chưa được cài trên máy này.", "ufw is not installed on this machine."); color: app.muted }
                                PermCard { visible: !!app.secUfw && app.secUfw.installed && app.secUfw.perm === false; err: app.secUfw?.err ?? "" }

                                // thêm rule
                                Rectangle {
                                    Layout.fillWidth: true; visible: !!parent.u.perm; implicitHeight: 64; radius: 12; color: app.card; border.width: 1; border.color: app.line
                                    RowLayout {
                                        anchors.fill: parent; anchors.margins: 14; spacing: 8
                                        Btn { icon: app.ufwAct === "allow" ? "check_circle" : "block"; text: app.ufwAct === "allow" ? "Allow" : "Deny"; danger: app.ufwAct === "deny"
                                            tip: app.tr("Bấm để đổi Allow / Deny", "Click to toggle Allow / Deny"); onClicked: app.ufwAct = app.ufwAct === "allow" ? "deny" : "allow" }
                                        Field { id: ufwPort; Layout.preferredWidth: 220; hint: app.tr("Cổng: 80, 443/tcp, 8000:8100/tcp", "Port: 80, 443/tcp, 8000:8100/tcp"); onAccepted: addRule.go() }
                                        Field { id: ufwFrom; Layout.fillWidth: true; hint: app.tr("Từ IP / CIDR (bỏ trống = mọi nơi)", "From IP / CIDR (empty = anywhere)"); onAccepted: addRule.go() }
                                        Btn {
                                            id: addRule
                                            primary: true; icon: "add"; busy: app.hasPending; text: app.tr("Thêm rule", "Add rule")
                                            tip: app.tr("Cần nhập cổng và/hoặc IP. Deny IP = chặn IP đó", "Enter a port and/or IP. Deny + IP blocks that IP")
                                            function go() {
                                                const p = ufwPort.typed.trim(), i = ufwFrom.typed.trim();
                                                if ((!p && !i) || /\s/.test(p + i)) { app.toast(app.tr("Nhập cổng hoặc IP (không có khoảng trắng)", "Enter a port or IP (no spaces)"), true); return; }
                                                const line = "ufw rule " + app.ufwAct + " " + (p || "any") + " " + (i || "any");
                                                const clear = () => { ufwPort.text = ""; ufwFrom.text = ""; };
                                                if (app.ufwAct === "deny") app.askConfirm(app.tr("Thêm rule DENY?", "Add DENY rule?"), (p || app.tr("mọi cổng", "all ports")) + " ← " + (i || app.tr("mọi nơi", "anywhere")), app.tr("Chặn", "Deny"), line);
                                                else app.send(line);
                                                clear();
                                            }
                                            onClicked: go()
                                        }
                                    }
                                }
                                TableCard {
                                    visible: !!parent.u.perm
                                    THead {
                                        HCell { icon: "tag"; text: "#"; w: 60 }
                                        HCell { icon: "login"; text: app.tr("Tới (cổng)", "To (port)") }
                                        HCell { icon: "gavel"; text: app.tr("Hành động", "Action"); w: 140 }
                                        HCell { icon: "public"; text: app.tr("Từ", "From"); w: 230 }
                                        HCell { w: 70; last: true }
                                    }
                                    Txt { visible: (ufwPage.u.rules ?? []).length === 0; text: app.tr("Chưa có rule nào.", "No rules."); color: app.muted; size: 13; leftPadding: 20; topPadding: 14; bottomPadding: 14 }
                                    Repeater {
                                        model: ufwPage.u.rules ?? []
                                        delegate: TRow {
                                            id: urow
                                            required property var modelData
                                            readonly property string pa: app.pending[String(modelData.n)] ?? ""
                                            Cell { w: 60; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.n; size: 12; color: app.muted } }
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.to + (modelData.v6 ? "  (v6)" : ""); size: 13; bold: true; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 140; Pill { text: modelData.action + (modelData.dir ? " " + modelData.dir : ""); tone: modelData.action === "ALLOW" ? "good" : modelData.action === "LIMIT" ? "warn" : "bad" } }
                                            Cell { w: 230; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.from; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 70; IconBtn { anchors.verticalCenter: parent.verticalCenter; icon: "delete"; danger: true; hot: urow.hov; busy: !!urow.pa
                                                tip: app.tr("Xóa rule này", "Delete this rule")
                                                onClicked: app.askConfirm(app.tr("Xóa rule #", "Delete rule #") + modelData.n, modelData.to + "  " + modelData.action + "  " + modelData.from
                                                    + (/^22(\/|$)/.test(modelData.to) && modelData.action === "ALLOW" ? app.tr("\n\nCẢNH BÁO: đây là rule cho SSH (22), xóa có thể mất kết nối.", "\n\nWARNING: this is the SSH (22) rule.") : ""),
                                                    app.tr("Xóa", "Delete"), "ufw delete " + modelData.n) } }
                                        }
                                    }
                                }
                            }

                            // ===== Fail2ban
                            ColumnLayout {
                                id: f2bPage; Layout.fillWidth: true; spacing: 14; visible: app.page === "f2b"
                                readonly property var f: app.secF2b ?? ({})
                                readonly property var jails: f.jails ?? []
                                readonly property var banned: jails.reduce((a, j) => a.concat(j.ips.map(ip => ({ ip: ip, jail: j.name }))), [])
                                SecHeader {
                                    icon: "shield"; title: "Fail2ban"
                                    sub: parent.f.perm ? parent.jails.length + " jail  ·  " + parent.banned.length + app.tr(" IP đang bị chặn", " IPs banned") : app.tr("Cần quyền sudo để đọc jail", "sudo needed to read jails")
                                    stateText: !app.secF2b ? "" : parent.f.unit === "active" ? "Active" : (parent.f.unit ?? ""); state: parent.f.unit === "active" ? "good" : "bad"
                                    Btn { visible: !!f2bPage.f.perm; icon: "sync"; busy: app.hasPending; text: "Reload"; tip: app.tr("Nạp lại cấu hình fail2ban", "Reload fail2ban"); onClicked: app.send("f2b reload") }
                                }
                                Loading { visible: app.secF2b === null }
                                Txt { visible: !!app.secF2b && !app.secF2b.installed; text: app.tr("fail2ban chưa được cài trên máy này.", "fail2ban is not installed."); color: app.muted }
                                PermCard { visible: !!app.secF2b && app.secF2b.installed && app.secF2b.perm === false; err: app.secF2b?.err ?? "" }

                                GridLayout {
                                    Layout.fillWidth: true; columns: 2; columnSpacing: 12; rowSpacing: 12; visible: !!parent.f.perm
                                    Repeater {
                                        model: parent.parent.jails
                                        delegate: Rectangle {
                                            required property var modelData
                                            Layout.fillWidth: true; implicitHeight: 112; radius: 12; color: app.card; border.width: 1; border.color: app.line
                                            ColumnLayout {
                                                anchors.fill: parent; anchors.margins: 14; spacing: 6
                                                RowLayout { Txt { text: modelData.name; size: 14; bold: true; Layout.fillWidth: true }
                                                    Item { implicitWidth: jp.implicitWidth; implicitHeight: 24; Pill { id: jp; text: modelData.curBanned + app.tr(" đang chặn", " banned"); tone: modelData.curBanned > 0 ? "bad" : "good" } } }
                                                RowLayout { spacing: 18
                                                    Column { Txt { text: modelData.totBanned; size: 18; bold: true } Txt { text: app.tr("tổng đã chặn", "total banned"); size: 10; color: app.muted } }
                                                    Column { Txt { text: modelData.curFailed; size: 18; bold: true } Txt { text: app.tr("lỗi hiện tại", "failed now"); size: 10; color: app.muted } }
                                                    Column { Txt { text: modelData.totFailed; size: 18; bold: true } Txt { text: app.tr("tổng lỗi", "total failed"); size: 10; color: app.muted } } }
                                                Txt { text: modelData.file; size: 10; color: app.muted; elide: Text.ElideMiddle; Layout.fillWidth: true }
                                            }
                                        }
                                    }
                                }
                                // chặn IP thủ công
                                Rectangle {
                                    Layout.fillWidth: true; visible: !!parent.f.perm && parent.jails.length > 0; implicitHeight: 64; radius: 12; color: app.card; border.width: 1; border.color: app.line
                                    RowLayout {
                                        anchors.fill: parent; anchors.margins: 14; spacing: 8
                                        Btn { icon: "shield"; text: (parent.parent.parent.jails[Math.min(app.f2bJail, parent.parent.parent.jails.length - 1)] ?? { name: "" }).name
                                            tip: app.tr("Bấm để đổi jail", "Click to change jail"); onClicked: app.f2bJail = (app.f2bJail + 1) % parent.parent.parent.jails.length }
                                        Field { id: f2bIp; Layout.fillWidth: true; hint: app.tr("IP cần chặn (vd 203.0.113.7)", "IP to ban (e.g. 203.0.113.7)"); onAccepted: banBtn.go() }
                                        Btn {
                                            id: banBtn
                                            primary: true; fill: app.danger; icon: "block"; busy: app.hasPending; text: app.tr("Chặn IP", "Ban IP"); tip: app.tr("Ban IP vào jail đang chọn", "Ban the IP in the selected jail")
                                            function go() {
                                                const ip = f2bIp.typed.trim(), jl = parent.parent.parent.jails[Math.min(app.f2bJail, parent.parent.parent.jails.length - 1)];
                                                if (!ip || /\s/.test(ip) || !jl) { app.toast(app.tr("Nhập một IP hợp lệ", "Enter a valid IP"), true); return; }
                                                app.askConfirm(app.tr("Chặn IP?", "Ban IP?"), ip + "  →  jail " + jl.name, app.tr("Chặn", "Ban"), "f2b ban " + jl.name + " " + ip);
                                                f2bIp.text = "";
                                            }
                                            onClicked: go()
                                        }
                                    }
                                }
                                TableCard {
                                    visible: !!parent.f.perm
                                    THead {
                                        HCell { icon: "block"; text: app.tr("IP đang bị chặn", "Banned IP") }
                                        HCell { icon: "shield"; text: "Jail"; w: 220 }
                                        HCell { w: 110; last: true }
                                    }
                                    Txt { visible: parent.parent.parent.banned.length === 0; text: app.tr("Không có IP nào đang bị chặn.", "No IPs are currently banned."); color: app.muted; size: 13; leftPadding: 20; topPadding: 14; bottomPadding: 14 }
                                    Repeater {
                                        model: parent.parent.parent.banned
                                        delegate: TRow {
                                            id: brow
                                            required property var modelData
                                            readonly property string pa: app.pending[modelData.ip] ?? ""
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.ip; size: 13; bold: true } }
                                            Cell { w: 220; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.jail; size: 12; color: app.muted } }
                                            Cell { w: 110; Btn { anchors.verticalCenter: parent.verticalCenter; icon: "lock_open"; text: "Unban"; busy: !!brow.pa; tip: app.tr("Gỡ chặn IP này khỏi jail", "Remove this IP from the jail")
                                                onClicked: app.send("f2b unban " + modelData.jail + " " + modelData.ip) } }
                                        }
                                    }
                                }

                                // IP được cho phép (ignoreip): không bao giờ bị fail2ban chặn
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 8; visible: !!f2bPage.f.allowed
                                    Sym { text: "verified_user"; size: 18; color: app.good }
                                    Txt { text: app.tr("IP được cho phép (ignoreip)", "Allowed IPs (ignoreip)"); size: 14; bold: true }
                                    Txt { text: (f2bPage.f.allowed ?? []).length; size: 12; color: app.muted }
                                    Item { Layout.fillWidth: true }
                                    Txt { text: app.tr("Không bao giờ bị ban · đọc từ ", "Never banned · read from ") + ((f2bPage.f.allowed ?? []).some(e => e.src === "live") ? app.tr("server fail2ban", "fail2ban server") : app.tr("file cấu hình", "config files")); size: 11; color: app.muted }
                                }
                                TableCard {
                                    visible: !!f2bPage.f.allowed
                                    THead {
                                        HCell { icon: "verified_user"; text: app.tr("IP / CIDR / host", "IP / CIDR / host") }
                                        HCell { icon: "shield"; text: app.tr("Áp dụng cho", "Applies to"); w: 240 }
                                        HCell { icon: "description"; text: app.tr("Nguồn", "Source"); w: 130 }
                                        HCell { w: 120; last: true }
                                    }
                                    Txt { visible: (f2bPage.f.allowed ?? []).length === 0; text: app.tr("Chưa có IP nào trong danh sách cho phép.", "No allowed IPs configured."); color: app.muted; size: 13; leftPadding: 20; topPadding: 14; bottomPadding: 14 }
                                    Repeater {
                                        model: f2bPage.f.allowed ?? []
                                        delegate: TRow {
                                            required property var modelData
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.ip; size: 13; bold: true } }
                                            Cell { w: 240; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.all ? app.tr("Tất cả jail", "All jails") : modelData.jails.join(", "); size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 130; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.src === "live" ? "live (server)" : modelData.src === "config" ? "config (jail.local)" : app.tr("hỗn hợp", "mixed"); size: 11; color: app.muted } }
                                            Cell { w: 120; Pill { text: "Allowed"; tone: "good" } }
                                        }
                                    }
                                }
                            }

                            // ===== Nginx
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 14; visible: app.page === "nginx"
                                readonly property var n: app.secNg ?? ({})
                                SecHeader {
                                    icon: "language"; title: "Nginx"
                                    sub: (parent.n.version ?? "") + (parent.n.sites ? "  ·  " + parent.n.sites.length + " server block" : "")
                                    stateText: !app.secNg ? "" : parent.n.unit === "active" ? "Active" : (parent.n.unit ?? ""); state: parent.n.unit === "active" ? "good" : "bad"
                                    Btn { icon: "fact_check"; text: "Test config"; tip: app.tr("Chạy nginx -t để kiểm tra cấu hình", "Run nginx -t to validate config"); onClicked: app.send("nginx test") }
                                    Btn { icon: "sync"; busy: app.hasPending; text: "Reload"; tip: app.tr("Nạp lại cấu hình, không ngắt kết nối đang chạy", "Reload config without dropping connections"); onClicked: app.send("nginx reload") }
                                    Btn { icon: "key"; tip: app.tr("Lệnh cấp quyền sudo cho Test / Reload", "sudo setup for Test / Reload"); onClicked: app.showPermNg = !app.showPermNg }
                                }
                                Loading { visible: app.secNg === null }
                                Txt { visible: !!app.secNg && !app.secNg.installed; text: app.tr("nginx chưa được cài trên máy này.", "nginx is not installed."); color: app.muted }
                                PermCard { visible: app.showPermNg; err: "" }
                                TableCard {
                                    visible: !!parent.n.sites
                                    THead {
                                        HCell { icon: "language"; text: "Server name"; w: 270 }
                                        HCell { icon: "settings_ethernet"; text: "Listen"; w: 210 }
                                        HCell { icon: "lock"; text: "SSL"; w: 80 }
                                        HCell { icon: "alt_route"; text: app.tr("Đích (backend / root)", "Target (backend / root)") }
                                        HCell { icon: "description"; text: app.tr("File", "File"); w: 190; last: true }
                                    }
                                    Repeater {
                                        model: parent.parent.parent.n.sites ?? []
                                        delegate: TRow {
                                            required property var modelData
                                            Cell { w: 270; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.names.join(", ") || "—"; size: 13; bold: true; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 210; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.listen.join(", "); size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 80; Pill { text: modelData.ssl ? "SSL" : "HTTP"; tone: modelData.ssl ? "good" : "muted" } }
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.targets.join("  ·  ") || "—"; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 190; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.file; size: 11; color: app.muted; elide: Text.ElideMiddle; width: parent.width - 16 } }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- hộp thoại xác nhận
                    Rectangle {
                        anchors.fill: parent; visible: app.confirmReq !== null; color: Qt.rgba(0, 0, 0, 0.55); z: 70
                        MouseArea { anchors.fill: parent; onClicked: app.confirmReq = null }
                        Rectangle {
                            anchors.centerIn: parent; width: 440; implicitHeight: cfCol.implicitHeight + 40; height: implicitHeight; radius: 14; color: app.card; border.width: 1; border.color: app.line
                            MouseArea { anchors.fill: parent }
                            ColumnLayout {
                                id: cfCol; anchors.fill: parent; anchors.margins: 20; spacing: 12
                                Txt { text: app.confirmReq?.title ?? ""; size: 15; bold: true; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                Txt { text: app.confirmReq?.msg ?? ""; size: 12; color: app.muted; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                RowLayout {
                                    Layout.topMargin: 6
                                    Item { Layout.fillWidth: true }
                                    Btn { text: app.tr("Hủy", "Cancel"); onClicked: app.confirmReq = null }
                                    Btn { primary: true; fill: app.danger; text: app.confirmReq?.label ?? "OK"
                                        onClicked: { const l = app.confirmReq.line; app.confirmReq = null; app.send(l); } }
                                }
                            }
                        }
                    }

                    // ---------------- popup kết nối máy mới
                    Rectangle {
                        visible: app.addOpen
                        anchors.top: parent.top; anchors.right: parent.right; anchors.topMargin: 8; anchors.rightMargin: 20
                        implicitWidth: 330; implicitHeight: 124; radius: 12; color: app.card; border.width: 1; border.color: app.line; z: 20
                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 14; spacing: 8
                            Txt { text: app.tr("Kết nối máy mới (SSH)", "Connect a machine (SSH)"); size: 13; bold: true }
                            Rectangle {
                                Layout.fillWidth: true; implicitHeight: 32; radius: 8; color: app.win; border.width: 1; border.color: ai.activeFocus ? app.accent : app.line
                                TextInput {
                                    id: ai
                                    anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; verticalAlignment: TextInput.AlignVCenter
                                    color: app.fg; font.pixelSize: 12; clip: true; selectionColor: app.accent
                                    readonly property string typed: text + preeditText
                                    onVisibleChanged: if (visible) { text = ""; forceActiveFocus(); }
                                    onAccepted: { if (text) app.addHost(text); text = ""; app.addOpen = false; }
                                    Keys.onEscapePressed: app.addOpen = false
                                    Txt { visible: !ai.typed; anchors.verticalCenter: parent.verticalCenter; text: "user@1.2.3.4"; color: app.muted; size: 12 }
                                }
                            }
                            Txt { text: app.tr("Cần đăng nhập bằng SSH key. Nhấn Enter để thêm.", "Needs SSH key login. Press Enter to add."); size: 11; color: app.muted; wrapMode: Text.Wrap; Layout.fillWidth: true }
                        }
                    }

                    // ---------------- log (tô màu theo mức: đỏ lỗi · vàng cảnh báo · xanh thành công)
                    Rectangle {
                        anchors.fill: parent; visible: app.logId !== ""; color: Qt.rgba(0, 0, 0, 0.55); z: 30
                        MouseArea { anchors.fill: parent; onClicked: app.logId = "" }
                        Rectangle {
                            anchors.fill: parent; anchors.margins: 40; radius: 14; color: app.card; border.width: 1; border.color: app.line
                            MouseArea { anchors.fill: parent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 16; spacing: 10
                                RowLayout {
                                    spacing: 8
                                    Spin { visible: app.logLoading; size: 18 }
                                    Txt { text: "Logs · " + app.logId; size: 15; bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                                    LogChip { kind: "all"; label: app.tr("Tất cả", "All"); n: app.logParsed.length; c: app.muted }
                                    LogChip { kind: "err"; label: app.tr("Lỗi", "Errors"); n: app.logCounts.err; c: app.logRed }
                                    LogChip { kind: "warn"; label: app.tr("Cảnh báo", "Warnings"); n: app.logCounts.warn; c: app.logYellow }
                                    LogChip { kind: "ok"; label: "OK"; n: app.logCounts.ok; c: app.logGreen }
                                    Btn { icon: "content_copy"; tip: app.tr("Sao chép toàn bộ log", "Copy the whole log"); onClicked: { Quickshell.execDetached(["wl-copy", app.logText]); app.toast(app.tr("Đã sao chép log", "Log copied"), false); } }
                                    Btn { text: app.tr("Đóng", "Close"); onClicked: app.logId = "" }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 8; color: app.win; border.width: 1; border.color: app.line; clip: true
                                    Column {
                                        visible: app.logLoading; anchors.centerIn: parent; spacing: 10
                                        Spin { anchors.horizontalCenter: parent.horizontalCenter; size: 34 }
                                        Txt { text: app.tr("Đang tải log…", "Loading logs…"); color: app.muted; size: 12 }
                                    }
                                    Txt { visible: !app.logLoading && app.logShown.length === 0; anchors.centerIn: parent; text: app.tr("Không có dòng nào.", "No lines."); color: app.muted; size: 12 }
                                    ListView {
                                        id: lv
                                        anchors.fill: parent; anchors.margins: 2; clip: true; boundsBehavior: Flickable.StopAtBounds
                                        visible: !app.logLoading
                                        model: app.logLoading ? [] : app.logShown
                                        onModelChanged: posTimer.restart()
                                        Timer { id: posTimer; interval: 30; onTriggered: lv.positionViewAtEnd() }
                                        delegate: Rectangle {
                                            id: ln
                                            required property var modelData
                                            readonly property color lc: app.logColor(modelData.lv)
                                            width: ListView.view.width
                                            height: Math.max(20, lt.implicitHeight + 4)
                                            color: modelData.lv === "err" ? Qt.rgba(1, 0.27, 0.23, 0.12) : modelData.lv === "warn" ? Qt.rgba(1, 0.84, 0.04, 0.09)
                                                : modelData.lv === "ok" ? Qt.rgba(0.19, 0.82, 0.35, 0.07) : "transparent"
                                            Rectangle { width: 3; height: parent.height; color: ln.modelData.lv === "" ? "transparent" : ln.lc }
                                            Text { x: 8; y: 3; width: 36; text: ln.modelData.n; horizontalAlignment: Text.AlignRight; color: app.muted; font.family: "monospace"; font.pixelSize: 10 }
                                            Text { id: lt; x: 54; y: 2; width: parent.width - 62; text: ln.modelData.t; color: ln.modelData.lv === "" ? app.fg : ln.lc
                                                font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- cấu hình service
                    Rectangle {
                        anchors.fill: parent; visible: app.cfgUnit !== ""; color: Qt.rgba(0, 0, 0, 0.55); z: 31
                        MouseArea { anchors.fill: parent; onClicked: app.cfgUnit = "" }
                        Rectangle {
                            anchors.fill: parent; anchors.margins: 32; radius: 14; color: app.card; border.width: 1; border.color: app.line
                            MouseArea { anchors.fill: parent }
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 16; spacing: 10
                                RowLayout {
                                    spacing: 10
                                    Spin { visible: app.cfgLoading; size: 18 }
                                    Sym { visible: !app.cfgLoading; text: "description"; size: 20; color: app.accent }
                                    Txt { text: app.tr("Cấu hình · ", "Config · ") + app.cfgUnit; size: 15; bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                                    Btn { text: app.tr("Đóng", "Close"); onClicked: app.cfgUnit = "" }
                                }
                                // tab
                                Row {
                                    spacing: 4
                                    Repeater {
                                        model: app.cfgTabs
                                        delegate: Rectangle {
                                            required property var modelData
                                            readonly property bool on: app.cfgTab === modelData.id
                                            width: ctl.implicitWidth + 28; height: 32; radius: 8
                                            color: on ? app.cardHover : "transparent"; border.width: on ? 1 : 0; border.color: app.line
                                            Row { id: ctl; anchors.centerIn: parent; spacing: 6
                                                Txt { text: modelData.l; size: 12; bold: parent.parent.on; color: parent.parent.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                                Txt { visible: (modelData.n ?? -1) >= 0; text: modelData.n ?? ""; size: 11; color: app.muted; anchors.verticalCenter: parent.verticalCenter } }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.cfgTab = modelData.id }
                                        }
                                    }
                                }
                                Item {
                                    Layout.fillWidth: true; Layout.fillHeight: true
                                    Column {
                                        visible: app.cfgLoading; anchors.centerIn: parent; spacing: 10
                                        Spin { anchors.horizontalCenter: parent.horizontalCenter; size: 34 }
                                        Txt { text: app.tr("Đang tải cấu hình…", "Loading config…"); color: app.muted; size: 12 }
                                    }
                                    Txt { visible: !app.cfgLoading && !!app.cfgData?.err; anchors.centerIn: parent; text: app.cfgData?.err ?? ""; color: app.danger }

                                    // ---- Unit file (systemctl cat: gồm cả drop-in)
                                    CodeView {
                                        anchors.fill: parent; visible: !app.cfgLoading && (app.cfgTab === "unit" || app.cfgTab === "json")
                                        text: app.cfgTab === "json" ? (app.cfgData?.json ?? "") : (app.cfgData?.cat ?? ""); empty: app.tr("Không có dữ liệu.", "No data.")
                                        scopeKey: (app.cfgTab === "json" ? "json:" : "unit:") + app.cfgKey
                                        revealFn: n => app.cfgTab === "json" ? (app.cfgKind === "ct" ? "json " + app.cfgRt + " " + app.cfgUnit + " " + n : "") : (app.cfgKind === "ct" ? "" : "unit " + app.cfgUnit + " " + n)
                                    }

                                    // ---- Thuộc tính / tổng quan / mạng / volumes / env / labels (dạng nhóm key-value)
                                    PropGroups {
                                        anchors.fill: parent
                                        visible: !app.cfgLoading && app.cfgTab !== "unit" && app.cfgTab !== "json" && app.cfgTab !== "files"
                                        tab: app.cfgTab
                                        groups: app.cfgTab === "props" ? (app.cfgData?.groups ?? []) : (app.cfgData?.tabs?.[app.cfgTab] ?? [])
                                    }

                                    // ---- File cấu hình
                                    RowLayout {
                                        anchors.fill: parent; visible: !app.cfgLoading && app.cfgTab === "files"; spacing: 10
                                        Rectangle {
                                            Layout.preferredWidth: 330; Layout.fillHeight: true; radius: 10; color: app.win; border.width: 1; border.color: app.line; clip: true
                                            Txt { visible: (app.cfgData?.files ?? []).length === 0; anchors.centerIn: parent; text: app.tr("Không tìm thấy file cấu hình.", "No config files found."); color: app.muted; size: 12 }
                                            ListView {
                                                anchors.fill: parent; anchors.margins: 4; clip: true; boundsBehavior: Flickable.StopAtBounds; spacing: 2
                                                model: app.cfgData?.files ?? []
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    required property int index
                                                    readonly property bool on: app.cfgFile === index
                                                    readonly property bool blocked: !modelData.readable      // cần root → bị chặn, không đọc được
                                                    width: ListView.view.width; height: 46; radius: 8
                                                    opacity: blocked ? 0.5 : 1
                                                    color: on ? app.cardHover : (!blocked && fm.containsMouse ? Qt.rgba(1, 1, 1, app.dark ? 0.04 : 0) : "transparent")
                                                    RowLayout {
                                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 8; spacing: 8
                                                        Sym { text: blocked ? "lock" : (modelData.kind === "unit" || modelData.kind === "drop-in" ? "settings_suggest" : modelData.kind === "env" ? "key" : "description"); size: 18
                                                            color: blocked ? app.danger : app.accent }
                                                        ColumnLayout {
                                                            Layout.fillWidth: true; spacing: 0
                                                            Txt { text: modelData.path.split("/").pop(); size: 12; bold: true; elide: Text.ElideMiddle; Layout.fillWidth: true }
                                                            Txt { text: modelData.path; size: 10; color: app.muted; elide: Text.ElideMiddle; Layout.fillWidth: true }
                                                        }
                                                        Rectangle { implicitWidth: kt.implicitWidth + 10; implicitHeight: 18; radius: 5
                                                            color: blocked ? Qt.rgba(1, 0.27, 0.23, 0.14) : app.cardHover; border.width: 1; border.color: blocked ? app.danger : app.line
                                                            Txt { id: kt; anchors.centerIn: parent; text: blocked ? app.tr("cần root", "root only") : modelData.kind; size: 9; color: blocked ? app.danger : app.muted } }
                                                    }
                                                    TipArea { id: fm; anchors.fill: parent; cursorShape: blocked ? Qt.ForbiddenCursor : Qt.PointingHandCursor
                                                        tip: blocked ? app.tr("Bị chặn: file này cần quyền root để đọc", "Blocked: this file needs root to read") : ""
                                                        onClicked: if (!blocked) app.send(app.cfgReadLine(index)) }
                                                }
                                            }
                                        }
                                        Item {
                                            Layout.fillWidth: true; Layout.fillHeight: true
                                            Txt { visible: app.cfgFile < 0; anchors.centerIn: parent; text: app.tr("Chọn một file để xem nội dung (chỉ đọc).", "Pick a file to view it (read-only)."); color: app.muted; size: 12 }
                                            Column { visible: app.cfgFileLoading; anchors.centerIn: parent; spacing: 10
                                                Spin { anchors.horizontalCenter: parent.horizontalCenter; size: 30 }
                                                Txt { text: app.tr("Đang đọc file…", "Reading file…"); color: app.muted; size: 12 } }
                                            ColumnLayout {
                                                anchors.fill: parent; visible: app.cfgFile >= 0 && !app.cfgFileLoading && !!app.cfgFileData; spacing: 6
                                                RowLayout {
                                                    Txt { text: app.cfgFileData?.path ?? ""; size: 11; color: app.muted; Layout.fillWidth: true; elide: Text.ElideMiddle }
                                                    Txt { visible: !!app.cfgFileData?.truncated; text: app.tr("đã cắt ở 256 KB", "truncated at 256 KB"); size: 11; color: app.warn }
                                                    Btn { visible: !app.cfgFileData?.error; icon: "content_copy"; tip: app.tr("Sao chép nội dung (đã che giá trị bí mật)", "Copy content (secrets masked)")
                                                        onClicked: { Quickshell.execDetached(["wl-copy", app.cfgFileData?.text ?? ""]); app.toast(app.tr("Đã sao chép", "Copied"), false); } }
                                                }
                                                Txt { visible: !!app.cfgFileData?.error; text: app.cfgFileData?.error ?? ""; color: app.danger; size: 12; wrapMode: Text.Wrap; Layout.fillWidth: true }
                                                CodeView {
                                                    Layout.fillWidth: true; Layout.fillHeight: true; visible: !app.cfgFileData?.error; text: app.cfgFileData?.text ?? ""; empty: app.tr("(file trống)", "(empty file)")
                                                    scopeKey: "file:" + app.cfgKey + ":" + app.cfgFile
                                                    revealFn: n => "file " + app.cfgKey + " " + app.cfgFile + " " + n
                                                }
                                            }
                                        }
                                    }
                                }
                                Txt { text: app.tr("Chỉ đọc. Giá trị trông như bí mật (password, token, key…) được che bằng ••••••.", "Read-only. Values that look like secrets (password, token, key…) are masked as ••••••.")
                                    size: 10; color: app.muted }
                            }
                        }
                    }

                    // ---------------- tooltip
                    Rectangle {
                        id: tipBox
                        visible: app.tipText !== ""; z: 60
                        implicitWidth: tipTxt.implicitWidth + 20; implicitHeight: tipTxt.implicitHeight + 14; radius: 7
                        readonly property bool below: app.tipY - implicitHeight - 8 < 4
                        x: Math.max(8, Math.min(pageArea.width - implicitWidth - 8, app.tipX - implicitWidth / 2))
                        y: below ? app.tipY + app.tipH + 6 : app.tipY - implicitHeight - 6
                        color: app.dark ? "#2c2c30" : "#1d1d1f"; border.width: 1; border.color: app.dark ? "#3a3a3e" : "#1d1d1f"
                        Txt { id: tipTxt; anchors.centerIn: parent; text: app.tipText; size: 11; color: "#f2f2f4" }
                    }

                    // ---------------- toast
                    Rectangle {
                        visible: app.toastMsg !== ""; z: 40
                        anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter; anchors.bottomMargin: 20
                        implicitWidth: Math.min(parent.width - 60, tt.implicitWidth + 28); implicitHeight: 36; radius: 18
                        color: app.toastErr ? app.danger : (app.dark ? "#2e2e31" : "#1d1d1f")
                        Txt { id: tt; anchors.centerIn: parent; text: app.toastMsg.split("\n")[0]; color: "#fff"; size: 12; elide: Text.ElideRight; width: Math.min(implicitWidth, parent.width - 28) }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------ thành phần
    // kéo header để di chuyển cửa sổ, bấm đúp để phóng to / trả về (như thanh tiêu đề)
    component DragZone: MouseArea {
        id: dz
        anchors.fill: parent
        property point p0
        onPressed: m => p0 = Qt.point(m.x, m.y)
        onPositionChanged: m => { if (pressed && Math.abs(m.x - p0.x) + Math.abs(m.y - p0.y) > 6) dz.Window.window.startSystemMove(); }
        onDoubleClicked: app.winAction("max")
    }
    // nút cửa sổ kiểu macOS: đỏ đóng, vàng thu xuống dock, xanh phóng to / trả về
    component WinButtons: Row {
        id: wb
        spacing: 8
        readonly property bool focused: wb.Window.active
        HoverHandler { id: wbHover }
        Repeater {
            model: [
                { a: "close", c: "#ff5f57", f: "#4d0000", g: "×" },
                { a: "min", c: "#febc2e", f: "#5a3e00", g: "−" },
                { a: "max", c: "#28c840", f: "#004d00", g: "+" }
            ]
            Rectangle {
                id: wbtn
                required property var modelData
                width: 13; height: 13; radius: 6.5
                color: wb.focused || wbHover.hovered ? modelData.c : (app.dark ? "#4a4a4e" : "#d3d3d6")
                border.color: Qt.rgba(0, 0, 0, 0.14)
                Text { anchors.centerIn: parent; anchors.verticalCenterOffset: -0.5; visible: wbHover.hovered; text: wbtn.modelData.g
                    font.pixelSize: 12; font.weight: Font.Black; color: wbtn.modelData.f }
                MouseArea { anchors.fill: parent; onPressed: wbtn.opacity = 0.75; onReleased: wbtn.opacity = 1; onClicked: app.winAction(wbtn.modelData.a) }
            }
        }
    }
    // ------------------------------------------------------------------ thành phần cho trang bảo mật
    component Loading: RowLayout {
        Layout.fillWidth: true; spacing: 10
        Spin { size: 20 }
        Txt { text: app.tr("Đang tải…", "Loading…"); color: app.muted; size: 12 }
    }
    component SecHeader: Rectangle {
        id: sh
        property string icon; property string title; property string sub
        property string state: "muted"; property string stateText
        default property alias actions: act.data
        Layout.fillWidth: true; implicitHeight: 76; radius: 12; color: app.card; border.width: 1; border.color: app.line
        RowLayout {
            anchors.fill: parent; anchors.margins: 16; spacing: 14
            Rectangle { implicitWidth: 42; implicitHeight: 42; radius: 11; color: Qt.rgba(app.accent.r, app.accent.g, app.accent.b, 0.16)
                Sym { anchors.centerIn: parent; text: sh.icon; size: 22; color: app.accent } }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 3
                RowLayout { spacing: 10
                    Txt { text: sh.title; size: 15; bold: true }
                    Item { visible: sh.stateText !== ""; implicitWidth: ph.implicitWidth; implicitHeight: 24; Pill { id: ph; text: sh.stateText; tone: sh.state } } }
                Txt { text: sh.sub; size: 12; color: app.muted; elide: Text.ElideRight; Layout.fillWidth: true }
            }
            Row { id: act; spacing: 8 }
        }
    }
    // bảng trong thẻ bo góc (THead + hàng đặt trực tiếp bên trong)
    component TableCard: Rectangle {
        default property alias body: tcol.data
        Layout.fillWidth: true; implicitHeight: tcol.implicitHeight; radius: 12; color: app.card; border.width: 1; border.color: app.line; clip: true
        ColumnLayout { id: tcol; width: parent.width; spacing: 0 }
    }
    component Field: Rectangle {
        id: fd
        property alias text: ti.text
        property string hint
        readonly property string typed: ti.text + ti.preeditText
        signal accepted
        implicitHeight: 32; radius: 8; color: app.win; border.width: 1; border.color: ti.activeFocus ? app.accent : app.line
        TextInput {
            id: ti
            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; verticalAlignment: TextInput.AlignVCenter
            color: app.fg; font.pixelSize: 12; clip: true; selectionColor: app.accent
            onAccepted: fd.accepted()
            Txt { visible: !fd.typed; anchors.verticalCenter: parent.verticalCenter; text: fd.hint; color: app.muted; size: 12 }
        }
    }
    // thiếu quyền: hiện lệnh cấp sudo không mật khẩu cho đúng các lệnh app dùng
    component PermCard: Rectangle {
        id: pc
        property string err
        Layout.fillWidth: true; implicitHeight: pcCol.implicitHeight + 32; radius: 12
        color: Qt.rgba(1, 0.62, 0.04, 0.07); border.width: 1; border.color: Qt.rgba(1, 0.62, 0.04, 0.4)
        ColumnLayout {
            id: pcCol; anchors.fill: parent; anchors.margins: 16; spacing: 10
            RowLayout { spacing: 8
                Sym { text: "lock"; size: 18; color: app.warn }
                Txt { text: app.tr("Cần quyền sudo trên VPS", "sudo access needed on the VPS"); size: 14; bold: true } }
            Txt { Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                text: app.tr("User ", "User ") + (app.info.user ?? "?") + app.tr(" chưa được chạy các lệnh này mà không nhập mật khẩu. Chạy đoạn dưới MỘT LẦN trên VPS để cấp quyền cho đúng những lệnh app cần (không cấp sudo toàn quyền):",
                    " cannot run these commands without a password. Run this ONCE on the VPS to allow exactly the commands the app needs (not full sudo):") }
            Rectangle {
                Layout.fillWidth: true; implicitHeight: code.implicitHeight + 20; radius: 8; color: app.win; border.width: 1; border.color: app.line
                TextEdit { id: code; anchors.fill: parent; anchors.margins: 10; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere
                    text: app.sudoSnippet(app.permWrite); color: app.fg; font.family: "monospace"; font.pixelSize: 11; selectionColor: app.accent }
            }
            RowLayout { spacing: 8
                Btn { icon: "content_copy"; text: app.tr("Sao chép lệnh", "Copy command"); onClicked: { Quickshell.execDetached(["wl-copy", app.sudoSnippet(app.permWrite)]); app.toast(app.tr("Đã sao chép", "Copied"), false); } }
                Btn { icon: app.permWrite ? "edit" : "visibility"; text: app.permWrite ? app.tr("Quyền: xem + thao tác", "Access: view + actions") : app.tr("Quyền: chỉ xem", "Access: view only")
                    tip: app.tr("Đổi giữa chỉ xem hoặc xem kèm thao tác (allow/deny/ban/reload)", "Switch between view-only and view + actions"); onClicked: app.permWrite = !app.permWrite }
                Item { Layout.fillWidth: true }
                Txt { visible: pc.err !== ""; text: pc.err; size: 10; color: app.muted; elide: Text.ElideRight; Layout.maximumWidth: 360 }
            }
        }
    }
    // danh sách nhóm key-value: [{ title, items: [{ k, v }] }]
    component PropGroups: Flickable {
        id: pg2
        property var groups: []
        property string tab
        clip: true; contentHeight: pcol2.implicitHeight + 12; boundsBehavior: Flickable.StopAtBounds
        Txt { visible: pg2.groups.length === 0; anchors.centerIn: parent; text: app.tr("Không có dữ liệu.", "No data."); color: app.muted; size: 12 }
        ColumnLayout {
            id: pcol2; width: parent.width; spacing: 12
            Repeater {
                model: pg2.groups
                delegate: ColumnLayout {
                    required property var modelData
                    Layout.fillWidth: true; spacing: 4
                    Txt { text: modelData.title.toUpperCase(); size: 10; bold: true; color: app.muted }
                    Rectangle {
                        Layout.fillWidth: true; radius: 10; color: app.win; border.width: 1; border.color: app.line; implicitHeight: gcol2.implicitHeight; clip: true
                        ColumnLayout {
                            id: gcol2; width: parent.width; spacing: 0
                            Repeater {
                                model: modelData.items
                                delegate: Rectangle {
                                    id: it
                                    required property var modelData
                                    required property int index
                                    readonly property string slot: "p:" + app.cfgKey + ":" + pg2.tab + ":" + modelData.k
                                    readonly property string cmd: app.revealCmdItem(pg2.tab, modelData.k)
                                    readonly property bool shown: app.revealed[slot] !== undefined
                                    readonly property bool canEye: cmd !== "" && (modelData.v.indexOf("••••••") >= 0 || shown)
                                    Layout.fillWidth: true; implicitHeight: Math.max(30, pv2.implicitHeight + 12); color: "transparent"
                                    Rectangle { visible: index > 0; width: parent.width; height: 1; color: app.line; opacity: 0.6 }
                                    Text { x: 14; anchors.verticalCenter: parent.verticalCenter; width: 190; text: modelData.k; color: app.muted; font.pixelSize: 12; elide: Text.ElideMiddle }
                                    Text { id: pv2; x: 214; width: parent.width - 228 - (it.canEye ? 34 : 0); anchors.verticalCenter: parent.verticalCenter
                                        text: it.shown ? app.revealed[it.slot] : modelData.v; color: it.shown ? app.logYellow : app.fg
                                        font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere }
                                    IconBtn { visible: it.canEye; x: parent.width - 36; anchors.verticalCenter: parent.verticalCenter; width: 28; height: 26; hot: true
                                        icon: it.shown ? "visibility_off" : "visibility"; busy: !!app.revealBusy[it.slot]
                                        tip: it.shown ? app.tr("Ẩn giá trị", "Hide value") : app.tr("Hiện giá trị (tự ẩn lại sau 30 giây)", "Show value (auto-hides after 30 s)")
                                        onClicked: app.toggleReveal(it.slot, it.cmd) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    // khung hiển thị code/config: số dòng + tô màu cú pháp
    component CodeView: Rectangle {
        id: cv2
        property string text
        property string empty: ""
        property string scopeKey: ""       // tiền tố slot reveal (mỗi nguồn một tiền tố)
        property var revealFn: null        // (số dòng) => đuôi lệnh "rv" ; "" = dòng này không hỗ trợ reveal
        radius: 8; color: app.win; border.width: 1; border.color: app.line; clip: true
        Txt { visible: cv2.text === ""; anchors.centerIn: parent; text: cv2.empty; color: app.muted; size: 12 }
        ListView {
            anchors.fill: parent; anchors.margins: 2; clip: true; boundsBehavior: Flickable.StopAtBounds
            model: cv2.text === "" ? [] : cv2.text.replace(/\n$/, "").split("\n")
            delegate: Item {
                id: li
                required property string modelData
                required property int index
                readonly property string slot: cv2.scopeKey + ":" + (index + 1)
                readonly property string cmd: cv2.revealFn ? cv2.revealFn(index + 1) : ""
                readonly property bool shown: app.revealed[slot] !== undefined
                readonly property bool canEye: cmd !== "" && (modelData.indexOf("••••••") >= 0 || shown)
                width: ListView.view.width; height: Math.max(19, ct.implicitHeight + 2)
                Text { x: 6; y: 2; width: 36; text: index + 1; horizontalAlignment: Text.AlignRight; color: app.muted; opacity: 0.6; font.family: "monospace"; font.pixelSize: 10 }
                Text { id: ct; x: 52; y: 1; width: parent.width - 60 - (li.canEye ? 32 : 0); textFormat: Text.RichText; text: app.cfgHtml(li.shown ? app.revealed[li.slot] : modelData); color: app.fg
                    font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere }
                IconBtn { visible: li.canEye; x: parent.width - 30; y: 0; width: 26; height: 20; hot: true
                    icon: li.shown ? "visibility_off" : "visibility"; busy: !!app.revealBusy[li.slot]
                    tip: li.shown ? app.tr("Ẩn giá trị", "Hide value") : app.tr("Hiện giá trị (tự ẩn lại sau 30 giây)", "Show value (auto-hides after 30 s)")
                    onClicked: app.toggleReveal(li.slot, li.cmd) }
            }
        }
    }
    // chip đếm + lọc theo mức log
    component LogChip: Rectangle {
        id: lc
        property string kind; property string label; property int n: 0; property color c
        readonly property bool on: app.logFilter === kind
        implicitWidth: lcr.implicitWidth + 20; implicitHeight: 28; radius: 8
        color: on ? Qt.rgba(c.r, c.g, c.b, 0.18) : "transparent"; border.width: 1; border.color: on ? c : app.line
        opacity: n === 0 && kind !== "all" ? 0.5 : 1
        Row {
            id: lcr; anchors.centerIn: parent; spacing: 6
            Rectangle { visible: lc.kind !== "all"; width: 8; height: 8; radius: 4; color: lc.c; anchors.verticalCenter: parent.verticalCenter }
            Txt { text: lc.n; size: 12; bold: true; anchors.verticalCenter: parent.verticalCenter }
            Txt { text: lc.label; size: 11; color: app.muted; anchors.verticalCenter: parent.verticalCenter }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.logFilter = lc.on && lc.kind !== "all" ? "all" : lc.kind }
    }
    // vùng bấm có tooltip (hiện sau 350 ms rê chuột)
    component TipArea: MouseArea {
        id: ta
        property string tip
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        Timer { id: td; interval: 350; onTriggered: if (ta.tip !== "") app.showTip(ta, ta.tip) }
        onContainsMouseChanged: { if (containsMouse) td.restart(); else { td.stop(); app.hideTip(); } }
        onPressed: { td.stop(); app.hideTip(); }
    }
    component Txt: Text {
        property int size: 13
        property bool bold: false
        color: app.fg
        font.pixelSize: size
        font.weight: bold ? Font.DemiBold : Font.Normal
    }
    component Spin: Text {
        property int size: 20
        text: "progress_activity"
        font.family: app.iconFont; font.pixelSize: size; color: app.accent
        verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignHCenter
        RotationAnimator on rotation { from: 0; to: 360; duration: 900; loops: Animation.Infinite; running: parent !== null }
    }
    component Sym: Text {
        property int size: 20
        font.family: app.iconFont; font.pixelSize: size; color: app.fg
        verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignHCenter
    }
    // nút chữ (có icon, bản primary màu accent)
    component Btn: Rectangle {
        id: bt
        property string text
        property string icon
        property string tip
        property bool primary: false
        property bool danger: false
        property bool busy: false
        property color fill: app.accent
        signal clicked
        implicitWidth: br.implicitWidth + 24; implicitHeight: 32; radius: 8
        color: primary ? (bm.containsMouse ? Qt.lighter(fill, 1.12) : fill) : (bm.containsMouse ? app.cardHover : app.card)
        border.width: primary ? 0 : 1; border.color: app.line
        Row {
            id: br; anchors.centerIn: parent; spacing: 6
            Spin { visible: bt.busy; size: 16; color: bt.primary ? "#fff" : app.accent; anchors.verticalCenter: parent.verticalCenter }
            Sym { visible: bt.icon !== "" && !bt.busy; text: bt.icon; size: 16; color: bt.primary ? "#fff" : bt.danger ? app.danger : app.fg; anchors.verticalCenter: parent.verticalCenter }
            Txt { text: bt.text; size: 12; bold: true; color: bt.primary ? "#fff" : bt.danger ? app.danger : app.fg; anchors.verticalCenter: parent.verticalCenter }
        }
        TipArea { id: bm; anchors.fill: parent; tip: bt.tip; onClicked: bt.clicked() }
    }
    component IconBtn: Rectangle {
        id: ib
        property string icon
        property string tip
        property bool danger: false
        property bool hot: false
        property bool busy: false       // đang chờ kết quả: hiện vòng xoay
        property bool locked: false     // dòng đang có thao tác khác: không cho bấm
        signal clicked
        implicitWidth: 30; implicitHeight: 30; radius: 7
        color: im.containsMouse && !ib.locked ? app.cardHover : "transparent"
        opacity: busy ? 1 : locked ? 0.3 : (hot || im.containsMouse ? 1 : 0.45)
        Sym { anchors.centerIn: parent; visible: !ib.busy; text: ib.icon; size: 18; color: ib.danger && im.containsMouse ? app.danger : app.fg }
        Spin { anchors.centerIn: parent; visible: ib.busy; size: 18 }
        TipArea { id: im; anchors.fill: parent; tip: ib.tip; cursorShape: ib.locked ? Qt.ArrowCursor : Qt.PointingHandCursor; onClicked: if (!ib.locked && !ib.busy) ib.clicked() }
    }
    component NavItem: Rectangle {
        id: ni
        property string icon; property string label; property bool active: false
        property string badge: ""; property string chevron: ""; property color badgeColor: app.danger
        signal clicked
        Layout.fillWidth: true; implicitHeight: 32; radius: 8
        color: active ? (app.dark ? "#232326" : "#dcdce0") : (nm.containsMouse ? app.cardHover : "transparent")
        RowLayout {
            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8; spacing: 10
            Sym { text: ni.icon; size: 18; color: ni.active ? app.fg : app.muted }
            Txt { text: ni.label; Layout.fillWidth: true; elide: Text.ElideRight; color: ni.active ? app.fg : app.muted; bold: ni.active }
            Sym { visible: ni.chevron !== ""; text: ni.chevron; size: 16; color: app.muted }
            Rectangle { visible: ni.badge !== ""; implicitWidth: 22; implicitHeight: 18; radius: 5; color: app.cardHover; border.width: 1; border.color: app.line
                Txt { anchors.centerIn: parent; text: ni.badge; size: 10; bold: true; color: ni.badgeColor } }
        }
        MouseArea { id: nm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ni.clicked() }
    }
    component SubItem: Rectangle {
        id: si2
        property string label; property bool active: false; property bool muted: false
        property color dot: "transparent"; property bool removable: false
        signal clicked
        signal remove
        Layout.fillWidth: true; implicitHeight: 28; radius: 6
        color: active ? (app.dark ? "#232326" : "#dcdce0") : (sm.containsMouse ? app.cardHover : "transparent")
        Rectangle { x: -11; anchors.verticalCenter: parent.verticalCenter; width: 8; height: 1; color: app.line }
        RowLayout {
            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 6; spacing: 8
            Txt { text: si2.label; size: 12; Layout.fillWidth: true; elide: Text.ElideRight; color: si2.active ? app.fg : app.muted }
            Rectangle { visible: si2.dot != "#00000000"; implicitWidth: 7; implicitHeight: 7; radius: 4; color: si2.dot }
            Sym { visible: si2.removable && sm.containsMouse; text: "close"; size: 14; color: app.muted
                MouseArea { anchors.fill: parent; onClicked: si2.remove() } }
        }
        MouseArea { id: sm; anchors.fill: parent; hoverEnabled: true; z: -1; cursorShape: Qt.PointingHandCursor; onClicked: si2.clicked() }
    }
    // ô tìm kiếm dùng chung: gõ vào app.typed, bộ lọc (app.query) cập nhật sau 220 ms
    component FilterBox: Rectangle {
        id: sb
        property string hint
        implicitWidth: 300; implicitHeight: 32; radius: 8; color: app.card
        border.width: 1; border.color: si.activeFocus ? app.accent : app.line
        RowLayout {
            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 8; spacing: 8
            Sym { text: "search"; size: 16; color: app.muted }
            TextInput {
                id: si
                Layout.fillWidth: true; verticalAlignment: TextInput.AlignVCenter
                color: app.fg; font.pixelSize: 12; clip: true; selectionColor: app.accent
                // Bộ gõ (fcitx5 Telex/VNI) giữ chữ đang gõ trong preeditText tới khi nhấn Space:
                // tính cả phần đó để placeholder mất ngay và bộ lọc chạy ngay khi gõ.
                readonly property string typed: text + preeditText
                onTypedChanged: if (app.typed !== typed) app.typed = typed
                Keys.onEscapePressed: { Qt.inputMethod.reset(); text = ""; }
                Connections {
                    target: app
                    function onTypedChanged(): void { if (si.typed !== app.typed) si.text = app.typed; }
                }
                Component.onCompleted: text = app.typed
                Txt { visible: !si.typed; anchors.verticalCenter: parent.verticalCenter; text: sb.hint; color: app.muted; size: 12 }
            }
            Sym { visible: si.typed !== ""; text: "close"; size: 14; color: app.muted
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { Qt.inputMethod.reset(); si.text = ""; } } }
            Rectangle { visible: searchTimer.running; implicitWidth: 6; implicitHeight: 6; radius: 3; color: app.accent }
        }
    }
    // bảng: tiêu đề cột
    component THead: Rectangle {
        default property alias cells: hl.data
        Layout.fillWidth: true; implicitHeight: 40; color: "transparent"
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
        RowLayout { id: hl; anchors.fill: parent; anchors.leftMargin: 20; anchors.rightMargin: 0; spacing: 0 }
    }
    component HCell: Item {
        property string icon; property string text; property int w: 0; property bool last: false
        Layout.preferredWidth: w > 0 ? w : 100
        Layout.fillWidth: w === 0
        Layout.fillHeight: true
        Rectangle { visible: !parent.last; anchors.right: parent.right; width: 1; height: parent.height; color: app.line }
        Row {
            visible: parent.text !== ""; anchors.verticalCenter: parent.verticalCenter; spacing: 7
            Sym { text: parent.parent.icon; size: 15; color: app.muted; anchors.verticalCenter: parent.verticalCenter }
            Txt { text: parent.parent.text; size: 12; color: app.muted; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    // bảng: dòng dữ liệu
    component TRow: Rectangle {
        default property alias cells: rl.data
        readonly property bool hov: hh.hovered
        width: ListView.view ? ListView.view.width : (parent ? parent.width : 400)
        Layout.fillWidth: true
        implicitHeight: 44
        color: hh.hovered ? (app.dark ? "#18181a" : "#f0f0f3") : "transparent"
        HoverHandler { id: hh }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line; opacity: 0.6 }
        RowLayout { id: rl; anchors.fill: parent; anchors.leftMargin: 20; spacing: 0 }
    }
    component Cell: Item {
        property int w: 0
        Layout.preferredWidth: w > 0 ? w : 100
        Layout.fillWidth: w === 0
        Layout.fillHeight: true
        // nội dung đặt ở giữa theo chiều dọc
        default property alias body: inner.data
        Item { id: inner; anchors.fill: parent }
    }
    component Pill: Rectangle {
        id: pl
        property string text; property string tone: "muted"
        readonly property color c: tone === "good" ? app.good : tone === "bad" ? app.danger : tone === "warn" ? app.warn : tone === "busy" ? app.accent : app.muted
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        implicitWidth: pr.implicitWidth + 16; implicitHeight: 24; radius: 6
        color: Qt.rgba(c.r, c.g, c.b, 0.12); border.width: 1; border.color: Qt.rgba(c.r, c.g, c.b, 0.35)
        Row {
            id: pr; anchors.centerIn: parent; spacing: 5
            Sym { text: pl.tone === "good" ? "check_circle" : pl.tone === "bad" ? "cancel" : pl.tone === "warn" ? "warning" : pl.tone === "busy" ? "progress_activity" : "pause_circle"; size: 14; color: pl.c; anchors.verticalCenter: parent.verticalCenter
                RotationAnimator on rotation { from: 0; to: 360; duration: 900; loops: Animation.Infinite; running: pl.tone === "busy" } }
            Txt { text: pl.text; size: 12; color: pl.c; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    component Bar: Rectangle {
        property real pct: 0
        implicitHeight: 6; radius: 3; color: app.dark ? "#101011" : "#e8e8ed"
        Rectangle { width: parent.width * Math.min(100, parent.pct) / 100; height: parent.height; radius: 3; color: app.level(parent.pct)
            Behavior on width { NumberAnimation { duration: 400 } } }
    }
    // biểu đồ vùng realtime: lưới, nhãn trục, nhiều đường, rê chuột để xem giá trị
    component Chart: Item {
        id: ch
        property var series: []
        property real ceil: 0                 // 0 = tự co giãn
        property int span: 60                 // số mẫu hiển thị (60 mẫu x 2 s = 2 phút)
        property var fmt: v => String(Math.round(v))
        property int hi: -1                   // mẫu đang trỏ chuột (-1: không)
        readonly property int padL: 54
        onSeriesChanged: cv.requestPaint()
        onHiChanged: cv.requestPaint()
        onWidthChanged: cv.requestPaint()
        Canvas {
            id: cv
            anchors.fill: parent
            onPaint: {
                const c = getContext("2d"); c.reset();
                const L = ch.padL, B = 16, T = 8, R = 6;
                const w = width - L - R, h = height - T - B;
                if (w <= 0 || h <= 0) return;
                let mx = ch.ceil;
                if (mx <= 0) {
                    mx = 1024;
                    for (const s of ch.series) for (const v of s.data) if (v > mx) mx = v;
                    mx *= 1.15;
                }
                c.font = "10px sans-serif"; c.textBaseline = "middle"; c.textAlign = "right";
                for (let i = 0; i <= 4; i++) {
                    const y = T + h * i / 4;
                    c.strokeStyle = Qt.rgba(0.5, 0.5, 0.55, i === 4 ? 0.35 : 0.18); c.lineWidth = 1;
                    c.beginPath(); c.moveTo(L, Math.round(y) + 0.5); c.lineTo(L + w, Math.round(y) + 0.5); c.stroke();
                    c.fillStyle = app.muted; c.fillText(ch.fmt(mx * (1 - i / 4)), L - 8, y);
                }
                c.textBaseline = "alphabetic"; c.textAlign = "left"; c.fillStyle = app.muted;
                c.fillText(app.tr("2 phút trước", "2 min ago"), L, height - 3);
                c.textAlign = "right"; c.fillText(app.tr("bây giờ", "now"), L + w, height - 3);
                const X = (i, n) => L + w * (i + ch.span - n) / (ch.span - 1);
                const Y = v => T + h - h * Math.min(1, v / mx);
                for (const s of ch.series) {
                    const d = s.data, n = d.length; if (n < 2) continue;
                    const col = Qt.color(s.color);
                    c.beginPath();
                    for (let i = 0; i < n; i++) i ? c.lineTo(X(i, n), Y(d[i])) : c.moveTo(X(i, n), Y(d[i]));
                    c.strokeStyle = col; c.lineWidth = 1.8; c.lineJoin = "round"; c.stroke();
                    c.lineTo(X(n - 1, n), T + h); c.lineTo(X(0, n), T + h); c.closePath();
                    const g = c.createLinearGradient(0, T, 0, T + h);
                    g.addColorStop(0, Qt.rgba(col.r, col.g, col.b, 0.32)); g.addColorStop(1, Qt.rgba(col.r, col.g, col.b, 0.02));
                    c.fillStyle = g; c.fill();
                }
                // điểm trỏ chuột
                const n0 = ch.series.length ? ch.series[0].data.length : 0;
                if (ch.hi >= 0 && ch.hi < n0) {
                    const x = X(ch.hi, n0);
                    c.strokeStyle = Qt.rgba(0.6, 0.6, 0.65, 0.6); c.lineWidth = 1;
                    c.beginPath(); c.moveTo(x, T); c.lineTo(x, T + h); c.stroke();
                    for (const s of ch.series) if (s.data.length === n0) {
                        c.beginPath(); c.arc(x, Y(s.data[ch.hi]), 3.5, 0, 6.2832);
                        c.fillStyle = Qt.color(s.color); c.fill(); c.strokeStyle = app.card; c.lineWidth = 1.5; c.stroke();
                    }
                }
            }
        }
        MouseArea {
            anchors.fill: parent; hoverEnabled: true
            onPositionChanged: m => {
                const n = ch.series.length ? ch.series[0].data.length : 0;
                const w = width - ch.padL - 6;
                const k = Math.round((m.x - ch.padL) / w * (ch.span - 1)) - (ch.span - n);
                ch.hi = n > 1 && k >= 0 && k < n ? k : -1;
            }
            onExited: ch.hi = -1
        }
        // chú thích giá trị khi rê chuột
        Rectangle {
            visible: ch.hi >= 0 && ch.series.length > 0
            x: ch.padL + 6; y: 6; implicitWidth: tip.implicitWidth + 16; implicitHeight: tip.implicitHeight + 10; radius: 7
            color: app.dark ? "#262629" : "#ffffff"; border.width: 1; border.color: app.line
            Column {
                id: tip; anchors.centerIn: parent; spacing: 2
                Txt {
                    visible: ch.hi >= 0
                    text: { const n = ch.series[0]?.data.length ?? 0; const s = (n - 1 - ch.hi) * 2; return s === 0 ? app.tr("bây giờ", "now") : s + "s " + app.tr("trước", "ago"); }
                    size: 10; color: app.muted
                }
                Repeater {
                    model: ch.hi >= 0 ? ch.series : []
                    delegate: Row {
                        required property var modelData
                        spacing: 6
                        Rectangle { width: 7; height: 7; radius: 4; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                        Txt { text: modelData.label + "  " + ch.fmt(modelData.data[ch.hi] ?? 0); size: 11; bold: true }
                    }
                }
            }
        }
    }
    component ChartCard: Rectangle {
        id: cc
        property string title; property string value; property string sub
        property color valueColor: app.fg
        property var series: []
        property real ceil: 0
        property var fmt: v => String(Math.round(v))
        Layout.fillWidth: true; implicitHeight: 250; radius: 12; color: app.card; border.width: 1; border.color: app.line
        ColumnLayout {
            anchors.fill: parent; anchors.margins: 16; anchors.bottomMargin: 10; spacing: 8
            RowLayout {
                Layout.fillWidth: true; spacing: 12
                ColumnLayout {
                    spacing: 1
                    Txt { text: cc.title; size: 12; bold: true; color: app.muted }
                    Txt { text: cc.value; size: 26; bold: true; color: cc.valueColor }
                    Txt { visible: cc.sub !== ""; text: cc.sub; size: 11; color: app.muted }
                }
                Item { Layout.fillWidth: true }
                Row {
                    spacing: 12; Layout.alignment: Qt.AlignTop
                    visible: cc.series.length > 1
                    Repeater {
                        model: cc.series
                        delegate: Row {
                            required property var modelData
                            spacing: 5
                            Rectangle { width: 8; height: 8; radius: 4; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                            Txt { text: modelData.label; size: 11; color: app.muted }
                        }
                    }
                }
            }
            Chart { Layout.fillWidth: true; Layout.fillHeight: true; series: cc.series; ceil: cc.ceil; fmt: cc.fmt }
        }
    }
}
