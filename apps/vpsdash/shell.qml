import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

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
    property bool curSwap: false        // đổi chỉ số cur nhưng vẫn là máy đó (nạp lại vps.json / xoá máy khác): không nối lại
    property bool cfgBroken: false      // vps.json lỗi cú pháp/cấu trúc: chặn mọi lần lưu để không ghi đè file của người dùng
    property var cfgDoc: ({})           // các key top-level khác "hosts": giữ nguyên khi lưu
    property var cfgSkipped: []         // entry không hợp lệ (thiếu/sai host, port, key): không hiện nhưng vẫn ghi lại khi lưu
    property string cfgPendingSave: ""  // nội dung chờ ghi (lần ghi trước chưa xong)
    FileView {
        id: cfg
        path: app.cfgPath
        watchChanges: true; printErrors: false
        // đang ghi (hoặc còn hàng đợi ghi): bỏ qua, cfgSaver.onExited nạp lại khi hết hàng đợi (không đè thay đổi chưa ghi)
        readonly property bool saving: cfgSaver.running || app.cfgPendingSave !== ""
        onFileChanged: if (!saving) reload()
        onLoaded: {
            if (saving) return;
            const t = text();
            // file có mà rỗng (0 byte / chỉ khoảng trắng): coi là lỗi tạm thời, giữ nguyên danh sách đang có; chỉ FileNotFound mới là "chưa có file"
            if (t.trim() === "") app.markCfgBroken(app.tr("file rỗng (có thể đang được ghi dở; xoá file nếu muốn bắt đầu lại)", "the file is empty (maybe still being written; delete it to start over)"), false);
            else app.applyCfg(t);
        }
        onLoadFailed: err => { if (saving) return; if (err === FileViewError.FileNotFound) app.applyCfg(""); else app.markCfgBroken(app.tr("không đọc được file", "cannot read the file"), false); }
    }
    function hostName(h): string { return String(h?.name || String(h?.host ?? "").split("@").pop()); }
    function hostOk(s: string): bool { return /^[A-Za-z0-9_.@:-]+$/.test(s) && !s.split("@").some(x => x.startsWith("-")) && s !== "local"; }
    // port: số nguyên hoặc chuỗi toàn chữ số ("0x16", "1e2", true… không hợp lệ)
    function portNum(p): real { return typeof p === "number" ? p : typeof p === "string" && /^\d+$/.test(p) ? Number(p) : NaN; }
    function portOk(p): bool { const n = portNum(p); return Number.isInteger(n) && n >= 1 && n <= 65535; }
    function keyOk(k: string): bool { return !k.startsWith("-") && !/[\x00-\x1f]/.test(k); }
    function hostEntryOk(h): bool {
        return !!h && typeof h === "object" && !Array.isArray(h) && typeof h.host === "string" && hostOk(h.host)
            && (h.port === undefined || h.port === null || portOk(h.port))
            && (h.key === undefined || h.key === null || (typeof h.key === "string" && keyOk(h.key)));
    }
    function applyCfg(txt: string) {
        let doc = {};
        if (txt.trim() !== "") {
            try { doc = JSON.parse(txt); } catch (e) { markCfgBroken(String(e?.message ?? e), true); return; }
        }
        if (doc === null || typeof doc !== "object" || Array.isArray(doc) || (doc.hosts !== undefined && !Array.isArray(doc.hosts))) {
            markCfgBroken(tr("sai cấu trúc (cần {\"hosts\": [...]})", "unexpected structure (expected {\"hosts\": [...]})"), true); return;
        }
        const all = doc.hosts ?? [], bad = all.filter(h => !hostEntryOk(h));
        const ok = all.filter(h => hostEntryOk(h)).map(h => h.port === undefined || h.port === null ? h : Object.assign({}, h, { port: portNum(h.port) }));
        const rest = Object.assign({}, doc); delete rest.hosts;
        if (bad.length > 0 && bad.length !== cfgSkipped.length)
            toast(tr("vps.json: bỏ qua ", "vps.json: skipped ") + bad.length + tr(" mục không hợp lệ (thiếu/sai host, port hoặc key), vẫn giữ trong file", " invalid entries (missing/bad host, port or key), kept in the file"), true);
        cfgBroken = false; cfgDoc = rest; cfgSkipped = bad;
        // giữ máy đang xem theo name/host (chỉ số có thể đổi khi file bị sửa ngoài app)
        const prev = curHost, next = [hosts[0]].concat(ok);
        let i = next.findIndex(h => hostName(h) === hostName(prev) && h.host === prev.host);
        if (i < 0) i = next.findIndex(h => h.host === prev.host && Number(h.port ?? 22) === Number(prev.port ?? 22));
        hosts = next;
        if (i < 0) { cur = 0; return; }
        if (i !== cur) { curSwap = true; cur = i; curSwap = false; }
        if (i > 0 && (Number(next[i].port ?? 22) !== Number(prev.port ?? 22) || (next[i].key ?? "") !== (prev.key ?? ""))) reconnect();
    }
    property string cfgBak: ""          // tên bản sao lưu lần lỗi gần nhất (vps.json.bak-<thời điểm>)
    function markCfgBroken(msg: string, backup: bool) {
        if (cfgBroken) return;      // đã lỗi sẵn: không sao lưu / báo lại (không để nội dung lỗi mới đè bản sao trước)
        cfgBroken = true;
        if (backup) {
            // bản sao kèm thời điểm, -n: không ghi đè; không đụng file gốc
            cfgBak = "vps.json.bak-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss");
            Quickshell.execDetached(["cp", "-n", "--", cfgPath, cfgPath.replace(/vps\.json$/, cfgBak)]);
        }
        toast(tr("vps.json lỗi: ", "vps.json is invalid: ") + msg + (backup ? tr(" · đã sao lưu sang ", " · backed up to ") + cfgBak : "")
            + tr(" · tạm khoá lưu danh sách máy", " · saving the machine list is blocked"), true);
    }
    function saveHosts(): bool {
        if (cfgBroken) {
            toast(tr("vps.json đang lỗi nên không lưu (tránh ghi đè). Sửa file", "vps.json is invalid, not saving (to avoid overwriting it). Fix the file") + (cfgBak !== "" ? tr(" (bản sao: ", " (copy: ") + cfgBak + ")" : "") + tr(" rồi thử lại.", " and try again."), true);
            return false;
        }
        cfgPendingSave = JSON.stringify(Object.assign({}, cfgDoc, { hosts: hosts.slice(1).concat(cfgSkipped) }), null, 2) + "\n";
        if (!cfgSaver.running) cfgSaver.begin();
        return true;
    }
    // số byte UTF-8 của chuỗi (surrogate lẻ: Qt ghi thành U+FFFD, 3 byte)
    function utf8Len(s: string): int {
        let n = 0;
        for (let i = 0; i < s.length; i++) {
            const c = s.charCodeAt(i);
            if (c < 0x80) n += 1;
            else if (c < 0x800) n += 2;
            else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length && (s.charCodeAt(i + 1) & 0xfc00) === 0xdc00) { n += 4; i++; }
            else n += 3;
        }
        return n;
    }
    // ghi nguyên tử: nội dung qua stdin vào file tạm cùng thư mục với file đích thật (vps.json là symlink thì ghi vào đích readlink -f),
    // đủ đúng số byte ($2) mới sync + mv đè (giữ quyền file cũ); đường dẫn và độ dài qua argv
    Process {
        id: cfgSaver
        property string payload: ""
        property string expect: "0"
        command: ["sh", "-c", "set -eu; mkdir -p -- \"$(dirname -- \"$1\")\"; p=$(readlink -f -- \"$1\"); t=$(mktemp -- \"$p.XXXXXX\"); trap 'rm -f -- \"$t\"' EXIT; cat > \"$t\"; "
            + "[ \"$(wc -c < \"$t\")\" -eq \"$2\" ] || { rm -f -- \"$t\"; exit 1; }; if [ -e \"$p\" ]; then chmod --reference=\"$p\" -- \"$t\"; fi; sync -- \"$t\"; mv -f -- \"$t\" \"$p\"; trap - EXIT",
            "sh", app.cfgPath, expect]
        function begin() {
            if (running || app.cfgPendingSave === "") return;     // Qt.callLater có thể gọi trùng: không chạy với payload rỗng
            payload = app.cfgPendingSave; app.cfgPendingSave = ""; expect = String(app.utf8Len(payload)); stdinEnabled = true; running = true;
        }
        onStarted: { write(payload); payload = ""; stdinEnabled = false; }
        onExited: code => {
            if (code !== 0) app.toast(app.tr("Không lưu được vps.json (mã ", "Could not save vps.json (exit ") + code + ")", true);
            if (app.cfgPendingSave !== "") Qt.callLater(cfgSaver.begin);
            else cfg.reload();      // hết hàng đợi: nạp lại (thay đổi ngoài app trong lúc ghi đã bị bỏ qua)
        }
    }
    function addHost(name: string, host: string, port: string, key: string): bool {
        name = name.trim(); host = host.trim(); port = port.trim(); key = key.trim();
        if (cfgBroken) { saveHosts(); return false; }
        if (!hostOk(host)) { toast(tr("Địa chỉ không hợp lệ (dạng user@host, không bắt đầu bằng '-')", "Invalid address (user@host, must not start with '-')"), true); return false; }
        if (port !== "" && !/^\d+$/.test(port) || !portOk(port === "" ? 22 : port)) { toast(tr("Port phải là số 1–65535", "Port must be a number 1–65535"), true); return false; }
        if (key !== "" && !keyOk(key)) { toast(tr("Đường dẫn key không hợp lệ (không bắt đầu bằng '-')", "Invalid key path (must not start with '-')"), true); return false; }
        const p = port === "" ? 22 : Number(port), nm = name || host.split("@").pop();
        const dup = hosts.find(h => (h.host === host && Number(h.port ?? 22) === p) || hostName(h) === nm);
        if (dup) { toast(tr("Trùng với máy ", "Duplicate of ") + hostName(dup) + (dup.host === host ? " (host + port)" : tr(" (trùng tên)", " (same name)")), true); return false; }
        hosts = hosts.concat([{ name: nm, host: host, port: p, key: key }]);
        saveHosts(); cur = hosts.length - 1;
        return true;
    }
    function askRemoveHost(i: int) {
        if (i < 1 || i >= hosts.length) return;
        if (cfgBroken) { saveHosts(); return; }     // file lỗi: báo ngay, không mở hộp thoại vô ích
        const h = hosts[i];
        confirmReq = { title: tr("Xoá máy ", "Remove machine ") + hostName(h) + "?", label: tr("Xoá", "Remove"), line: "",
            msg: h.host + ":" + (h.port ?? 22) + tr(" sẽ bị xoá khỏi vps.json (không thay đổi gì trên máy đó).", " will be removed from vps.json (nothing changes on that machine)."),
            act: "rmhost", arg: { name: hostName(h), host: h.host, port: Number(h.port ?? 22) } };
    }
    function removeHost(ref) {
        const i = hosts.findIndex((h, k) => k > 0 && hostName(h) === ref.name && h.host === ref.host && Number(h.port ?? 22) === ref.port);
        if (i < 1) return;
        if (cfgBroken) { saveHosts(); return; }
        const wasCur = i === cur;
        hosts = hosts.filter((h, k) => k !== i);
        if (wasCur) cur = 0;
        else if (cur > i) { curSwap = true; cur--; curSwap = false; }
        saveHosts();
    }

    // ------------------------------------------------------------------ dữ liệu
    property var info: ({})
    property var st: null
    property string conn: "connecting"      // connecting | ok | error
    property var errLines: []           // 5 dòng stderr cuối: { t, a: lần thử (attemptSeq), ok: nhận lúc đang kết nối ok }
    readonly property string errText: errLines.map(x => x.t).join("\n")
    property string page: "overview"        // overview | services | docker | procs
    property string query: ""           // chuỗi lọc đã áp dụng (sau debounce)
    property string typed: ""           // chuỗi đang gõ trong ô tìm kiếm
    onTypedChanged: typed === "" ? (query = "") : searchTimer.restart()
    Timer { id: searchTimer; interval: 220; onTriggered: app.query = app.typed }
    property string tab: "all"          // tab lọc của trang hiện tại (container: theo runtime)
    property string dockState: "all"    // container: all | running | stopped
    property string sortKey: "name"
    property bool machinesOpen: true
    property bool sideOpen: true        // ẩn/hiện thanh bên (Ctrl+B)
    property bool addOpen: false
    readonly property var sortOpts: page === "services" ? ["name", "status"] : page === "docker" ? ["name", "state"] : ["cpu", "mem", "name"]
    function sortLabel(k: string): string {
        return ({ name: tr("Tên", "Name"), status: tr("Trạng thái", "Status"), state: tr("Trạng thái", "State"), cpu: "CPU", mem: "RAM" })[k] ?? k;
    }
    // ---- phím tắt
    function pickHost(i: int) { if (i >= 0 && i < hosts.length) cur = i; }
    function focusSearch() { if (listPage && st !== null && confirmReq === null && cfgUnit === "" && logId === "") filterBox.focusInput(); }
    // đang gõ trong ô nhập (TextInput / TextEdit không readOnly): phím tắt Ctrl+… không cướp phím (trừ Esc)
    function editing(): bool { const f = pageArea.Window.activeFocusItem; return !!f && f.readOnly === false && typeof f.cursorPosition === "number"; }
    function hotHost(i: int) { if (!editing()) pickHost(i); }
    readonly property string escTarget: confirmReq !== null ? "confirm" : cfgUnit !== "" ? "cfg" : logId !== "" ? "log"
        : logPickOpen ? "pick" : showPermNg && page === "nginx" ? "perm" : addOpen ? "add" : typed !== "" ? "search" : ""
    function escTop() {
        const t = escTarget;
        if (t === "confirm") confirmReq = null;
        else if (t === "cfg") cfgUnit = "";
        else if (t === "log") logId = "";
        else if (t === "pick") logPickOpen = false;
        else if (t === "perm") showPermNg = false;
        else if (t === "add") addOpen = false;
        else if (t === "search") { Qt.inputMethod.reset(); typed = ""; }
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
    readonly property bool isSec: page === "ports" || page === "ufw" || page === "f2b" || page === "nginx" || page === "sessions"
    readonly property bool listPage: page === "services" || page === "docker" || page === "procs"
    readonly property var secPorts: sec.ports ?? null
    readonly property var secSess: sec.sessions ?? null
    readonly property var secUfw: sec.ufw ?? null
    readonly property var secF2b: sec.f2b ?? null
    readonly property var secNg: sec.nginx ?? null
    readonly property bool hasPending: Object.keys(pending).length > 0
    property string ufwAct: "allow"
    property int f2bJail: 0
    property bool showPermNg: false
    property bool permWrite: true
    property var confirmReq: null       // { title, msg, label, line, warn, act?, arg? }
    function askConfirm(title: string, msg: string, label: string, line: string) { confirmReq = { title: title, msg: msg, label: label, line: line, warn: "" }; }
    // xác nhận xong: act cục bộ (vd xoá máy khỏi vps.json) hoặc gửi line tới collector
    function runConfirm(r) { if (!r) return; if (r.act === "rmhost") removeHost(r.arg); else send(r.line); }
    readonly property var secScopes: ["ports", "ufw", "f2b", "nginx", "sessions"]   // phạm vi collector "sec" hỗ trợ (khớp collector.py)
    function pollSec() { if (isSec && secScopes.indexOf(page) >= 0 && conn === "ok" && proc.running) proc.write("sec " + page + "\n"); }
    Timer { interval: 5000; repeat: true; triggeredOnStart: true; running: app.isSec && app.conn === "ok"; onTriggered: app.pollSec() }
    Timer { id: secSoon; interval: 500; onTriggered: app.pollSec() }
    function fixPage() {
        if ((page === "ufw" && !tools.ufw) || (page === "f2b" && !tools.fail2ban) || (page === "nginx" && !tools.nginx)) page = "overview";
    }
    // lệnh cài helper do collector gợi ý (hello.helper_install): chỉ nhận từ dòng hello ĐẦU TIÊN của mỗi kết nối (không cho thay giữa chừng);
    // không nhận khi hello.helper_install_err có lý do lỗi. Khi đó (hoặc chưa cài) dùng lệnh sudoers dự phòng do hello gửi:
    // sudo_snippet (quyền ghi) / sudo_snippet_ro (chỉ đọc). Tự ghép lệnh ở app: không làm nữa.
    property string helperInstall: ""
    property bool infoSeen: false       // đã nhận dòng hello/info đầu tiên của tiến trình collector hiện tại
    readonly property string permCmd: helperInstall || (permWrite ? info.sudo_snippet : info.sudo_snippet_ro) || ""

    // ------------------------------------------------------------------ clipboard
    // che giá trị bí mật trước khi copy (log có thể chứa token, mật khẩu, private key…)
    function maskSecrets(s: string): string {
        const M = "••••••";
        return s
            // khối private key; không có END (bị cắt) thì che tới hết chuỗi
            .replace(/(-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----)[\s\S]*?(?:(-----END [A-Z0-9 ]*PRIVATE KEY-----)|$)/g, (m, b, e) => b + "\n" + M + "\n" + (e ?? ""))
            .replace(/\b([a-z][a-z0-9+.-]*:\/\/[^\s:\/@]+:)[^\s@\/]+@/gi, "$1" + M + "@")                 // scheme://user:pass@
            .replace(/(Authorization\s*[:=]\s*(?:Bearer|Basic|Token)\s+)[^\s"',;]+/gi, "$1" + M)
            .replace(/\b(Bearer\s+)\S+/gi, "$1" + M)
            .replace(/((?:set-)?cookie\s*:\s*)[^\n]+/gi, "$1" + M)                                         // header Cookie: che cả dòng
            .replace(/(\bmysql(?:dump|admin)?\b[^\n]*?\s-p)\S+/g, "$1" + M)                                     // mysql -pMậtKhẩu
            .replace(/(--password(?:=|\s+))\S+/gi, "$1" + M)
            .replace(/\b(gh[pousr]_)\w+/g, "$1" + M)
            .replace(/\bsk_live_\w+/g, "sk_live_" + M)
            .replace(/\beyJ[\w-]+\.[\w-]+\.[\w-]+/g, "eyJ" + M)                                                 // JWT
            .replace(/\bAKIA[0-9A-Z]{16}\b/g, "AKIA" + M)
            // key=value / key: value (cả trong JSON, giá trị trong nháy có escape, giá trị trần gồm cả &)
            .replace(/(\w*(?:pass|pwd|secret|token|api[_-]?key|private[_-]?key|credential|cookie|session)\w*["']?\s*[=:]\s*)("(?:[^"\\\n]|\\.)*"?|'(?:[^'\\\n]|\\.)*'?|[^\s,;"']+)/gi, "$1" + M);
    }
    // sao chép bằng wl-copy (nội dung qua stdin): báo lỗi khi thiếu wl-copy hoặc wl-copy thoát lỗi
    property var copyQueue: null
    // sensitive: log / file cấu hình → wl-copy --sensitive (cliphist bỏ qua); wl-copy cũ không có cờ thì copy thường
    function copyText(text: string, okMsg: string, sensitive: bool) {
        if (copier.running) { copyQueue = { text: text, okMsg: okMsg, sensitive: sensitive }; return; }
        copier.payload = text; copier.okMsg = okMsg; copier.sensitive = sensitive; copier.stdinEnabled = true; copier.running = true;
    }
    Process {
        id: copier
        property string payload: ""
        property string okMsg: ""
        property bool sensitive: false
        command: ["sh", "-c", "command -v wl-copy >/dev/null 2>&1 || exit 127; if [ \"$1\" = 1 ] && wl-copy --help 2>&1 | grep -q -e --sensitive; then exec wl-copy --sensitive; fi; exec wl-copy",
            "sh", sensitive ? "1" : "0"]
        onStarted: { write(payload); payload = ""; stdinEnabled = false; }
        onExited: code => {
            if (code === 0) app.toast(okMsg, false);
            else app.toast(code === 127 ? app.tr("Không tìm thấy wl-copy (cài gói wl-clipboard)", "wl-copy not found (install wl-clipboard)")
                : app.tr("Sao chép thất bại (wl-copy mã ", "Copy failed (wl-copy exit ") + code + ")", true);
            if (app.copyQueue) { const q = app.copyQueue; app.copyQueue = null; Qt.callLater(() => app.copyText(q.text, q.okMsg, q.sensitive)); }
        }
    }

    // ------------------------------------------------------------------ xuất dữ liệu máy đang xem (JSON, đã qua maskSecrets)
    // chỉ các mục collector đã gửi; tên file do app tạo (host đã làm sạch [A-Za-z0-9._-]), không nhận đường dẫn/tên từ người dùng
    function exportSnapshot(): string {
        // che từng giá trị chuỗi TRƯỚC khi stringify: che sau trên JSON đã serialize có thể ăn mất dấu nháy/phẩy → JSON hỏng
        return JSON.stringify({ host: hostName(curHost), exported: new Date().toISOString(), ts: st?.ts ?? null,
            services: st?.services ?? null, docker: st?.docker ?? null, dstats: st?.dstats ?? null, updates: st?.updates ?? null, certs: st?.certs ?? null }, (k, v) => typeof v === "string" ? maskSecrets(v) : v, 2) + "\n";
    }
    // ghi vào thư mục Downloads (xdg-user-dir DOWNLOAD, mặc định ~/Downloads): nội dung qua stdin, noclobber (không đè file có sẵn)
    function exportFile() {
        if (exporter.running) { toast(tr("Đang xuất, chờ một chút", "Export in progress, please wait"), true); return; }
        const safe = hostName(curHost).replace(/[^A-Za-z0-9._-]/g, "_").slice(0, 64) || "host";
        exporter.fname = "quantum-vps-" + safe + "-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".json";
        exporter.payload = exportSnapshot();
        exporter.stdinEnabled = true; exporter.running = true;
    }
    Process {
        id: exporter
        property string payload: ""
        property string fname: ""
        command: ["sh", "-c", "set -eu; d=$(xdg-user-dir DOWNLOAD 2>/dev/null || true); if [ -z \"$d\" ] || [ \"$d\" = \"$HOME\" ]; then d=\"$HOME/Downloads\"; fi; mkdir -p -- \"$d\"; set -C; cat > \"$d/$1\"",
            "sh", fname]
        onStarted: { write(payload); payload = ""; stdinEnabled = false; }
        onExited: code => {
            if (code === 0) app.toast(app.tr("Đã xuất vào Downloads: ", "Exported to Downloads: ") + fname, false);
            else app.toast(app.tr("Xuất thất bại (mã ", "Export failed (exit ") + code + ")", true);
        }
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
    property var copyPending: ({})      // slot -> tên biến đang chờ giá trị gốc để sao chép (không hiện ra màn hình)
    property var revealSlots: ({})      // id rN -> slot
    property int revealSeq: 0
    Timer { id: revealTimer; interval: 30000; onTriggered: app.hideAllReveal() }
    function hideAllReveal() { revealed = ({}); revealBusy = ({}); revealSlots = ({}); copyPending = ({}); }
    // sao chép một dòng key-value dạng KEY=VALUE; giá trị đang che thì lấy giá trị gốc (không hiện ra) rồi mới copy
    function copyVar(slot: string, cmd: string, k: string, v: string) {
        const L = app.tr("Đã sao chép biến", "Variable copied");
        if (v.indexOf("••••••") < 0) { copyText(k + "=" + v, L, true); return; }
        if (revealed[slot] !== undefined) { copyText(k + "=" + revealed[slot], L, true); return; }
        if (cmd === "") { toast(tr("Không lấy được giá trị gốc", "Could not get the raw value"), true); return; }
        if (revealBusy[slot]) return;
        if (!proc.running) { toast(tr("Chưa kết nối tới máy", "Not connected to the host"), true); return; }
        copyPending = Object.assign({}, copyPending, { [slot]: k });
        toggleReveal(slot, cmd);
    }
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
    onCfgUnitChanged: { hideAllReveal(); cfgQuery = ""; }
    onCfgTabChanged: hideAllReveal()
    property string cfgKind: "svc"      // svc (systemd) | ct (container)
    property string cfgRt: ""           // runtime của container
    property string cfgTab: "unit"      // svc: unit | props | files   ·   ct: overview | net | storage | env | labels | json | files
    property string cfgQuery: ""        // ô tìm trong popup cấu hình (lọc các tab key-value)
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
    // bỏ mã màu ANSI (ESC[32m…) mà container in ra: Qt hiện thành ô vuông
    readonly property var ansiRe: new RegExp("[\\x00-\\x08\\x0b-\\x1f\\x7f" + String.fromCharCode(0xfffd) + "]\\[[0-9;?]*[ -/]*[@-~]", "g")
    readonly property var ctrlRe: new RegExp("[\\x00-\\x08\\x0b-\\x1f\\x7f" + String.fromCharCode(0xfffd) + "]", "g")
    function stripAnsi(s: string): string { return s.replace(ansiRe, "").replace(ctrlRe, ""); }
    function logLevel(line: string): string {
        if (!line) return "";
        const s = line.toLowerCase();
        const hasLevel = /\b(LOG|INFO|DEBUG|VERBOSE|TRACE)\b/.test(line);   // log ứng dụng (Nest…): dòng thường → trung tính
        if (/\bunban\b/.test(s)) return "ok";
        if (s.includes("không đọc được") || s.includes("hết thời gian")) return "err";
        if (/\b(error|err|failed|failure|fatal|critical|crit|emerg|panic|denied|refused|abort(ed)?|segfault|exception|traceback|killed|oom|unable|cannot|can't|could not|no such)\b/.test(s)) return "err";
        if (/\bban(ned)?\b/.test(s)) return "err";     // fail2ban chặn IP: log lỗi
        if (/\b(warn|warning|deprecated|retry(ing)?|timeout|timed out|invalid|unauthori[sz]ed|not found|ignored?|disconnect(ed)?|connection closed|too many|found|notice|slow|stopping|stopped|reset)\b/.test(s)) return "warn";
        if (hasLevel || /\b(started|success(ful(ly)?)?|accepted|ready|listening|finished|reached|reloaded|loaded|enabled|passed|done|completed?|unban|syntax is ok|ok|running|active)\b/.test(s)) return "ok";
        return "";
    }
    readonly property var logParsed: logText === "" ? [] : stripAnsi(logText).replace(/\n$/, "").split("\n").map((t, i) => ({ t: t, n: i + 1, lv: logLevel(t) }))
    readonly property var logShown: logParsed.filter(x => (logFilter === "all" || x.lv === logFilter) && (reqSel === "" || x.t.indexOf(reqSel) >= 0))
    readonly property var logCounts: ({ err: logParsed.filter(x => x.lv === "err").length, warn: logParsed.filter(x => x.lv === "warn").length, ok: logParsed.filter(x => x.lv === "ok").length })
    // ---- tìm request lỗi theo correlationId / traceId: tab "Request" trong popup log
    property int logTab: 0              // 0 = log · 1 = request
    property string reqScope: "svc"     // svc: log đang mở · all: toàn máy (collector reqscan)
    property string reqOnly: "all"      // all | err
    property string reqQuery: ""        // lọc theo chuỗi trong id
    property string reqSel: ""          // id đang lọc dòng log (bấm một hàng ở tab Request)
    property var reqAll: []             // kết quả reqscan (theo id + service)
    property int reqAllScanned: 0
    property bool reqLoaded: false
    property bool reqLoading: false
    property string reqErr: ""
    readonly property var reqErrRe: /\b(error|err|failed|failure|fatal|critical|exception|traceback|panic|unhandled|timed out|timeout|refused|unable)\b|\b(status(?:code)?|http|code)["']?\s*[:=\/ ]\s*5\d\d\b/i
    readonly property var reqWarnRe: /\b(warn|warning)\b|\b(status(?:code)?|http|code)["']?\s*[:=\/ ]\s*4\d\d\b/i
    // gom dòng log của một service theo (loại, id): đếm lỗi / cảnh báo, lần cuối, dòng mẫu
    function reqGroup(lines: var, svc: string): var {
        const agg = {};
        for (const t of lines) {
            const ids = [];
            const re = /\b(correlation|trace)[-_]?id["']?\s*[:=]\s*["']?([A-Za-z0-9][A-Za-z0-9._:\-]{5,127})/gi;
            let m;
            while ((m = re.exec(t)) !== null) { const kd = m[1].toLowerCase() + "|" + m[2]; if (ids.indexOf(kd) < 0) ids.push(kd); }
            if (ids.length === 0) continue;
            const lv = reqErrRe.test(t) ? 2 : reqWarnRe.test(t) ? 1 : 0;
            const tm = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})/.exec(t);
            const when = tm ? tm[1] + " " + tm[2] : "";
            for (const kd of ids) {
                const k = kd + "|" + svc;
                const parts = kd.split("|");
                let a = agg[k];
                if (!a) a = agg[k] = { kind: parts[0], id: parts[1], svcs: [svc], n: 0, err: 0, warn: 0, last: "", sample: "" };
                a.n++; if (lv === 2) a.err++; else if (lv === 1) a.warn++;
                if (when > a.last) a.last = when;
                if (lv === 2 || a.err === 0) a.sample = t.trim().slice(0, 200);
            }
        }
        return Object.values(agg);
    }
    // gộp các dòng cùng (loại, id) từ nhiều service
    function reqMerge(rows: var): var {
        const m = {};
        for (const r of rows) {
            const k = r.kind + "|" + r.id;
            let a = m[k];
            if (!a) a = m[k] = { kind: r.kind, id: r.id, svcs: [], n: 0, err: 0, warn: 0, last: "", sample: "" };
            for (const s of (r.svcs ?? [r.svc])) if (a.svcs.indexOf(s) < 0) a.svcs.push(s);
            a.n += r.n; a.err += r.err; a.warn += r.warn;
            if (r.last > a.last) a.last = r.last;
            if (r.sample && (r.err > 0 || a.sample === "")) a.sample = r.sample;
        }
        return Object.values(m).sort((x, y) => y.err - x.err || y.n - x.n);
    }
    readonly property var reqRows: reqScope === "all" ? reqMerge(reqAll) : reqMerge(reqGroup(logParsed.map(x => x.t), logId))
    readonly property var reqView: reqRows.filter(r => (reqOnly !== "err" || r.err > 0) && (reqQuery.trim() === "" || r.id.toLowerCase().indexOf(reqQuery.trim().toLowerCase()) >= 0))
    readonly property int reqScanned: reqScope === "all" ? reqAllScanned : logParsed.length
    function setLogTab(t: int): void { logTab = t; if (t === 1 && reqScope === "all" && !reqLoaded && !reqLoading) reqRefresh(); }
    function setReqScope(s: string): void { reqScope = s; if (s === "all" && !reqLoaded && !reqLoading) reqRefresh(); }
    function reqRefresh(): void {
        if (conn !== "ok") { reqErr = tr("Đang mất kết nối, thử lại sau khi kết nối lại", "Disconnected, try again once reconnected"); return; }
        reqErr = ""; reqLoading = true; reqTimer.restart(); send("reqscan");
    }
    function reqGot(m: var): void {
        reqTimer.stop(); reqLoading = false; reqLoaded = true;
        reqAll = m.rows ?? []; reqAllScanned = m.scanned ?? 0; reqErr = m.err ?? "";
    }
    // bấm một hàng: theo service → mở tab log, lọc dòng có id đó; toàn máy → chép id
    function reqPick(id: string): void {
        if (reqScope === "all") { copyText(id, tr("Đã sao chép ID", "ID copied"), false); return; }
        reqSel = id; logTab = 0;
    }
    Timer { id: reqTimer; interval: 45000; onTriggered: if (app.reqLoading) { app.reqLoading = false; app.reqErr = app.tr("(hết thời gian chờ quét)", "(scan timed out)"); } }
    readonly property color logRed: dark ? "#ff6b61" : "#d70015"
    readonly property color logYellow: dark ? "#ffd60a" : "#a67c00"
    readonly property color logGreen: dark ? "#32d74b" : "#1a8f3a"
    function logColor(lv: string): color { return lv === "err" ? logRed : lv === "warn" ? logYellow : lv === "ok" ? logGreen : fg; }
    function clearPending(key: string) { const p = Object.assign({}, pending); delete p[key]; pending = p; }
    Timer { id: pendTimer; interval: 65000; onTriggered: app.pending = ({}) }
    Timer { id: logTimer; interval: 20000; onTriggered: if (app.logLoading) { app.logLoading = false; app.logText = app.tr("(hết thời gian chờ log)", "(timed out waiting for logs)"); } }
    // ---- popup chọn log máy: SSH / fail2ban / nginx (đều đọc từ journalctl, mở bằng popup log bên dưới)
    property bool logPickOpen: false
    // cmd: "logs <unit>" (journal, theo dõi realtime) · "flog <nguồn>" (đọc file log, snapshot 200 dòng cuối)
    readonly property var logSources: [
        { icon: "vpn_key", title: "SSH", cmd: "logs " + (svcAll.some(s => s.unit === "ssh.service") ? "ssh" : "sshd"), sub: "journalctl --unit=ssh",
          ok: svcAll.some(s => s.unit === "ssh.service" || s.unit === "sshd.service"), missing: tr("Không tìm thấy service ssh / sshd", "No ssh / sshd service found") },
        { icon: "shield", title: "Fail2ban", cmd: "flog fail2ban", sub: tr("File log của fail2ban (logtarget)", "fail2ban log file (logtarget)"),
          ok: !!tools.fail2ban, missing: tr("fail2ban chưa được cài", "fail2ban is not installed") },
        { icon: "language", title: "Nginx · error", cmd: "flog nginx-error", sub: "/var/log/nginx/error.log",
          ok: !!tools.nginx, missing: tr("nginx chưa được cài", "nginx is not installed") },
        { icon: "language", title: "Nginx · access", cmd: "flog nginx-access", sub: "/var/log/nginx/access.log",
          ok: !!tools.nginx, missing: tr("nginx chưa được cài", "nginx is not installed") }
    ]
    function openLog(cmd: string) { logPickOpen = false; send(cmd); }

    // ---- log theo dõi (live-follow): logsince (service) / dlogsince (container) định kỳ, nối dòng mới vào cuối buffer
    property string logKind: ""        // "svc" | "ct": nguồn log đang mở ("" = không theo dõi, ví dụ nginx test)
    property string logRt: ""          // runtime của container đang mở (docker | podman…)
    property string logCursor: "-"     // cursor journal (svc) hoặc since (ct) để đọc tiếp; "-" = 200 mục cuối
    property bool logPaused: false     // tạm dừng: timer không gửi lệnh nữa
    property bool logWaiting: false    // đang chờ trả lời lần đọc trước
    property bool logReqInit: false    // lần đọc đang chờ là lần đầu ("-"): thay buffer, không nối thêm
    property real logReqAt: 0          // ms: lúc gửi lần đọc gần nhất (quá lâu thì gửi lại, phòng collector bỏ lệnh im lặng)
    property string logErr: ""         // lỗi đọc gần nhất (một dòng ngắn, không xoá buffer)
    readonly property int logMaxLines: 2000
    function followReq(): void {
        if (logId === "" || logKind === "" || logPaused || !proc.running || conn !== "ok") return;
        if (logWaiting && Date.now() - logReqAt < 25000) return;   // lượt trước chưa xong: không xếp thêm
        logWaiting = true; logReqAt = Date.now(); logReqInit = logCursor === "-";
        proc.write((logKind === "ct" ? "dlogsince " + logRt + " " + logId : logKind === "flog" ? "flogsince " + logId : "logsince " + logId) + " " + logCursor + "\n");
    }
    // nối dòng mới vào cuối buffer (init: thay buffer), giữ tối đa logMaxLines dòng cuối
    function appendFollow(ls: var, init: bool): void {
        const old = init || logText === "" ? [] : logText.replace(/\n$/, "").split("\n");
        const all = old.concat(ls);
        logText = all.length > logMaxLines ? all.slice(all.length - logMaxLines).join("\n") : all.join("\n");
    }
    // kết quả logsince / dlogsince: cur = cursor / since mới; more = còn dòng → đọc tiếp ngay, không đợi timer
    function followGot(ls: var, cur: var, more: bool, err: string): void {
        const init = logReqInit;
        logWaiting = false; logReqInit = false; logLoading = false; logTimer.stop();
        if (err === "" || ls.length > 0) appendFollow(ls, init);
        if (cur !== undefined && cur !== null && String(cur) !== "") logCursor = String(cur);
        logErr = err ? err.split("\n")[0].slice(0, 160) : "";
        if (more) followReq();
    }
    function toggleFollow(): void { logPaused = !logPaused; if (!logPaused) followReq(); }
    Timer { id: followTimer; interval: 3000; repeat: true; running: app.logId !== "" && app.logKind !== "" && !app.logPaused && app.conn === "ok"; onTriggered: app.followReq() }
    function send(line: string) {
        if (!proc.running) return;
        if (conn !== "ok") { toast(tr("Đang mất kết nối, thử lại sau khi kết nối lại", "Disconnected, try again once reconnected"), true); return; }
        const p = line.trim().split(/\s+/), key = p[p.length - 1];
        if (p[0] === "logs" || p[0] === "dlogs") {
            // mở log: theo dõi từ 200 mục cuối (logsince / dlogsince), các lần sau followTimer đọc tiếp từ cursor
            logId = key; logKind = p[0] === "dlogs" ? "ct" : "svc"; logRt = p[0] === "dlogs" ? p[1] : ""; logCursor = "-"; logPaused = false; logWaiting = false; logErr = "";
            logText = ""; logFilter = "all"; logTab = 0; reqSel = ""; logLoading = true; logTimer.restart();   // mở khung log ngay, hiện loading
            followReq(); return;
        } else if (p[0] === "flog") {
            // log từ file (fail2ban / nginx): theo dõi realtime bằng flogsince, đọc phần mới của file mỗi 3 s
            logId = key; logKind = "flog"; logRt = ""; logCursor = "-"; logPaused = false; logWaiting = false; logErr = "";
            logText = ""; logFilter = "all"; logTab = 0; reqSel = ""; logLoading = true; logTimer.restart();
            followReq(); return;
        } else if (p[0] === "nginx" && p[1] === "test") {
            logId = key; logKind = ""; logText = ""; logFilter = "all"; logLoading = true; logTimer.restart();
        } else if (p[0] === "dcfg") {
            cfgKind = "ct"; cfgRt = p[1]; cfgUnit = key; cfgData = null; cfgTab = "overview"; cfgFile = -1; cfgFileData = null; cfgFileLoading = false; cfgLoading = true; cfgTimer.restart();
        } else if (p[0] === "cfg") {
            cfgKind = "svc"; cfgRt = ""; cfgUnit = key; cfgData = null; cfgTab = "unit"; cfgFile = -1; cfgFileData = null; cfgFileLoading = false; cfgLoading = true; cfgTimer.restart();
        } else if (p[0] === "cfgread" || p[0] === "dcfgread") {
            cfgFile = parseInt(key); cfgFileData = null; cfgFileLoading = true;
        } else {
            pending = Object.assign({}, pending, { [key]: p[0] === "kill" ? "kill" : p[1] });
            actAt[hostKey() + "|" + key] = Date.now();     // không cảnh báo service failed / container dừng do chính thao tác này
            pendTimer.restart();
        }
        proc.write(line + "\n");
    }
    function pendLabel(act: string): string {
        return ({ start: tr("Khởi động…", "Starting…"), stop: tr("Đang dừng…", "Stopping…"), restart: tr("Khởi động lại…", "Restarting…"),
            enable: tr("Đang bật…", "Enabling…"), disable: tr("Đang tắt…", "Disabling…"), kill: tr("Đang kết thúc…", "Killing…") })[act] ?? "…";
    }
    // ---- xác nhận thao tác phá huỷ (stop / disable / kill); unit SSH: cảnh báo mạnh cả khi restart
    function isSshUnit(u: string): bool { return /^(sshd?|openssh(-server)?|dropbear)(-[a-z]+)?(@.*)?\.(service|socket)$/.test(u); }
    function sshWarn(what: string, act: string): string {
        // disable không ngắt ngay: chỉ mất SSH sau lần khởi động lại máy (stop / restart mới mất ngay)
        if (act === "disable") return tr("CẢNH BÁO: ", "WARNING: ") + what + (curHost.host === "local"
                ? tr(" là SSH server của máy này. Tắt tự khởi động không ngắt ngay, nhưng SAU LẦN KHỞI ĐỘNG LẠI MÁY, máy khác sẽ không SSH vào được nữa.",
                    " is this machine's SSH server. Disabling does not cut anything now, but AFTER THE NEXT REBOOT other machines will no longer be able to SSH in.")
                : tr(" là SSH của VPS. Tắt tự khởi động không ngắt kết nối ngay, nhưng SAU LẦN KHỞI ĐỘNG LẠI VPS sẽ không SSH (và dashboard) vào được nữa; khi đó cần console / VNC của nhà cung cấp.",
                    " is the VPS's SSH server. Disabling does not drop the connection now, but AFTER THE NEXT VPS REBOOT neither SSH nor the dashboard can get in; you would then need the provider's console / VNC."));
        return curHost.host === "local"
            ? tr("CẢNH BÁO: ", "WARNING: ") + what + tr(" là SSH server của máy này: máy khác có thể không SSH vào được nữa.", " is this machine's SSH server: other machines may no longer be able to SSH in.")
            : tr("CẢNH BÁO: ", "WARNING: ") + what + tr(" là SSH của VPS. Dashboard kết nối qua SSH nên có thể MẤT KẾT NỐI tới máy này và KHÔNG tự khôi phục được từ dashboard (cần console / VNC của nhà cung cấp VPS).",
                " is the VPS's SSH server. The dashboard connects over SSH, so you may LOSE THE CONNECTION to this machine and CANNOT recover from the dashboard (you will need the provider's console / VNC).");
    }
    function svcAct(act: string, unit: string) {
        const line = "svc " + act + " " + unit, ssh = isSshUnit(unit), nm = unit.replace(/\.service$/, "");
        if (act === "start" || act === "enable" || (act === "restart" && !ssh)) { send(line); return; }
        const verb = ({ stop: tr("Dừng", "Stop"), disable: tr("Tắt tự khởi động", "Disable"), restart: tr("Khởi động lại", "Restart") })[act] ?? act;
        const msg = ({ stop: tr("Service dừng ngay; ứng dụng phụ thuộc vào nó có thể ngừng hoạt động.", "The service stops now; anything depending on it may stop working."),
            disable: tr("Service sẽ không tự khởi động cùng hệ thống nữa (đang chạy thì vẫn chạy tới lần khởi động lại máy).", "The service will no longer start at boot (it keeps running until the next reboot)."),
            restart: tr("Service sẽ dừng rồi chạy lại.", "The service will stop and start again.") })[act] ?? "";
        confirmReq = { title: verb + " " + nm + "?", msg: unit + " · " + msg, label: verb, line: line, warn: ssh ? sshWarn(unit, act) : "" };
    }
    function dockAct(act: string, c) {
        const line = "dock " + act + " " + c.rt + " " + c.name;
        if (act !== "stop") { send(line); return; }
        confirmReq = { title: tr("Dừng container ", "Stop container ") + c.name + "?", label: tr("Dừng", "Stop"), line: line, warn: "",
            msg: c.rt + " · " + c.image + "\n" + tr("Container dừng; dịch vụ chạy trong đó ngừng phục vụ cho tới khi khởi động lại.", "The container stops; whatever runs in it is unavailable until it is started again.") };
    }
    // Docker: compose theo project (dcomp <act> <rt> <project>) và xoá container đã dừng (drm).
    // down / pull / xoá luôn hỏi xác nhận; up / restart gửi ngay (giống restart container)
    // compose down/restart dừng cả project: đánh dấu mọi container cùng project là do người dùng (userActed tra theo tên container)
    function markProjectActed(c) {
        const now = Date.now();
        for (const d of (st?.docker ?? [])) if (d.rt === c.rt && d.project === c.project) actAt[hostKey() + "|" + d.name] = now;
    }
    function dcompAct(act: string, c) {
        const line = "dcomp " + act + " " + c.rt + " " + c.project;
        markProjectActed(c);
        if (act === "up" || act === "restart") { send(line); return; }
        confirmReq = { title: "Compose " + act + " " + c.project + "?", label: act === "down" ? tr("Down", "Down") : tr("Pull", "Pull"), line: line, warn: "",
            msg: c.rt + " · " + tr("container ", "container ") + c.name + "\n" + (act === "down"
                ? tr("Dừng và xoá container + network của project (volume giữ nguyên).", "Stops and removes the project's containers and networks (volumes are kept).")
                : tr("Kéo image mới nhất cho mọi service của project. Container đang chạy không đổi tới khi up lại.", "Pulls the latest image for every service in the project. Running containers stay as they are until brought up again.")) };
    }
    function askDockRm(c) {
        confirmReq = { title: tr("Xoá container ", "Remove container ") + c.name + "?", label: tr("Xoá", "Remove"), line: "drm " + c.rt + " " + c.name, warn: "",
            msg: c.rt + " · " + c.image + "\n" + tr("Container đã dừng sẽ bị xoá vĩnh viễn (volume giữ nguyên). Không hoàn tác được.", "The stopped container will be removed permanently (volumes are kept). This cannot be undone.") };
    }
    function askKill(p) {
        confirmReq = { title: tr("Kết thúc tiến trình ", "Terminate process ") + p.name + "?", label: tr("Kết thúc", "Terminate"), line: "kill " + p.pid,
            msg: "PID " + p.pid + " · " + p.user + "\n" + tr("Gửi SIGTERM: tiến trình sẽ thoát, dữ liệu chưa lưu của nó có thể mất.", "Sends SIGTERM: the process exits and may lose unsaved data."),
            warn: /^sshd/.test(p.name) ? sshWarn(p.name, "kill") : "" };
    }
    // tooltip (vẽ ở lớp phủ của vùng trang để không bị ListView cắt)
    property string tipText: ""
    property real tipX: 0
    property real tipY: 0
    property real tipH: 0
    function showTip(item: Item, text: string) { const p = item.mapToItem(pageArea, item.width / 2, 0); tipX = p.x; tipY = p.y; tipH = item.height; tipText = text; }
    function hideTip() { tipText = ""; }
    // Kết nối: chỉ báo "không kết nối được" sau 30 s vẫn chưa có dữ liệu; vẫn tự thử lại với backoff 2, 4, 8… tối đa 60 s.
    // Lỗi cần người dùng xử lý (auth, host key, passphrase/agent) thì dừng tự thử lại, chỉ còn nút Thử lại.
    readonly property int connectTimeout: 30
    property int elapsed: 0             // giây đã chờ kết nối
    property int attempt: 0             // số lần thử lại (cho backoff)
    property int attemptSeq: 0          // tăng mỗi lần chạy collector (gắn vào dòng stderr)
    property real retryAt: 0            // ms: lúc tự thử lại kế tiếp
    property bool restarting: false     // true khi chủ động dừng tiến trình để nối lại (bỏ qua onExited)
    // phân loại lỗi SSH theo stderr của lần thử gần nhất (bỏ qua dòng nhận lúc đang ok, vd stderr của lệnh trên VPS)
    readonly property string errKind: {
        if (curHost.host === "local") return "";
        const f = errLines.filter(x => !x.ok), a = f.length ? f[f.length - 1].a : -1;
        const s = f.filter(x => x.a === a).map(x => x.t).join("\n");
        if (/Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED/i.test(s)) return "hostkey";
        if (/passphrase|agent/i.test(s)) return "pass";
        if (/Permission denied/i.test(s)) return "auth";
        if (/timed out|Connection refused|No route to host|Could not resolve hostname/i.test(s)) return "net";
        return "";
    }
    readonly property bool errFatal: errKind === "auth" || errKind === "hostkey" || errKind === "pass"
    readonly property string errTitle: ({ auth: tr("Xác thực SSH thất bại", "SSH authentication failed"), hostkey: tr("Host key không khớp", "Host key verification failed"),
        pass: tr("Key cần passphrase / ssh-agent", "Key needs a passphrase / ssh-agent"), net: tr("Không tới được máy", "Host unreachable") })[errKind] ?? tr("Không kết nối được", "Connection failed")
    readonly property string errHint: ({
        auth: tr("SSH từ chối đăng nhập: kiểm tra user@host, file key và ~/.ssh/authorized_keys trên VPS (app chỉ đăng nhập bằng SSH key, không hỏi mật khẩu). Nếu key có passphrase: app không nhập được passphrase, hãy nạp key vào ssh-agent bằng ssh-add rồi bấm Thử lại.",
                 "SSH refused the login: check user@host, the key file and ~/.ssh/authorized_keys on the VPS (the app only uses SSH keys, it never asks for a password). If the key has a passphrase: the app cannot type it, load the key into ssh-agent with ssh-add, then press Retry."),
        hostkey: tr("Host key của VPS khác lần trước: có thể do cài lại máy / đổi IP, nhưng cũng có thể đang bị tấn công MITM. ĐỪNG xoá key cũ ngay: vào console / VNC của nhà cung cấp VPS, chạy ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub và đối chiếu với fingerprint ssh báo ở trên. Chỉ khi khớp mới xoá key cũ bằng lệnh dưới; lần ssh kế tiếp chỉ gõ yes nếu fingerprint hiện ra đúng fingerprint vừa đối chiếu.",
                    "The VPS host key differs from the known one: it may be a reinstall / new IP, but it may also be a MITM attack. Do NOT remove the old key right away: open the provider's console / VNC, run ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub and compare it with the fingerprint ssh reported above. Only if they match, remove the old key with the command below; on the next ssh, answer yes only if the fingerprint shown is the one you verified."),
        pass: tr("Key cần passphrase hoặc ssh-agent chưa chạy: bật ssh-agent (vd systemctl --user enable --now ssh-agent) rồi nạp key bằng ssh-add (lệnh dưới), sau đó bấm Thử lại.",
                 "The key needs a passphrase or ssh-agent is not running: start ssh-agent (e.g. systemctl --user enable --now ssh-agent), load the key with ssh-add (command below), then press Retry."),
        net: tr("Không tới được máy: kiểm tra địa chỉ, cổng SSH, firewall / security group và mạng. App vẫn tự thử lại.",
                "Cannot reach the machine: check the address, SSH port, firewall / security group and your network. The app keeps retrying.") })[errKind] ?? ""
    readonly property string errCmd: {
        const h = curHost, hn = String(h.host).split("@").pop(), p = Number(h.port ?? 22), k = String(h.key ?? "");
        if (errKind === "hostkey") return "ssh-keygen -R " + (p === 22 ? hn : "'[" + hn + "]:" + p + "'");
        if (errKind === "pass" || (errKind === "auth" && k !== "")) return "ssh-add" + (k === "" ? "" : " " + (/^[A-Za-z0-9_.\/~+-]+$/.test(k) ? k : "'" + k.replace(/'/g, "'\\''") + "'"));
        return "";
    }
    readonly property string retryLabel: proc.running && conn !== "ok" ? tr("đang thử lại", "retrying") + (attempt > 0 ? " (" + attempt + ")" : "") + "…"
        : retryTimer.running ? tr("tự thử lại sau ", "retrying in ") + Math.max(0, Math.ceil((retryAt - now) / 1000)) + "s" : ""
    function backoff(n: int): int { return Math.min(60, 2 * Math.pow(2, Math.max(0, n - 1))) * 1000; }
    function scheduleRetry(fromOk: bool) {
        if (!fromOk && errFatal) { conn = "error"; giveUp.stop(); retryTimer.stop(); retryAt = 0; return; }
        attempt++; retryTimer.interval = backoff(attempt); retryAt = Date.now() + retryTimer.interval; retryTimer.restart();
    }
    // nối lại ngay, giữ dữ liệu cũ (nút Thử lại, resume sau suspend): reset backoff
    function retryNow() {
        errLines = []; attempt = 0; elapsed = 0; retryAt = 0; conn = "connecting";
        retryTimer.stop(); attemptTimer.stop(); giveUp.restart();
        if (proc.running) { restarting = true; proc.running = false; }
        startTimer.restart();
    }
    // đổi máy / bấm Làm mới: xoá sạch dữ liệu cũ rồi nối lại
    function reconnect() {
        st = null; info = ({}); logId = ""; logLoading = false; cfgUnit = ""; logKind = ""; logWaiting = false; logCursor = "-"; logText = ""; pending = ({}); sec = ({}); confirmReq = null; hideTip(); lastRecv = 0; reqAll = []; reqLoaded = false; reqSel = ""; logTab = 0;
        histLong = []; timers = null; timersOff = false; timersAt = 0; helperInstall = ""; resetAlerts(); evAnnounce = true; evSrc = ({});
        retryNow();
    }
    Timer { id: giveUp; interval: app.connectTimeout * 1000; onTriggered: if (app.conn !== "ok") app.conn = "error" }
    // mỗi lần thử tối đa 30 s: quá thì dừng tiến trình (onExited lên lịch thử lại)
    Timer { id: attemptTimer; interval: app.connectTimeout * 1000; onTriggered: if (app.conn !== "ok" && proc.running) proc.running = false }
    Timer { id: retryTimer; onTriggered: startTimer.restart() }
    Timer { interval: 1000; repeat: true; running: app.conn === "connecting"; onTriggered: app.elapsed++ }
    // đổi máy: nối lại dashboard và mở luôn phiên terminal (ssh) cho máy mới, phiên của máy cũ đóng lại
    onCurChanged: if (!curSwap) { reconnect(); termStart(); }
    Timer {
        id: startTimer; interval: 150
        onTriggered: {
            if (proc.running) { startTimer.restart(); return; }   // chờ tiến trình cũ thoát hẳn rồi mới nối lại
            const h = app.curHost;
            proc.command = h.host === "local"
                ? ["python3", "-I", app.dir + "/collector.py", "local"]
                : ["python3", "-I", app.dir + "/collector.py", h.host, String(h.port ?? 22), h.key ?? ""];
            app.sentInterval = 0; app.attemptSeq++; app.retryAt = 0; app.histReq = false; app.infoSeen = false; app.statSeq = 0; app.resetLevels();
            proc.running = true; attemptTimer.restart();
        }
    }

    // ------------------------------------------------------------------ dữ liệu cũ / offline / chu kỳ lấy mẫu
    property real now: Date.now()
    // cửa sổ ẩn và đang ok: không cần đồng hồ (chỉ dùng cho badge offline / đếm ngược thử lại); hiện lại thì cập nhật ngay
    Timer { interval: 1000; repeat: true; triggeredOnStart: true; running: !(app.winHidden && app.conn === "ok"); onTriggered: app.now = Date.now() }
    property real lastRecv: 0           // ms: lúc nhận dòng stat cuối
    // thời điểm của dữ liệu: st.ts (giờ VPS) nếu khớp giờ máy này, lệch nhiều thì dùng lúc nhận
    readonly property real dataAt: { const t = (st?.ts ?? 0) * 1000; return t > 0 && Math.abs(t - lastRecv) < 5000 ? Math.min(t, lastRecv) : lastRecv; }
    // cửa sổ bị thu nhỏ (special:minimized của minimize.lua) hoặc nằm ở workspace không hiển thị: lấy mẫu thưa hơn
    readonly property var selfTop: {
        const c = Hyprland.toplevels.values.filter(t => (t.wayland?.appId || t.lastIpcObject?.class || "") === "org.quickshell" && (t.wayland?.title || t.title || "") === window.title);
        return c.find(t => t.lastIpcObject?.pid === Quickshell.processId) ?? c[0] ?? null;
    }
    readonly property bool winHidden: { const w = selfTop?.workspace; return !!w && (w.name === "special:minimized" || (w.id > 0 && !w.active)); }
    readonly property int pollInterval: winHidden ? 10 : 2
    property int sentInterval: 0        // giá trị đã gửi cho collector (0: chưa gửi, collector mặc định 2 s)
    property int prevInterval: 2
    property real intervalAt: 0
    // vừa đổi chu kỳ thì dòng kế tiếp vẫn có thể đến theo chu kỳ cũ
    readonly property int effInterval: { const s = sentInterval || 2; return now - intervalAt < prevInterval * 1000 + 3000 ? Math.max(s, prevInterval) : s; }
    readonly property bool stale: st !== null && (conn !== "ok" || now - dataAt > Math.max(10, 3 * effInterval) * 1000)
    onPollIntervalChanged: syncInterval()
    function syncInterval() {
        if (!proc.running || conn !== "ok" || sentInterval === pollInterval) return;
        prevInterval = sentInterval || 2; intervalAt = Date.now(); sentInterval = pollInterval;
        proc.write("interval " + pollInterval + "\n");
    }
    // phát hiện resume sau suspend (đồng hồ nhảy > 20 s giữa hai lần tick) và kết nối treo (ok mà lâu không có dữ liệu)
    property real lastTick: Date.now()
    Timer {
        interval: 5000; repeat: true; running: true
        onTriggered: {
            const t = Date.now(), gap = t - app.lastTick;
            app.lastTick = t;
            if (gap > 20000) app.retryNow();
            else if (app.conn === "ok" && proc.running && app.lastRecv > 0 && t - app.lastRecv > Math.max(30, 5 * app.effInterval) * 1000) proc.running = false;
        }
    }
    Process {
        id: proc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: l => {
                if (app.restarting) return;     // dòng còn sót của tiến trình cũ đang bị dừng để nối lại
                let m; try { m = JSON.parse(l); } catch (e) { return; }
                if (m.t === "hello" || m.t === "info") {
                    // helper_install (lệnh người dùng sẽ chạy với sudo) chỉ lấy từ dòng hello/info đầu tiên của kết nối này
                    const hi = m.helper_install; delete m.helper_install;
                    if (!app.infoSeen) { app.infoSeen = true; app.helperInstall = typeof hi === "string" && !m.helper_install_err ? hi : ""; }
                    app.info = Object.assign({}, app.info, m); app.fixPage();
                }
                else if (m.t === "reveal") {
                    const slot = app.revealSlots[m.key];
                    const b = Object.assign({}, app.revealBusy); delete b[slot]; app.revealBusy = b;
                    if (app.copyPending[slot] !== undefined) {
                        // lấy giá trị để sao chép: không đưa lên màn hình
                        const cp = Object.assign({}, app.copyPending); const k = cp[slot]; delete cp[slot]; app.copyPending = cp;
                        if (m.value === null || m.value === undefined) app.toast(m.err || app.tr("Không lấy được giá trị", "Could not get the value"), true);
                        else app.copyText(k + "=" + m.value, app.tr("Đã sao chép biến", "Variable copied"), true);
                    }
                    else if (m.value === null || m.value === undefined) app.toast(m.err || app.tr("Không lấy được giá trị", "Could not get the value"), true);
                    else { app.revealed = Object.assign({}, app.revealed, { [slot]: m.value }); revealTimer.restart(); }
                }
                else if (m.t === "cfg") { if (m.id === app.cfgUnit) { app.cfgData = m; app.cfgLoading = false; } }
                else if (m.t === "cfgfile") { if (m.id === app.cfgUnit && m.n === app.cfgFile) { app.cfgFileData = m; app.cfgFileLoading = false; } }
                else if (m.t === "sec") { const s = Object.assign({}, app.sec); s[m.scope] = m; app.sec = s; }
                else if (m.t === "stat") {
                    // dòng stat có thể thiếu services/docker (chỉ gửi khi đổi): gộp vào st cũ
                    const hl = m.hist_long_add; delete m.hist_long_add;
                    app.st = Object.assign({}, app.st ?? {}, m); app.lastRecv = Date.now(); app.statSeq++;
                    if (app.conn !== "ok") { app.conn = "ok"; app.attempt = 0; app.retryAt = 0; app.errLines = []; giveUp.stop(); retryTimer.stop(); attemptTimer.stop(); app.onConnectedNow(); }
                    app.syncInterval();
                    if (hl && typeof hl === "object") app.addHistLong(hl);
                    app.checkAlerts(m);
                    app.snapCur();
                }
                else if (m.t === "histlong") { if (Array.isArray(m.points)) app.mergeHistLong(m.points); }
                else if (m.t === "timers") app.timers = m;
                else if (m.t === "logs") { if (m.id === app.logId) { app.logText = m.text || app.tr("(trống)", "(empty)"); app.logLoading = false; } }
                else if (m.t === "logsince") { if (app.logKind === "svc" && m.unit === app.logId) app.followGot(m.lines ?? [], m.cursor, m.more === true, m.err ?? ""); }
                else if (m.t === "dlogsince") { if (app.logKind === "ct" && m.id === app.logId) app.followGot(m.lines ?? [], m.since, m.more === true, m.err ?? ""); }
                else if (m.t === "flogsince") { if (app.logKind === "flog" && m.id === app.logId) app.followGot(m.lines ?? [], m.pos, m.more === true, m.err ?? ""); }
                else if (m.t === "reqscan") app.reqGot(m);
                else if (m.t === "ev") app.onSecEvent(m);
                else if (m.t === "evsrc") app.evSrcGot(m);
                else if (m.t === "result") {
                    // lệnh timers lỗi: im lặng; collector cũ không có lệnh timers ("lệnh không hợp lệ: timers") thì không hỏi lại
                    if (!m.ok && m.id === "timers") { if (/^(lệnh không hợp lệ|unknown command|invalid command)/i.test(m.msg ?? "")) app.timersOff = true; return; }
                    // lỗi của chính lệnh poll sec (trang đang mở): không hiện toast, không poll lại ngay (tránh vòng lặp 500 ms báo lỗi liên tục); poll 5 s sau vẫn thử lại
                    if (!m.ok && /^phạm vi sec không hợp lệ/.test(m.msg ?? "")) return;   // lỗi của lệnh poll sec: không toast (poll 5 s sau thử lại)
                    if (m.id) app.clearPending(m.id); if (app.isSec && m.ok) secSoon.restart(); app.toast(m.msg || (m.ok ? "OK" : "Error"), !m.ok); }
            }
        }
        stderr: SplitParser {
            onRead: l => { if (app.restarting) return; const s = l.trim(); if (s) app.errLines = app.errLines.concat([{ t: s, a: app.attemptSeq, ok: app.conn === "ok" }]).slice(-5); }
        }
        onExited: code => {
            if (app.restarting) { app.restarting = false; return; }
            attemptTimer.stop();
            const fromOk = app.conn === "ok";
            if (fromOk) { app.conn = "connecting"; app.elapsed = 0; app.attempt = 0; giveUp.restart(); }   // mất kết nối giữa chừng: giữ st cũ, thử nối lại
            app.scheduleRetry(fromOk);
        }
    }
    Component.onCompleted: startTimer.start()

    // ------------------------------------------------------------------ Terminal: term.py chạy ssh (hoặc shell local) trong pty, giả lập VT
    // và gửi từng dòng màn hình dạng HTML. termModel = scrollback (termSb dòng đầu) + màn hình (termRows dòng).
    ListModel { id: termModel }
    property var termHost: null         // máy của phiên đang mở (null: chưa mở)
    property string termState: "idle"   // idle | run | exited
    property int termCode: 0
    property string termErr: ""
    property int termSb: 0
    property int termRows: 0
    property int termCx: 0
    property int termCy: 0
    property bool termCv: true
    property bool termAlt: false
    property string termTitle: ""
    property bool termFollow: true      // bám cuối khi có dữ liệu mới (cuộn lên xem lại thì thôi)
    property bool termStopping: false   // chủ động dừng để mở lại: bỏ qua onExited
    property var termSel: null          // { a: { r, c }, b: { r, c } } (r: chỉ số trong termModel)
    readonly property int termSbMax: 5000
    readonly property int termFontPx: 13
    readonly property color termBg: dark ? "#0e0e10" : "#ffffff"
    readonly property bool termOther: termHost !== null && JSON.stringify([termHost.host, termHost.port ?? 22, termHost.key ?? ""])
        !== JSON.stringify([curHost.host, curHost.port ?? 22, curHost.key ?? ""])
    function termWrite(o) { if (termProc.running) termProc.write(JSON.stringify(o) + "\n"); }
    function termText(s: string) { termWrite({ t: "text", d: s }); termFollow = true; }
    function termStart() {
        if (termProc.running) { termStopping = true; termProc.running = false; }
        termStartTimer.restart();
    }
    Timer {
        id: termStartTimer; interval: 60
        onTriggered: {
            if (termProc.running) { restart(); return; }
            const h = app.curHost;
            termModel.clear(); app.termSb = 0; app.termRows = 0; app.termSel = null; app.termErr = ""; app.termTitle = ""; app.termAlt = false; app.termFollow = true;
            app.termHost = h; app.termCode = 0;
            termProc.command = ["python3", "-I", app.dir + "/term.py", h.host, String(h.port ?? 22), h.key ?? "",
                String(Math.max(10, app.termColsFit)), String(Math.max(3, app.termRowsFit)), app.dark ? "dark" : "light"];
            app.termStopping = false; app.termState = "run"; termProc.running = true;
            if (app.page === "terminal") termIn.forceActiveFocus();
        }
    }
    function termStop() { if (termProc.running) termProc.running = false; }
    // mở phiên ssh trong app terminal riêng (kitty, foot…): argv truyền thẳng, không qua chuỗi shell
    function termExternal() {
        const h = curHost;
        const cmd = h.host === "local" ? [] : ["ssh", "-p", String(h.port ?? 22)].concat(h.key ? ["-i", h.key] : []).concat(["--", h.host]);
        Quickshell.execDetached(["sh", "-c", 'for t in kitty foot alacritty ghostty wezterm konsole xterm; do command -v "$t" >/dev/null 2>&1 || continue; '
            + '[ $# -eq 0 ] && exec "$t"; case "$t" in foot) exec foot "$@";; wezterm) exec wezterm start -- "$@";; *) exec "$t" -e "$@";; esac; done; exit 127', "sh"].concat(cmd));
    }
    // kích thước vừa vùng hiển thị (cập nhật bởi trang Terminal)
    property int termColsFit: 80
    property int termRowsFit: 24
    Timer { id: termResizeTimer; interval: 120; onTriggered: app.termWrite({ t: "resize", c: app.termColsFit, r: app.termRowsFit }) }
    onTermColsFitChanged: termResizeTimer.restart()
    onTermRowsFitChanged: termResizeTimer.restart()
    function termLine(l: string) {
        let m; try { m = JSON.parse(l); } catch (e) { return; }
        if (m.t === "upd") {
            if (Array.isArray(m.sb) && m.sb.length) {
                for (let i = 0; i < m.sb.length; i++) termModel.insert(termSb + i, { h: m.sb[i] });
                termSb += m.sb.length;
                if (termSb > termSbMax) { const k = termSb - termSbMax; termModel.remove(0, k); termSb -= k; termSel = null; }
                else if (termSel) termSel = null;
            }
            if (m.l) for (const k in m.l) { const i = termSb + Number(k); if (i < termModel.count) termModel.setProperty(i, "h", m.l[k]); }
            termCx = m.cx; termCy = m.cy; termCv = m.cv; termAlt = m.alt;
            if (typeof m.title === "string") termTitle = m.title;
        }
        else if (m.t === "size") {
            const want = termSb + m.r;
            if (termModel.count > want) termModel.remove(want, termModel.count - want);
            while (termModel.count < want) termModel.append({ h: "" });
            termRows = m.r; termSel = null;
        }
        else if (m.t === "exit") termCode = m.code;
    }
    // dòng HTML -> chữ thường (để chọn / sao chép)
    function termPlain(h: string): string {
        return h.replace(/<[^>]*>/g, "").replace(/&nbsp;/g, " ").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
    }
    function termSelText(): string {
        const s = termSel; if (!s) return "";
        let a = s.a, b = s.b;
        if (b.r < a.r || (b.r === a.r && b.c < a.c)) { const t = a; a = b; b = t; }
        const out = [];
        for (let r = a.r; r <= b.r && r < termModel.count; r++) {
            const p = termPlain(termModel.get(r).h);
            out.push((r === b.r ? p.slice(r === a.r ? a.c : 0, b.c) : p.slice(r === a.r ? a.c : 0)).replace(/\s+$/, ""));
        }
        return out.join("\n");
    }
    function termAllText(): string {
        const out = [];
        for (let r = 0; r < termModel.count; r++) out.push(termPlain(termModel.get(r).h).replace(/\s+$/, ""));
        return out.join("\n").replace(/\n+$/, "") + "\n";
    }
    function termCopy() {
        const t = termSel ? termSelText() : "";
        if (t !== "") copyText(t, tr("Đã sao chép vùng chọn", "Selection copied"), true);
        else if (termModel.count > 0) copyText(termAllText(), tr("Đã sao chép toàn bộ nội dung terminal", "Copied the whole terminal"), true);
    }
    // phím -> byte gửi cho pty. Trả true nếu đã xử lý (TextInput ẩn không chèn chữ)
    function termKey(e): bool {
        const ctrl = (e.modifiers & Qt.ControlModifier) !== 0, shift = (e.modifiers & Qt.ShiftModifier) !== 0, alt = (e.modifiers & Qt.AltModifier) !== 0;
        const mods = (shift ? 1 : 0) | (alt ? 2 : 0) | (ctrl ? 4 : 0);
        if (ctrl && shift && e.key === Qt.Key_C) { termCopy(); return true; }
        if (ctrl && shift && e.key === Qt.Key_V) { termPaste(); return true; }
        if (shift && (e.key === Qt.Key_PageUp || e.key === Qt.Key_PageDown)) { termScrollBy(e.key === Qt.Key_PageUp ? -termRows + 1 : termRows - 1); return true; }
        if (termState === "exited") { if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) termStart(); return true; }
        if (termState !== "run") return true;
        const named = ({ [Qt.Key_Up]: "up", [Qt.Key_Down]: "down", [Qt.Key_Left]: "left", [Qt.Key_Right]: "right", [Qt.Key_Home]: "home", [Qt.Key_End]: "end",
            [Qt.Key_PageUp]: "pgup", [Qt.Key_PageDown]: "pgdn", [Qt.Key_Insert]: "ins", [Qt.Key_Delete]: "del", [Qt.Key_Backtab]: "backtab",
            [Qt.Key_F1]: "f1", [Qt.Key_F2]: "f2", [Qt.Key_F3]: "f3", [Qt.Key_F4]: "f4", [Qt.Key_F5]: "f5", [Qt.Key_F6]: "f6",
            [Qt.Key_F7]: "f7", [Qt.Key_F8]: "f8", [Qt.Key_F9]: "f9", [Qt.Key_F10]: "f10", [Qt.Key_F11]: "f11", [Qt.Key_F12]: "f12" })[e.key];
        if (named) { termWrite({ t: "key", k: named, m: mods }); termFollow = true; return true; }
        const pre = alt ? "\x1b" : "";
        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { termText(pre + "\r"); return true; }
        if (e.key === Qt.Key_Backspace) { termText(pre + (ctrl ? "\x08" : "\x7f")); return true; }
        if (e.key === Qt.Key_Tab) { termText(pre + "\t"); return true; }
        if (e.key === Qt.Key_Escape) { termText("\x1b"); return true; }
        if (ctrl) {
            if (e.key >= Qt.Key_A && e.key <= Qt.Key_Z) { termText(pre + String.fromCharCode(e.key - Qt.Key_A + 1)); return true; }
            const c = ({ [Qt.Key_Space]: "\x00", [Qt.Key_At]: "\x00", [Qt.Key_BracketLeft]: "\x1b", [Qt.Key_Backslash]: "\x1c", [Qt.Key_BracketRight]: "\x1d",
                [Qt.Key_AsciiCircum]: "\x1e", [Qt.Key_Underscore]: "\x1f", [Qt.Key_Slash]: "\x1f", [Qt.Key_2]: "\x00", [Qt.Key_6]: "\x1e", [Qt.Key_Minus]: "\x1f" })[e.key];
            if (c !== undefined) { termText(pre + c); return true; }
            return true;    // Ctrl + phím khác: không chèn chữ
        }
        if (alt && e.text !== "") { termText("\x1b" + e.text); return true; }
        return false;       // chữ thường: để TextInput nhận (gõ tiếng Việt qua IME vẫn được)
    }
    function termPaste() {
        termPasteBuf.text = ""; termPasteBuf.paste();
        const t = termPasteBuf.text; termPasteBuf.text = "";
        if (t !== "" && termState === "run") { termWrite({ t: "paste", d: t }); termFollow = true; }
    }
    function termScrollBy(n: int) { termPage.scrollBy(n); }
    Process {
        id: termProc
        stdinEnabled: true
        stdout: SplitParser { onRead: l => app.termLine(l) }
        stderr: SplitParser { onRead: l => { const s = l.trim(); if (s) app.termErr = s; } }
        onExited: code => {
            if (app.termStopping) { app.termStopping = false; return; }
            app.termState = "exited"; if (code !== 0 && app.termErr === "") app.termCode = code;
        }
    }

    // ------------------------------------------------------------------ dữ liệu tuỳ chọn (chỉ hiện khi collector có gửi)
    readonly property var dstats: st?.dstats ?? ({})           // { tên container: { cpu, mem, mem_pct } }
    readonly property bool hasDstats: Object.keys(dstats).length > 0
    readonly property var updates: st?.updates ?? null         // { count, list, mgr, ts }
    readonly property var certs: Array.isArray(st?.certs) ? st.certs : []
    property var histLong: []           // lịch sử 24 h: [{ ts, cpu, mem, rx, tx, load }], 1 điểm/phút
    property bool histReq: false        // đã hỏi "histlong" với tiến trình collector hiện tại
    property var timers: null           // { systemd, systemd_text, cron, crond, user }
    property bool timersOff: false      // collector không hỗ trợ lệnh timers
    function addHistLong(p) {
        if (!histReq && proc.running) { histReq = true; proc.write("histlong\n"); }   // điểm đầu tiên: collector đã có lệnh histlong
        const last = histLong.length ? histLong[histLong.length - 1] : null;
        if (!last || p.ts > last.ts) histLong = histLong.concat([p]).slice(-1440);
    }
    function mergeHistLong(pts) {
        const ok = pts.filter(p => p && typeof p.ts === "number"), first = ok.length ? ok[0].ts : Infinity;
        histLong = histLong.filter(p => p.ts < first).concat(ok).slice(-1440);
    }
    property real timersAt: 0           // ms: lần gửi "timers" cuối (quay lại tổng quan không hỏi lại nếu chưa quá ~5 phút)
    function pollTimers() {
        if (timersOff || conn !== "ok" || !proc.running || Date.now() - timersAt < 290000) return;   // chừa 10 s cho lệch nhịp Timer 5 phút
        timersAt = Date.now(); proc.write("timers\n");
    }
    Timer { interval: 300000; repeat: true; triggeredOnStart: true; running: app.page === "overview" && app.conn === "ok" && !app.timersOff && !app.winHidden; onTriggered: app.pollTimers() }
    function agoText(s: real): string {
        s = Math.max(0, Math.round(s));
        return s === 0 ? tr("bây giờ", "now") : s < 60 ? s + "s " + tr("trước", "ago") : s < 3600 ? Math.round(s / 60) + tr(" phút trước", " min ago")
            : Math.floor(s / 3600) + "h" + (Math.round(s % 3600 / 60) ? " " + Math.round(s % 3600 / 60) + "m" : "") + " " + tr("trước", "ago");
    }
    // tên miền của chứng chỉ: /etc/letsencrypt/live/<domain>/fullchain.pem → <domain>, còn lại: tên file
    function certName(p: string): string { const a = String(p).split("/"), i = a.indexOf("live"); return i >= 0 && a[i + 1] ? a[i + 1] : a.pop().replace(/\.(pem|crt|cer)$/, ""); }

    // ------------------------------------------------------------------ cảnh báo ngưỡng → notify-send (không có thì toast)
    property bool hasNotify: false
    Process { running: true; command: ["sh", "-c", "command -v notify-send >/dev/null 2>&1"]; onExited: code => app.hasNotify = code === 0 }
    property var alertAt: ({})          // "máy|loại|đối tượng" -> ms lần báo cuối (cooldown 10 phút)
    property var alertSvc: null         // { unit: active } của dòng services trước (null: chưa có mốc)
    property var alertDock: null        // { rt:name: state } của dòng docker trước
    property int cpuHigh: 0             // số mẫu CPU >= 90% liên tiếp
    property var alertLvl: ({})         // "cpu" | "mem" | "disk|<mp>" -> đang ở trên ngưỡng (undefined: chưa có mốc)
    property int statSeq: 0             // số dòng stat từ lúc tiến trình collector hiện tại chạy
    property var actAt: ({})            // "máy|unit/container/pid" -> ms lần người dùng thao tác cuối
    function hostKey(): string { return hostKeyOf(curHost); }
    function hostKeyOf(h): string { return hostName(h) + "@" + h.host + ":" + (h.port ?? 22); }
    // ---- trang "Các máy": chỉ dùng state đã có. Máy đang xem: st hiện tại; máy khác: ảnh chụp số liệu lần cuối (không mở kết nối mới)
    property var hostSnaps: ({})        // hostKeyOf(h) -> { at, cpu, mem, disk, dmp, failed, ctn }
    function diskWorst(ds): var {
        let p = 0, mp = "";
        for (const d of ds ?? []) { const v = d.total > 0 ? 100 * (d.used ?? 0) / d.total : 0; if (mp === "" || v > p) { p = v; mp = String(d.mp ?? ""); } }
        return { pct: p, mp: mp };
    }
    function statSnap(s): var {
        const dw = diskWorst(s.disks), mt = s.mem?.total ?? 0;
        return { cpu: s.cpu ?? 0, mem: mt > 0 ? 100 * (s.mem.used ?? 0) / mt : 0, disk: dw.pct, dmp: dw.mp,
            failed: (s.services ?? []).filter(x => x.active === "failed").length, ctn: (s.docker ?? []).length };
    }
    function snapCur() {
        if (st !== null) hostSnaps = Object.assign({}, hostSnaps, { [hostKey()]: Object.assign(statSnap(st), { at: lastRecv }) });
    }
    function fleetInfo(i: int): var {
        const h = hosts[i], live = i === cur && st !== null;
        const s = live ? Object.assign(statSnap(st), { at: dataAt }) : (hostSnaps[hostKeyOf(h)] ?? null);
        let text = "", color = muted;
        if (live) {
            text = stale ? (conn === "connecting" ? tr("Đang kết nối", "Connecting") : "Offline") : "Online";
            color = stale ? (conn === "connecting" ? warn : danger) : good;
        } else if (i === cur) {
            text = conn === "error" ? "Offline" : tr("Đang kết nối", "Connecting");
            color = conn === "error" ? danger : warn;
        } else if (s !== null) {
            text = tr("Không kết nối · ", "Not connected · ") + Qt.formatTime(new Date(s.at), "HH:mm");
        } else {
            text = tr("Chưa kết nối", "Not connected");
        }
        return { has: s !== null, text: text, color: color, cpu: s?.cpu ?? 0, mem: s?.mem ?? 0, disk: s?.disk ?? 0, dmp: s?.dmp ?? "", failed: s?.failed ?? 0, ctn: s?.ctn ?? 0 };
    }
    // vừa thao tác (còn pending hoặc trong 60 s): service failed / container dừng là do người dùng, không cảnh báo
    function userActed(key: string): bool { return pending[key] !== undefined || Date.now() - (actAt[hostKey() + "|" + key] ?? 0) < 60000; }
    function resetLevels() { alertLvl = ({}); cpuHigh = 0; }
    function resetAlerts() { alertSvc = null; alertDock = null; resetLevels(); }
    // báo khi VƯỢT ngưỡng 90 (mẫu trước < 90); mẫu đầu chỉ làm mốc; chỉ báo lại khi đã xuống dưới 85
    function crossed(key: string, high: bool, p: real): bool {
        const was = alertLvl[key];
        if (was === undefined) { alertLvl[key] = high; return false; }
        if (!was && high) { alertLvl[key] = true; return true; }
        if (was && p < 85) alertLvl[key] = false;
        return false;
    }
    // server thông báo của shell render StyledText (+ link): escape & trước rồi tới < >
    function notifyEsc(s: string): string { return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;"); }
    function alert(kind: string, obj: string, urgency: string, title: string, body: string) {
        const k = hostKey() + "|" + kind + "|" + obj, t = Date.now();
        if (t - (alertAt[k] ?? 0) < 600000) return;
        alertAt[k] = t;
        const ttl = hostName(curHost) + ": " + title;
        if (hasNotify) Quickshell.execDetached(["notify-send", "-a", "Quantum VPS", "-u", urgency, "-h", "string:x-dunst-stack-tag:quantum-vps|" + k, "--", notifyEsc(ttl), notifyEsc(body)]);
        else toast(ttl + " · " + body, urgency === "critical");
    }
    function checkAlerts(m) {
        // 2 mẫu đầu sau khi kết nối có thể là dữ liệu cũ / đang khởi động: bỏ qua ngưỡng (service / container vẫn cập nhật mốc)
        const fresh = statSeq > 2;
        if (fresh && typeof m.cpu === "number") {
            if (alertLvl.cpu === undefined) alertLvl.cpu = m.cpu >= 90;     // mốc
            else if (!alertLvl.cpu) {
                cpuHigh = m.cpu >= 90 ? cpuHigh + 1 : 0;
                if (cpuHigh >= 3) { alertLvl.cpu = true; alert("cpu", "", "normal", tr("CPU cao", "High CPU"), "CPU " + m.cpu.toFixed(0) + tr("% (3 mẫu liên tiếp ≥ 90%)", "% (3 samples in a row ≥ 90%)")); }
            } else if (m.cpu < 85) { alertLvl.cpu = false; cpuHigh = 0; }
        }
        const mt = m.mem?.total ?? 0, mp = mt > 0 ? 100 * (m.mem.used ?? 0) / mt : 0;
        if (fresh && mt > 0 && crossed("mem", mp >= 90, mp)) alert("mem", "", "normal", tr("RAM gần đầy", "RAM almost full"), "RAM " + mp.toFixed(0) + "% · " + bytes(m.mem.used ?? 0) + " / " + bytes(mt));
        if (fresh && Array.isArray(m.disks)) for (const d of m.disks) {
            if (!(d?.total > 0)) continue;
            const p = 100 * d.used / d.total;
            if (crossed("disk|" + d.mp, p >= 90, p)) alert("disk", String(d.mp), "critical", tr("Ổ đĩa gần đầy", "Disk almost full"), d.mp + " · " + p.toFixed(0) + "% · " + bytes(d.used) + " / " + bytes(d.total));
        }
        if (Array.isArray(m.services)) {
            const cur = {};
            for (const s of m.services) {
                cur[s.unit] = s.active;
                const pv = alertSvc?.[s.unit];
                if (pv !== undefined && pv !== "failed" && s.active === "failed" && !userActed(s.unit))
                    alert("svc", s.unit, "critical", tr("Service lỗi", "Service failed"), s.unit + tr(" chuyển sang failed", " entered the failed state") + (s.desc ? " · " + s.desc : ""));
            }
            alertSvc = cur;
        }
        if (Array.isArray(m.docker)) {
            const cur = {};
            for (const c of m.docker) {
                const k = c.rt + ":" + c.name, pv = alertDock?.[k];
                cur[k] = c.state;
                if (pv === "running" && (c.state === "exited" || c.state === "dead") && !userActed(c.name))
                    alert("ct", k, c.state === "dead" ? "critical" : "normal", tr("Container đã dừng", "Container stopped"), c.name + " (" + c.rt + ") · " + c.state + (c.status ? " · " + c.status : ""));
            }
            alertDock = cur;
        }
    }

    // ------------------------------------------------------------------ âm thanh & sự kiện đăng nhập / ban (collector: {"t":"ev"})
    // Sự kiện đến từ máy đang kết nối (collector đọc journal sshd / fail2ban). Âm thanh phát ở máy này bằng pw-play;
    // bộ âm và âm lượng lấy từ cài đặt âm thanh của Quantum. Cài đặt lưu ở ~/.config/quantum/vps-alerts.json.
    readonly property var evDefs: [
        { id: "connect", on: true, sound: "startup", icon: "cable", title: tr("Vào VPS", "Connected to VPS"),
          sub: tr("Dashboard vừa kết nối được tới máy (không tính khi tự nối lại)", "The dashboard just connected to the machine (not on automatic reconnects)") },
        { id: "login_ok", on: true, sound: "alarm", icon: "login", title: tr("Đăng nhập thành công từ IP lạ", "Successful login from an unknown IP"),
          sub: tr("Đăng nhập bằng mật khẩu thành công từ IP không nằm trong ignoreip của fail2ban (đăng nhập bằng key không báo)", "A successful password login from an IP that is not in fail2ban's ignoreip (key logins are not reported)") },
        { id: "allowed", on: true, sound: "toggle-on", icon: "verified_user", title: tr("Đăng nhập từ IP cho phép", "Login from an allowed IP"),
          sub: tr("Đăng nhập thành công từ IP trong ignoreip của fail2ban (thay cho âm trên)", "Successful login from an IP in fail2ban's ignoreip (replaces the sound above)") },
        { id: "login_fail", on: true, sound: "error", icon: "gpp_bad", title: tr("Đăng nhập thất bại", "Failed login"),
          sub: tr("Sai mật khẩu / key, hoặc user không tồn tại", "Wrong password or key, or unknown user") },
        { id: "ban", on: true, sound: "warning", icon: "block", title: tr("IP bị ban", "IP banned"),
          sub: tr("fail2ban vừa chặn một IP", "fail2ban just banned an IP") },
        { id: "unban", on: false, sound: "recovered", icon: "lock_open", title: tr("Gỡ ban IP", "IP unbanned"),
          sub: tr("fail2ban vừa gỡ chặn một IP", "fail2ban just unbanned an IP") }
    ]
    readonly property var evSoundNames: ["startup", "unlock", "toggle-on", "toggle-off", "notification", "warning", "error", "error-service", "error-network", "recovered", "click", "lock", "volume", "screenshot", "alarm"]
    readonly property var evPacks: ["quantum", "cristal", "zen", "espacial", "minimo", "burbujas", "piano", "synthwave"]
    readonly property string evPack: evPacks.includes(settings.sounds?.pack) ? settings.sounds.pack : "quantum"
    readonly property string alertsPath: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/vps-alerts.json"
    function evPrefsDefault(): var {
        const ev = {};
        for (const d of evDefs) ev[d.id] = { on: d.on, sound: d.sound };
        return { enabled: true, notify: true, events: ev };
    }
    function evPrefsMerge(p: var): var {
        const base = evPrefsDefault(), src = p?.events ?? {};
        for (const k in base.events) {
            const x = src[k];
            if (!x || typeof x !== "object") continue;
            if (typeof x.on === "boolean") base.events[k].on = x.on;
            if (evSoundNames.includes(x.sound)) base.events[k].sound = x.sound;
        }
        if (typeof p?.enabled === "boolean") base.enabled = p.enabled;
        if (typeof p?.notify === "boolean") base.notify = p.notify;
        return base;
    }
    property var alertPrefs: evPrefsDefault()
    FileView {
        id: alertFile
        path: app.alertsPath
        watchChanges: true; printErrors: false
        onFileChanged: reload()
        onLoaded: { try { app.alertPrefs = app.evPrefsMerge(JSON.parse(text())); } catch (e) { app.alertPrefs = app.evPrefsDefault(); } }
        onLoadFailed: app.alertPrefs = app.evPrefsDefault()
    }
    // k = "" : cài đặt chung (enabled | notify); ngược lại: field (on | sound) của một sự kiện
    function evPrefSet(k: string, field: string, v): void {
        const p = JSON.parse(JSON.stringify(alertPrefs));
        if (k === "") p[field] = v;
        else if (p.events[k]) p.events[k][field] = v;
        else return;
        alertPrefs = p;
        Quickshell.execDetached(["mkdir", "-p", "--", alertsPath.replace(/\/[^\/]*$/, "")]);
        alertFile.setText(JSON.stringify(p, null, 2) + "\n");
    }
    function evCycle(k: string): void {
        const i = evSoundNames.indexOf(alertPrefs.events[k]?.sound ?? "");
        const nx = evSoundNames[(i + 1) % evSoundNames.length];
        evPrefSet(k, "sound", nx);
        evPlay(nx);
    }
    function evSoundFile(name: string): string { return dir + "/../../assets/sounds/" + (evPack === "quantum" ? "" : evPack + "/") + name + ".oga"; }
    function evPlay(name: string): void {
        if (!evSoundNames.includes(name)) return;
        Quickshell.execDetached(["pw-play", "--volume", String(Math.max(0, Math.min(1, settings.sounds?.volume ?? 0.6))), evSoundFile(name)]);
    }
    property var evLast: ({})
    function evSound(name: string): void {
        if (!alertPrefs.enabled) return;
        const now = Date.now();
        if (now - (evLast[name] ?? 0) < 1500) return;       // sshd đoán mật khẩu liên tục: mỗi âm chỉ kêu tối đa một lần mỗi 1.5 s
        evLast[name] = now;
        evPlay(name);
    }
    property var evLog: []              // mới nhất trước, tối đa 200: { at (ms), host, k, ip, user, method, jail }
    property var evSrc: ({})            // nguồn log của kết nối hiện tại: { journal | f2blog: { ok, err } }
    property bool evAnnounce: true      // kết nối này do người dùng mở (đổi máy, làm mới): báo "Vào VPS" một lần
    function evTitle(k: string): string { return evDefs.find(d => d.id === k)?.title ?? k; }
    function evTone(k: string): string { return k === "login_fail" ? "warn" : k === "ban" ? "bad" : k === "allowed" ? "busy" : k === "unban" ? "muted" : "good"; }
    function evBody(k: string, o: var): string {
        if (k === "connect") return tr("Đã kết nối tới máy này", "Connected to this machine");
        if (k === "ban" || k === "unban") return (o.ip ?? "") + " · jail " + (o.jail ?? "");
        return (o.user ?? "") + " ← " + (o.ip ?? "") + (o.method ? " (" + o.method + ")" : "");
    }
    function evFire(k: string, o: var): void {
        evLog = [Object.assign({ at: Date.now(), host: hostName(curHost), k: k }, o)].concat(evLog).slice(0, 200);
        const ev = alertPrefs.events[k];
        if (!ev || !ev.on) return;
        evSound(ev.sound);
        if (k !== "connect" && alertPrefs.notify && hasNotify)
            Quickshell.execDetached(["notify-send", "-a", "Quantum VPS", "-u", k === "login_fail" || k === "ban" || k === "login_ok" ? "critical" : "normal",
                "-h", "string:x-dunst-stack-tag:quantum-vps-ev|" + k, "--", notifyEsc(hostName(curHost) + ": " + evTitle(k)), notifyEsc(evBody(k, o))]);
    }
    // sự kiện từ collector: login_ok từ IP cho phép dùng mục "allowed" (âm riêng), còn lại giữ nguyên tên
    function onSecEvent(m: var): void {
        // login_ok từ IP lạ chỉ cảnh báo khi đăng nhập bằng password; publickey từ IP lạ bỏ qua
        if (m.k === "login_ok" && m.allowed !== true && String(m.method ?? "") !== "password") return;
        const k = m.k === "login_ok" ? (m.allowed === true ? "allowed" : "login_ok") : String(m.k);
        if (!["login_ok", "allowed", "login_fail", "ban", "unban"].includes(k)) return;
        evFire(k, { ip: String(m.ip ?? ""), user: String(m.user ?? ""), method: String(m.method ?? ""), jail: String(m.jail ?? "") });
    }
    function evSrcGot(m: var): void { const s = Object.assign({}, evSrc); s[String(m.src)] = { ok: m.ok === true, err: String(m.err ?? "") }; evSrc = s; }
    function onConnectedNow(): void {
        if (!evAnnounce) return;
        evAnnounce = false;
        if (curHost.host !== "local") evFire("connect", {});
    }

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
    // màu theo ngưỡng riêng (vd nhiệt độ °C: cam từ w, đỏ từ d); dưới w là xanh
    function levelAt(v: real, w: real, d: real): color { return v >= d ? danger : v >= w ? warn : good; }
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
        const r = dockAll.filter(c => (tab === "all" || c.rt === tab) && (dockState === "all" || (dockState === "running") === (c.state === "running")) && (!q || c.name.toLowerCase().includes(q) || c.image.toLowerCase().includes(q) || (c.networks ?? []).some(n => n.toLowerCase().includes(q))));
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
    readonly property string pageTitle: ({ overview: tr("Tổng quan", "Overview"), fleet: tr("Các máy", "All machines"), services: tr("Service hệ thống", "System services"), docker: tr("Service container", "Container services"), procs: tr("Tiến trình", "Processes"),
        ports: tr("Cổng đang mở", "Listening ports"), sessions: tr("Phiên SSH", "SSH sessions"), ufw: "UFW Firewall", f2b: "Fail2ban", nginx: "Nginx", alerts: tr("Âm thanh & sự kiện", "Sounds & events"), terminal: "Terminal" })[page]

    IpcHandler {
        target: "vps"
        function page(p: string): void { app.page = p; }
        function search(q: string): void { app.typed = q; }
        function tab(t: string): void { app.tab = t; }
        function host(i: int): void { app.cur = i; }
        function state(): string { return "conn=" + app.conn + " elapsed=" + app.elapsed + " attempt=" + app.attempt + " st=" + (app.st ? "yes" : "no") + " stale=" + app.stale + " err=" + app.errKind + " interval=" + app.sentInterval + " hidden=" + app.winHidden + " cfgBroken=" + app.cfgBroken + " hosts=" + app.hosts.length + "/" + app.cfgSkipped.length + " cur=" + app.cur + " " + " pending=" + JSON.stringify(app.pending) + " logLoading=" + app.logLoading + " sec=" + Object.keys(app.sec).join(",") + " cfg=" + (app.cfgData ? ((app.cfgData.cat ?? "").split("\n").length + "L/" + (app.cfgData.groups ?? []).length + "G/" + (app.cfgData.files ?? []).length + "F/tabs:" + Object.keys(app.cfgData.tabs ?? {}).join("+") + (app.cfgData.err ? "/ERR:" + app.cfgData.err : "")) : "-") + " kind=" + app.cfgKind + " cfgfile=" + (app.cfgFileData ? (app.cfgFileData.text.length + (app.cfgFileData.error ? "E:" + app.cfgFileData.error : "")) : "-") + " log=" + app.logParsed.length + "/" + JSON.stringify(app.logCounts) + " tools=" + Object.keys(app.tools).filter(k => app.tools[k]).join(",")
            + " hl=" + app.histLong.length + " timers=" + (app.timers ? "yes" : app.timersOff ? "off" : "no") + " notify=" + app.hasNotify + " upd=" + (app.updates?.count ?? "-")
            + " certs=" + app.certs.length + " dstats=" + Object.keys(app.dstats).length + " esc=" + app.escTarget; }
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

        Shortcut { sequence: "Ctrl+B"; onActivated: app.sideOpen = !app.sideOpen }
        Shortcut { sequence: "Ctrl+F"; onActivated: app.focusSearch() }
        Shortcut { sequence: "Ctrl+R"; onActivated: if (!app.editing()) app.retryNow() }     // nối lại nhanh, giữ dữ liệu (nút Làm mới mới xoá sạch)
        Shortcut { sequence: "Ctrl+1"; onActivated: app.hotHost(0) }
        Shortcut { sequence: "Ctrl+2"; onActivated: app.hotHost(1) }
        Shortcut { sequence: "Ctrl+3"; onActivated: app.hotHost(2) }
        Shortcut { sequence: "Ctrl+4"; onActivated: app.hotHost(3) }
        Shortcut { sequence: "Ctrl+5"; onActivated: app.hotHost(4) }
        Shortcut { sequence: "Ctrl+6"; onActivated: app.hotHost(5) }
        Shortcut { sequence: "Ctrl+7"; onActivated: app.hotHost(6) }
        Shortcut { sequence: "Ctrl+8"; onActivated: app.hotHost(7) }
        Shortcut { sequence: "Ctrl+9"; onActivated: app.hotHost(8) }
        // Esc đóng lớp trên cùng; chỉ bật khi có gì để đóng (không thì Esc về ô đang focus như cũ). Shortcut được ưu tiên
        // hơn Keys.onEscapePressed của Field / ô tìm kiếm nên escTop() làm luôn việc của chúng (đóng form thêm máy, xoá ô tìm).
        Shortcut { sequence: "Esc"; enabled: app.escTarget !== ""; onActivated: app.escTop() }

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // ====================================================== thanh bên
            Rectangle {
                Layout.fillHeight: true
                implicitWidth: app.sideOpen ? 236 : 0
                visible: implicitWidth > 0
                clip: true
                color: app.side
                Behavior on implicitWidth { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: app.line }
                ColumnLayout {
                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 236; anchors.margins: 0; spacing: 0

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
                        NavItem { icon: "dns"; label: app.tr("Các máy", "All machines"); active: app.page === "fleet"; onClicked: app.page = "fleet" }
                        Item { implicitHeight: 6 }
                        Txt { text: "SERVICES"; size: 10; bold: true; color: app.muted; Layout.leftMargin: 8; Layout.bottomMargin: 6 }
                        NavItem { icon: "settings_suggest"; label: app.tr("Service hệ thống", "System services"); active: app.page === "services"; badge: app.failedCount > 0 ? String(app.failedCount) : ""; onClicked: app.page = "services" }
                        NavItem { icon: "deployed_code"; label: app.tr("Service container", "Container services"); active: app.page === "docker"; badge: app.dockAll.length > 0 ? String(app.dockAll.length) : ""; badgeColor: app.muted; onClicked: app.page = "docker" }
                        NavItem { icon: "memory"; label: app.tr("Tiến trình", "Processes"); active: app.page === "procs"; onClicked: app.page = "procs" }
                        NavItem { icon: "terminal"; label: "Terminal"; active: app.page === "terminal"; badge: app.termState === "run" ? "●" : ""; badgeColor: app.good; onClicked: app.page = "terminal" }

                        Item { implicitHeight: 6 }
                        Txt { text: "SECURITY & WEB"; size: 10; bold: true; color: app.muted; Layout.leftMargin: 8; Layout.bottomMargin: 6 }
                        NavItem { icon: "group"; label: app.tr("Phiên SSH", "SSH sessions"); active: app.page === "sessions"; onClicked: app.page = "sessions" }
                        NavItem { icon: "lan"; label: app.tr("Cổng đang mở", "Open ports"); active: app.page === "ports"; onClicked: app.page = "ports" }
                        NavItem { icon: "local_fire_department"; label: "Firewall (ufw)"; visible: !!app.tools.ufw; active: app.page === "ufw"; onClicked: app.page = "ufw" }
                        NavItem { icon: "shield"; label: "Fail2ban"; visible: !!app.tools.fail2ban; active: app.page === "f2b"; onClicked: app.page = "f2b" }
                        NavItem { icon: "language"; label: "Nginx"; visible: !!app.tools.nginx; active: app.page === "nginx"; onClicked: app.page = "nginx" }
                        NavItem { icon: "notifications_active"; label: app.tr("Âm thanh & sự kiện", "Sounds & events"); active: app.page === "alerts"; onClicked: app.page = "alerts" }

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
                        // nút cửa sổ: khi thanh bên ẩn thì hiện ở đây
                        WinButtons { visible: !app.sideOpen; Layout.alignment: Qt.AlignVCenter; Layout.rightMargin: 6 }
                        // nút ẩn/hiện thanh bên
                        Rectangle {
                            implicitWidth: 32; implicitHeight: 32; radius: 8
                            color: sbm.containsMouse ? app.cardHover : "transparent"
                            Sym { anchors.centerIn: parent; text: app.sideOpen ? "left_panel_close" : "left_panel_open"; size: 18; color: app.muted }
                            MouseArea { id: sbm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: app.sideOpen = !app.sideOpen }
                        }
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
                                TipArea { id: mtm; anchors.fill: parent; tip: mt.modelData.host + (mt.index < 9 ? "  ·  Ctrl+" + (mt.index + 1) : ""); onClicked: app.cur = mt.index }
                                Row {
                                    id: mtr; anchors.centerIn: parent; spacing: 8
                                    Sym { text: mt.index === 0 ? "computer" : "dns"; size: 16; color: mt.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                    Txt { text: app.hostName(mt.modelData); size: 13; bold: mt.on; color: mt.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
                                    Rectangle { visible: mt.on; width: 7; height: 7; radius: 4; anchors.verticalCenter: parent.verticalCenter
                                        color: app.conn === "ok" ? app.good : app.conn === "error" ? app.danger : app.warn }
                                    Sym { visible: mt.index > 0 && mtm.containsMouse; text: "close"; size: 14; color: app.muted; anchors.verticalCenter: parent.verticalCenter
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.askRemoveHost(mt.index) } }
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Btn { icon: "cable"; tip: app.tr("Thêm VPS mới qua SSH (user@host)", "Add a new VPS over SSH (user@host)"); text: app.tr("Kết nối máy", "Connect machine"); onClicked: app.addOpen = !app.addOpen }
                        Btn { primary: true; icon: "refresh"; tip: app.tr("Kết nối lại và tải lại dữ liệu (Ctrl+R: nối lại nhanh, giữ dữ liệu đang hiện)", "Reconnect and reload data (Ctrl+R: quick reconnect, keeps the current data)"); text: app.tr("Làm mới", "Refresh"); onClicked: app.reconnect() }
                    }
                }

                // ---- vùng trang
                Item {
                    id: pageArea
                    Layout.fillWidth: true; Layout.fillHeight: true

                    // trạng thái kết nối (chưa có dữ liệu): loading (tối đa 30 s) → lỗi + gợi ý, vẫn tự thử lại
                    ColumnLayout {
                        anchors.centerIn: parent; spacing: 12
                        visible: app.st === null && app.page !== "fleet" && app.page !== "terminal"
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
                            Sym { anchors.centerIn: parent; visible: app.conn === "error"; size: 46; color: app.danger
                                text: ({ auth: "key_off", hostkey: "gpp_bad", pass: "key", net: "cloud_off" })[app.errKind] ?? "cloud_off" }
                        }
                        Txt { Layout.alignment: Qt.AlignHCenter; size: 16; bold: true
                            text: app.conn === "error" ? app.errTitle : app.tr("Đang kết nối tới ", "Connecting to ") + app.hostName(app.curHost) + "…" }
                        Txt { Layout.alignment: Qt.AlignHCenter; size: 12; color: app.muted
                            text: app.conn === "error"
                                ? (app.errFatal ? app.tr("Đã dừng tự thử lại: xử lý lỗi bên dưới rồi bấm Thử lại", "Auto-retry stopped: fix the problem below, then press Retry")
                                    : app.tr("Không phản hồi sau ", "No response after ") + app.connectTimeout + "s" + (app.retryLabel !== "" ? "  ·  " + app.retryLabel : ""))
                                : app.elapsed + "s / " + app.connectTimeout + "s" + (app.attempt > 0 ? "  ·  " + app.tr("thử lại lần ", "retry ") + app.attempt : "") }
                        Bar { visible: app.conn === "connecting"; Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 220; pct: Math.min(100, 100 * app.elapsed / app.connectTimeout)
                            implicitHeight: 4 }
                        Txt { Layout.alignment: Qt.AlignHCenter; visible: app.errText !== ""; text: app.errText; textFormat: Text.PlainText; size: 11; color: app.muted
                            Layout.maximumWidth: 520; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter }
                        Txt { Layout.alignment: Qt.AlignHCenter; visible: app.errHint !== ""; text: app.errHint; textFormat: Text.PlainText; size: 12
                            Layout.maximumWidth: 520; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter }
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter; visible: app.errCmd !== ""; implicitWidth: Math.min(520, errCmdTxt.implicitWidth + 24); implicitHeight: 32
                            radius: 8; color: app.card; border.width: 1; border.color: app.line
                            STxt { id: errCmdTxt; anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; verticalAlignment: TextInput.AlignVCenter
                                text: app.errCmd; size: 12; font.family: "monospace" }
                        }
                        Row {
                            Layout.alignment: Qt.AlignHCenter; spacing: 8
                            Btn { visible: app.conn === "error" || app.attempt > 0; icon: "refresh"; text: app.tr("Thử lại ngay", "Retry now"); onClicked: app.retryNow() }
                            Btn { visible: app.errCmd !== ""; icon: "content_copy"; text: app.tr("Sao chép lệnh", "Copy command"); onClicked: app.copyText(app.errCmd, app.tr("Đã sao chép", "Copied"), false) }
                        }
                    }

                    // dữ liệu cũ (mất kết nối / lâu không có dòng mới): vùng trang mờ đi + badge giờ của dữ liệu
                    Rectangle {
                        visible: app.stale && app.page !== "fleet" && app.page !== "terminal"; z: 25
                        anchors.top: parent.top; anchors.horizontalCenter: parent.horizontalCenter; anchors.topMargin: 10
                        implicitWidth: offRow.implicitWidth + 24; implicitHeight: 30; radius: 15
                        color: app.dark ? "#2e2e31" : "#1d1d1f"; border.width: 1; border.color: app.warn
                        Row {
                            id: offRow; anchors.centerIn: parent; spacing: 8
                            Spin { visible: app.conn !== "ok" && proc.running; size: 15; anchors.verticalCenter: parent.verticalCenter }
                            Sym { visible: !(app.conn !== "ok" && proc.running); text: "cloud_off"; size: 15; color: app.warn; anchors.verticalCenter: parent.verticalCenter }
                            Txt { anchors.verticalCenter: parent.verticalCenter; size: 12; color: "#fff"
                                text: app.tr("Offline · dữ liệu lúc ", "Offline · data from ") + Qt.formatTime(new Date(app.dataAt), "HH:mm")
                                    + (app.conn === "error" ? "  ·  " + app.errTitle : app.retryLabel !== "" ? "  ·  " + app.retryLabel : "") }
                            Txt { visible: app.conn !== "ok"; anchors.verticalCenter: parent.verticalCenter; text: app.tr("Thử lại", "Retry"); size: 12; bold: true; color: app.accent
                                MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: app.retryNow() } }
                        }
                    }

                    // ---------------- Các máy (nhiều máy: bấm một thẻ để đặt máy đang xem)
                    Flickable {
                        anchors.fill: parent; visible: app.page === "fleet"
                        contentHeight: fv.implicitHeight + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: fv
                            x: 24; y: 20; width: parent.width - 48; spacing: 14
                            RowLayout {
                                Layout.fillWidth: true
                                Txt { text: app.tr("Các máy", "All machines"); size: 22; bold: true }
                                Item { Layout.fillWidth: true }
                                Txt { text: app.tr("Bấm một máy để xem chi tiết", "Click a machine to view details"); size: 12; color: app.muted }
                            }
                            GridLayout {
                                Layout.fillWidth: true; columns: width >= 900 ? 3 : 2; columnSpacing: 12; rowSpacing: 12
                                Repeater {
                                    model: app.hosts
                                    delegate: Rectangle {
                                        id: fc
                                        required property var modelData
                                        required property int index
                                        readonly property var fi: app.fleetInfo(index)
                                        readonly property bool on: app.cur === index
                                        Layout.fillWidth: true; implicitHeight: fcol.implicitHeight + 32; radius: 12
                                        color: fhh.hovered ? app.cardHover : app.card
                                        border.width: on ? 2 : 1; border.color: on ? app.accent : app.line
                                        HoverHandler { id: fhh }
                                        ColumnLayout {
                                            id: fcol
                                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
                                            spacing: 10
                                            RowLayout {
                                                Layout.fillWidth: true; spacing: 8
                                                Sym { text: fc.index === 0 ? "computer" : "dns"; size: 18; color: fc.on ? app.accent : app.muted }
                                                Txt { text: app.hostName(fc.modelData); size: 15; bold: true; Layout.fillWidth: true; elide: Text.ElideRight }
                                                Txt { text: fc.fi.text; size: 11; bold: true; color: fc.fi.color }
                                            }
                                            Txt { text: fc.modelData.host === "local" ? app.tr("máy này", "this machine") : fc.modelData.host + ":" + (fc.modelData.port ?? 22)
                                                Layout.fillWidth: true; size: 11; color: app.muted; elide: Text.ElideRight }
                                            ColumnLayout {
                                                visible: fc.fi.has; Layout.fillWidth: true; spacing: 5
                                                RowLayout { Layout.fillWidth: true
                                                    Txt { text: "CPU"; size: 12; color: app.muted; Layout.fillWidth: true }
                                                    Txt { text: fc.fi.cpu.toFixed(0) + "%"; size: 12; bold: true; color: app.level(fc.fi.cpu) } }
                                                Bar { Layout.fillWidth: true; pct: fc.fi.cpu }
                                                RowLayout { Layout.fillWidth: true; Layout.topMargin: 3
                                                    Txt { text: "RAM"; size: 12; color: app.muted; Layout.fillWidth: true }
                                                    Txt { text: fc.fi.mem.toFixed(0) + "%"; size: 12; bold: true; color: app.level(fc.fi.mem) } }
                                                Bar { Layout.fillWidth: true; pct: fc.fi.mem }
                                                RowLayout { Layout.fillWidth: true; Layout.topMargin: 3
                                                    Txt { text: app.tr("Đĩa", "Disk") + (fc.fi.dmp !== "" ? "  ·  " + fc.fi.dmp : ""); size: 12; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
                                                    Txt { text: fc.fi.disk.toFixed(0) + "%"; size: 12; bold: true; color: app.level(fc.fi.disk) } }
                                                Bar { Layout.fillWidth: true; pct: fc.fi.disk }
                                            }
                                            Txt { visible: !fc.fi.has; Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                                                text: app.tr("Chưa có số liệu: mở máy này để tải dữ liệu", "No data yet: open this machine to load its data") }
                                            RowLayout {
                                                visible: fc.fi.has; Layout.fillWidth: true; Layout.topMargin: 2; spacing: 14
                                                Txt { text: app.tr("Service lỗi: ", "Failed services: ") + fc.fi.failed; size: 12; bold: fc.fi.failed > 0; color: fc.fi.failed > 0 ? app.danger : app.muted }
                                                Txt { text: app.tr("Container: ", "Containers: ") + fc.fi.ctn; size: 12; color: app.muted }
                                                Item { Layout.fillWidth: true }
                                            }
                                        }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.cur = fc.index }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- Tổng quan
                    Flickable {
                        anchors.fill: parent; visible: app.st !== null && app.page === "overview"; opacity: app.stale ? 0.5 : 1
                        contentHeight: ov.implicitHeight + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: ov
                            x: 24; y: 20; width: parent.width - 48; spacing: 14
                            RowLayout {
                                Layout.fillWidth: true
                                Txt { text: app.hostName(app.curHost); size: 22; bold: true }
                                // số gói cần cập nhật (chỉ khi collector gửi updates)
                                Rectangle {
                                    visible: app.updates !== null && typeof app.updates.count === "number"; Layout.leftMargin: 6
                                    implicitWidth: updRow.implicitWidth + 16; implicitHeight: 26; radius: 13
                                    readonly property color c: (app.updates?.count ?? 0) > 0 ? app.warn : app.good
                                    color: Qt.rgba(c.r, c.g, c.b, 0.12); border.width: 1; border.color: Qt.rgba(c.r, c.g, c.b, 0.35)
                                    Row { id: updRow; anchors.centerIn: parent; spacing: 5
                                        Sym { text: "system_update"; size: 14; color: parent.parent.c; anchors.verticalCenter: parent.verticalCenter }
                                        Txt { anchors.verticalCenter: parent.verticalCenter; size: 12; color: parent.parent.c
                                            text: (app.updates?.count ?? 0) > 0 ? app.updates.count + app.tr(" gói cần cập nhật", " updates available") + (app.updates.mgr ? " (" + app.updates.mgr + ")" : "")
                                                : app.tr("Đã cập nhật đầy đủ", "Up to date") } }
                                    TipArea { anchors.fill: parent; cursorShape: Qt.ArrowCursor
                                        tip: (app.updates?.list ?? []).slice(0, 12).join(", ") + ((app.updates?.count ?? 0) > 12 ? "…" : "") }
                                }
                                Item { Layout.fillWidth: true }
                                IconBtn { Layout.leftMargin: 4; icon: "receipt_long"; tip: app.tr("Xem log SSH, fail2ban, nginx", "View SSH, fail2ban and nginx logs"); onClicked: app.logPickOpen = true }
                                IconBtn { icon: "download";tip: app.tr("Xuất dữ liệu máy này ra JSON trong Downloads (đã che bí mật)", "Export this machine's data as JSON to Downloads (secrets masked)"); onClicked: app.exportFile() }
                                IconBtn { icon: "content_copy"; tip: app.tr("Sao chép JSON của máy này (đã che bí mật)", "Copy this machine's JSON (secrets masked)"); onClicked: app.copyText(app.exportSnapshot(), app.tr("Đã sao chép JSON (đã che bí mật)", "Copied JSON (secrets masked)"), true) }
                                Txt { visible: ov.width > 620; Layout.leftMargin: 8; text: "uptime " + app.dur(app.st?.uptime ?? 0) + "   ·   load " + (app.st?.load ?? []).join("  "); size: 12; color: app.muted }
                            }
                            // thẻ tóm tắt VPS (kiểu widget): vòng đo CPU/RAM/ổ gốc, tải, mạng, nhãn dịch vụ
                            Rectangle {
                                id: sumCard
                                readonly property var disk: (app.st?.disks ?? []).find(d => d.mp === "/") ?? (app.st?.disks ?? [])[0] ?? null
                                readonly property real cpuPct: app.st?.cpu ?? 0
                                readonly property real memPct: 100 * (app.st?.mem.used ?? 0) / Math.max(1, app.st?.mem.total ?? 1)
                                readonly property real diskPct: disk ? 100 * disk.used / Math.max(1, disk.total) : 0
                                readonly property int upDays: Math.floor((app.st?.uptime ?? 0) / 86400)
                                readonly property var tags: [].concat(app.info.runtimes ?? [], Object.keys(app.tools).filter(k => app.tools[k]))
                                Layout.fillWidth: true; radius: 12; color: app.card; border.width: 1; border.color: app.line
                                implicitHeight: sumCol.implicitHeight + 32
                                ColumnLayout {
                                    id: sumCol
                                    anchors.fill: parent; anchors.margins: 16; spacing: 16
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 8
                                        Sym { text: "dns"; size: 18; color: app.accent }
                                        Txt { text: "VPS"; size: 13; bold: true; color: app.muted }
                                        Txt { text: app.info.os ?? ""; size: 11; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
                                        Rectangle {
                                            implicitWidth: upTxt.implicitWidth + 24; implicitHeight: 24; radius: 12
                                            readonly property color c: app.stale ? app.warn : app.good
                                            color: Qt.rgba(c.r, c.g, c.b, 0.12)
                                            Txt { id: upTxt; anchors.centerIn: parent; size: 11; color: parent.c
                                                text: (app.stale ? app.tr("Dữ liệu cũ", "Stale") : "● " + app.tr("Trực tuyến", "Online")) + "  ·  " + sumCard.upDays + app.tr(" ngày", " days") }
                                        }
                                    }
                                    // ba biểu đồ tròn: CPU, RAM, ổ gốc (kiểu widget như ảnh)
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 12
                                        Ring { Layout.fillWidth: true; pct: sumCard.cpuPct; label: "CPU"
                                            sub: app.st?.hw?.mhz ? (app.st.hw.mhz / 1000).toFixed(2) + " GHz" : (app.info.cores ?? 0) + " vCPU" }
                                        Ring { Layout.fillWidth: true; pct: sumCard.memPct; label: "RAM"; sub: app.bytes(app.st?.mem.used ?? 0) + " / " + app.bytes(app.st?.mem.total ?? 1) }
                                        Ring { Layout.fillWidth: true; visible: sumCard.disk !== null; pct: sumCard.diskPct; label: app.tr("Ổ gốc", "Root disk")
                                            sub: sumCard.disk ? app.bytes(sumCard.disk.used) + " / " + app.bytes(sumCard.disk.total) : "" }
                                    }
                                    // thông số phần cứng: nhiệt độ, xung nhịp, quạt, GPU (thiếu cảm biến thì hiện «—»)
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 12
                                        visible: app.st?.hw !== undefined
                                        HwTile { label: app.tr("Nhiệt độ CPU", "CPU temp")
                                            value: app.st?.hw?.temp != null ? app.st.hw.temp.toFixed(0) + " °C" : "—"
                                            tone: app.levelAt(app.st?.hw?.temp ?? 0, 70, 85)
                                            pct: app.st?.hw?.temp != null ? Math.min(100, app.st.hw.temp) : -1 }
                                        HwTile { label: app.tr("Xung nhịp", "Clock")
                                            value: app.st?.hw?.mhz ? (app.st.hw.mhz / 1000).toFixed(2) + " GHz" : "—"
                                            sub: app.st?.hw?.mhzMax ? "max " + (app.st.hw.mhzMax / 1000).toFixed(2) + " GHz" : ""
                                            tone: app.levelAt(app.st?.hw?.mhz && app.st?.hw?.mhzMax ? 100 * app.st.hw.mhz / app.st.hw.mhzMax : 0, 90, 98)   // sát xung tối đa = cảnh báo
                                            pct: app.st?.hw?.mhz && app.st?.hw?.mhzMax ? Math.min(100, 100 * app.st.hw.mhz / app.st.hw.mhzMax) : -1 }
                                        HwTile { label: app.tr("Quạt", "Fan")
                                            value: app.st?.hw?.fan ? app.st.hw.fan + " RPM" : "—" }
                                        HwTile { visible: app.st?.hw?.gpu != null; label: "GPU"
                                            value: (app.st?.hw?.gpu?.util ?? 0).toFixed(0) + "%"
                                            tone: app.levelAt(app.st?.hw?.gpu?.util ?? 0, 70, 90)
                                            pct: app.st?.hw?.gpu?.util ?? -1
                                            sub: [app.st?.hw?.gpu?.name ?? "", app.st?.hw?.gpu?.temp != null ? app.st.hw.gpu.temp.toFixed(0) + " °C" : "",
                                                  app.st?.hw?.gpu?.vramTotal ? Math.round(app.st.hw.gpu.vramUsed) + "/" + Math.round(app.st.hw.gpu.vramTotal) + " MiB" : ""].filter(s => s !== "").join(" · ") }
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 20
                                        Txt { text: app.tr("Tải", "Load") + "  " + (app.st?.load ?? ["–"]).join("  "); size: 12; color: app.muted }
                                        Item { Layout.fillWidth: true }
                                        Txt { text: "↓ " + app.bytes(app.st?.rx ?? 0) + "/s   ↑ " + app.bytes(app.st?.tx ?? 0) + "/s"; size: 12; color: app.fg }
                                    }
                                    Flow {
                                        Layout.fillWidth: true; spacing: 8
                                        visible: sumCard.tags.length > 0
                                        Repeater {
                                            model: sumCard.tags
                                            delegate: Rectangle {
                                                required property string modelData
                                                implicitWidth: tagTxt.implicitWidth + 20; implicitHeight: 24; radius: 12
                                                color: app.dark ? "#222225" : "#ececee"
                                                Txt { id: tagTxt; anchors.centerIn: parent; text: modelData; size: 11; color: app.fg }
                                            }
                                        }
                                    }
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
                            // gói chờ cập nhật (collector gửi updates: lần đầu sau ~60 s, sau đó mỗi 30 phút; không chạy cài đặt gì)
                            Rectangle {
                                id: updCard
                                readonly property bool has: app.updates !== null && typeof app.updates.count === "number"
                                readonly property int n: app.updates?.count ?? 0
                                readonly property string errTxt: {
                                    const e = String(app.updates?.err ?? "");
                                    return e === "" ? "" : e === "unsupported" ? app.tr("Không có trình quản lý gói được hỗ trợ", "No supported package manager") : app.tr("Lỗi kiểm tra: ", "Check failed: ") + e;
                                }
                                Layout.fillWidth: true; radius: 12; color: app.card; border.width: 1; border.color: app.line; implicitHeight: updCol.implicitHeight + 28
                                ColumnLayout {
                                    id: updCol; anchors.fill: parent; anchors.margins: 14; spacing: 8
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 8
                                        Txt { text: app.tr("Gói chờ cập nhật", "Pending updates"); size: 12; bold: true; color: app.muted }
                                        Item { Layout.fillWidth: true }
                                        Txt { visible: updCard.has; size: 12; color: app.muted
                                            text: (app.updates?.mgr ? app.updates.mgr + "  ·  " : "") + (app.updates?.ts > 0 ? app.tr("kiểm lúc ", "checked at ") + Qt.formatDateTime(new Date(app.updates.ts * 1000), "dd/MM HH:mm") : "") }
                                    }
                                    Txt { visible: !updCard.has; text: "—  " + app.tr("chưa kiểm tra (collector chưa gửi dữ liệu)", "not checked yet (no data from the collector)"); size: 13; color: app.muted }
                                    Txt { visible: updCard.has && updCard.n === 0 && updCard.errTxt === ""; text: app.tr("Đã cập nhật đầy đủ", "Up to date"); size: 13; color: app.good }
                                    Txt { visible: updCard.has && updCard.n > 0; text: updCard.n + app.tr(" gói có bản mới", " packages have updates"); size: 13; bold: true; color: app.warn }
                                    Txt { visible: updCard.errTxt !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap; text: updCard.errTxt; size: 12; color: app.warn }
                                    Txt { visible: updCard.has && updCard.n > 0; Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                                        text: (app.updates?.list ?? []).join(", ") + (updCard.n > (app.updates?.list ?? []).length ? " …" : "") }
                                }
                            }
                            // hạn chứng chỉ SSL (nginx): chỉ khi collector gửi certs
                            Rectangle {
                                visible: app.certs.length > 0
                                Layout.fillWidth: true; radius: 12; color: app.card; border.width: 1; border.color: app.line; implicitHeight: certCol.implicitHeight + 28
                                ColumnLayout {
                                    id: certCol; anchors.fill: parent; anchors.margins: 14; spacing: 8
                                    Txt { text: app.tr("Chứng chỉ SSL", "SSL certificates"); size: 12; bold: true; color: app.muted }
                                    Repeater {
                                        model: app.certs
                                        delegate: RowLayout {
                                            required property var modelData
                                            readonly property bool has: typeof modelData.days_left === "number"
                                            readonly property color c: !has ? app.muted : modelData.days_left < 14 ? app.danger : modelData.days_left < 30 ? app.warn : app.good
                                            Layout.fillWidth: true; spacing: 12
                                            Sym { text: has ? "lock" : "lock_open"; size: 16; color: parent.c }
                                            Txt { text: app.certName(modelData.path ?? ""); size: 12; bold: true; Layout.preferredWidth: 220; elide: Text.ElideRight }
                                            Txt { text: modelData.path ?? ""; size: 11; color: app.muted; Layout.fillWidth: true; elide: Text.ElideMiddle }
                                            Txt { size: 12; bold: parent.has; color: parent.c; Layout.preferredWidth: 170; horizontalAlignment: Text.AlignRight; elide: Text.ElideRight
                                                text: !parent.has ? (modelData.error || "—") : modelData.days_left < 0 ? app.tr("đã hết hạn", "expired")
                                                    : app.tr("còn ", "") + modelData.days_left + app.tr(" ngày", " days left") }
                                        }
                                    }
                                }
                            }
                            // tác vụ định kỳ: systemd timer + crontab (chỉ khi collector trả lời lệnh timers)
                            Rectangle {
                                id: tmCard
                                readonly property var sys: app.timers?.systemd ?? []
                                readonly property var sysTxt: app.timers?.systemd_text ?? []
                                readonly property var cron: app.timers?.cron ?? []
                                visible: app.timers !== null
                                Layout.fillWidth: true; radius: 12; color: app.card; border.width: 1; border.color: app.line; implicitHeight: tmCol.implicitHeight + 28
                                ColumnLayout {
                                    id: tmCol; anchors.fill: parent; anchors.margins: 14; spacing: 6
                                    Txt { text: app.tr("Tác vụ định kỳ", "Scheduled jobs"); size: 12; bold: true; color: app.muted }
                                    Txt { visible: tmCard.sys.length + tmCard.sysTxt.length > 0; text: "systemd timers"; size: 11; bold: true; color: app.muted; Layout.topMargin: 4 }
                                    Repeater {
                                        model: tmCard.sys.slice(0, 12)
                                        delegate: RowLayout {
                                            required property var modelData
                                            Layout.fillWidth: true; spacing: 12
                                            Txt { text: (modelData.unit ?? "").replace(/\.timer$/, ""); size: 12; bold: true; Layout.preferredWidth: 220; elide: Text.ElideRight }
                                            Txt { text: "→ " + (modelData.activates ?? ""); size: 11; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
                                            Txt { size: 11; color: app.muted; Layout.preferredWidth: 170; horizontalAlignment: Text.AlignRight
                                                text: modelData.next ? app.tr("lần tới ", "next ") + Qt.formatDateTime(new Date(modelData.next * 1000), "dd/MM HH:mm") : "—" }
                                        }
                                    }
                                    Repeater {
                                        model: tmCard.sysTxt.slice(0, 12)
                                        delegate: Txt { required property string modelData; text: modelData; size: 11; font.family: "monospace"; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
                                    }
                                    Txt { text: "crontab" + (app.timers?.user ? " (" + app.timers.user + ")" : ""); size: 11; bold: true; color: app.muted; Layout.topMargin: 4 }
                                    Txt { visible: tmCard.cron.length === 0; text: app.tr("Không có dòng crontab nào.", "No crontab entries."); size: 12; color: app.muted }
                                    Repeater {
                                        model: tmCard.cron.slice(0, 20)
                                        delegate: Txt { required property string modelData; text: modelData; size: 11; font.family: "monospace"; Layout.fillWidth: true; elide: Text.ElideRight }
                                    }
                                    Txt { visible: (app.timers?.crond ?? []).length > 0; text: "/etc/cron.d: " + (app.timers?.crond ?? []).join(", "); size: 11; color: app.muted; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                }
                            }
                        }
                    }

                    // ---------------- Services / Docker / Tiến trình: tab + công cụ + bảng
                    ColumnLayout {
                        anchors.fill: parent; spacing: 0
                        visible: app.st !== null && app.listPage; opacity: app.stale ? 0.5 : 1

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
                                FilterBox { id: filterBox; hint: (app.page === "services" ? app.tr("Tìm theo tên, mô tả…", "Search by name, description…") : app.page === "docker" ? app.tr("Tìm container, image, mạng…", "Search container, image, network…") : app.tr("Tên, user hoặc PID…", "Name, user or PID…")) + "  (Ctrl+F)" }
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
                                    Cell { w: 270; STxt { anchors.verticalCenter: parent.verticalCenter; text: modelData.unit.replace(/\.service$/, ""); size: 13; bold: true; width: parent.width - 16 } }
                                    Cell { w: 140; Pill { text: row.pa ? app.pendLabel(row.pa) : app.svcLabel(modelData); tone: row.pa ? "busy" : app.svcTone(modelData) } }
                                    Cell { w: 110; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.enabled || "—"; size: 12; color: modelData.enabled === "enabled" ? app.fg : app.muted
                                        TipArea { anchors.fill: parent; enabled: (modelData.enabled === "enabled" || modelData.enabled === "disabled") && !row.pa
                                            tip: modelData.enabled === "enabled" ? app.tr("Tự khởi động cùng hệ thống · bấm để TẮT", "Starts at boot · click to DISABLE") : modelData.enabled === "disabled" ? app.tr("Không tự khởi động · bấm để BẬT", "Does not start at boot · click to ENABLE") : ""
                                            onClicked: app.svcAct(modelData.enabled === "enabled" ? "disable" : "enable", modelData.unit) } } }
                                    Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.desc; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 160; Row { spacing: 2; anchors.verticalCenter: parent.verticalCenter
                                        IconBtn { icon: "description"; hot: row.hov; tip: app.tr("Xem cấu hình: unit file, thuộc tính, file cấu hình", "View config: unit file, properties, config files"); onClicked: app.send("cfg " + modelData.unit) }
                                        IconBtn { visible: modelData.active === "active"; icon: "restart_alt"; hot: row.hov; locked: !!row.pa; busy: row.pa === "restart"
                                            tip: app.tr("Khởi động lại service", "Restart service"); onClicked: app.svcAct("restart", modelData.unit) }
                                        IconBtn { icon: modelData.active === "active" ? "stop_circle" : "play_circle"; danger: modelData.active === "active"; hot: row.hov
                                            locked: !!row.pa; busy: row.pa === "stop" || row.pa === "start"
                                            tip: modelData.active === "active" ? app.tr("Dừng service", "Stop service") : app.tr("Khởi động service", "Start service")
                                            onClicked: app.svcAct(modelData.active === "active" ? "stop" : "start", modelData.unit) }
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
                                HCell { icon: "lan"; text: app.tr("Mạng", "Network"); w: 200 }
                                HCell { icon: "schedule"; text: app.tr("Thời gian", "Uptime"); w: 170 }
                                HCell { icon: "speed"; text: "CPU · RAM"; w: 170; visible: app.hasDstats }
                                HCell { icon: "swap_vert"; text: app.tr("Mạng · Đĩa", "Net · Disk"); w: 170; visible: app.hasDstats }
                                HCell { w: 260; last: true }
                            }
                            Txt { visible: app.dockList.length === 0; text: (app.info.runtimes ?? []).length === 0 ? app.tr("Máy này chưa có runtime container (docker, podman, kiri, nerdctl).", "No container runtime found (docker, podman, kiri, nerdctl).") : app.tr("Không có container.", "No containers."); color: app.muted; size: 13; Layout.margins: 20 }
                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; boundsBehavior: Flickable.StopAtBounds
                                model: app.dockList
                                delegate: TRow {
                                    id: row
                                    required property var modelData
                                    readonly property string pa: app.pending[modelData.name] ?? ""
                                    readonly property bool canCompose: modelData.rt === "docker" || modelData.rt === "podman"
                                    readonly property string cpa: modelData.project ? (app.pending[modelData.project] ?? "") : ""
                                    Cell { w: 230; STxt { anchors.verticalCenter: parent.verticalCenter; text: modelData.name; size: 13; bold: true; width: parent.width - 16 }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.send("dlogs " + modelData.rt + " " + modelData.name) } }
                                    Cell { w: 100; Rectangle { anchors.verticalCenter: parent.verticalCenter; implicitWidth: rtl.implicitWidth + 14; implicitHeight: 22; radius: 6; color: app.cardHover; border.width: 1; border.color: app.line
                                        Txt { id: rtl; anchors.centerIn: parent; text: modelData.rt; size: 11; color: app.muted } } }
                                    Cell { w: 140; Pill { text: row.pa ? app.pendLabel(row.pa) : app.cap(modelData.state); tone: row.pa ? "busy" : app.dockTone(modelData) } }
                                    Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.image; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 200; Txt { anchors.verticalCenter: parent.verticalCenter; text: (modelData.networks ?? []).length > 0 ? modelData.networks.join(", ") : "—"; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 170; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.status; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                    Cell { w: 170; visible: app.hasDstats; Txt { anchors.verticalCenter: parent.verticalCenter; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16
                                        readonly property var ds: modelData.state === "running" ? app.dstats[modelData.name] : undefined
                                        text: ds ? (ds.cpu ?? 0).toFixed(1) + "% · " + app.bytes(ds.mem ?? 0) + " (" + (ds.mem_pct ?? 0).toFixed(1) + "%)" : "—" } }
                                    Cell { w: 170; visible: app.hasDstats; Txt { anchors.verticalCenter: parent.verticalCenter; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16
                                        readonly property var ds: modelData.state === "running" ? app.dstats[modelData.name] : undefined
                                        text: ds ? (ds.net ?? "—") + " · " + (ds.block ?? "—") : "—" } }
                                    Cell { w: 260; Row { spacing: 2; anchors.verticalCenter: parent.verticalCenter
                                        IconBtn { icon: "description"; hot: row.hov; tip: app.tr("Xem cấu hình container: tổng quan, cổng, volumes, biến môi trường…", "View container config: overview, ports, volumes, environment…")
                                            onClicked: app.send("dcfg " + modelData.rt + " " + modelData.name) }
                                        IconBtn { visible: modelData.state === "running"; icon: "restart_alt"; hot: row.hov; locked: !!row.pa; busy: row.pa === "restart"
                                            tip: app.tr("Khởi động lại container", "Restart container"); onClicked: app.dockAct("restart", modelData) }
                                        IconBtn { icon: modelData.state === "running" ? "stop_circle" : "play_circle"; danger: modelData.state === "running"; hot: row.hov
                                            locked: !!row.pa; busy: row.pa === "stop" || row.pa === "start"
                                            tip: modelData.state === "running" ? app.tr("Dừng container", "Stop container") : app.tr("Khởi động container", "Start container")
                                            onClicked: app.dockAct(modelData.state === "running" ? "stop" : "start", modelData) }
                                        IconBtn { icon: "article"; hot: row.hov; locked: !!row.pa; tip: app.tr("Xem log container", "View container logs"); onClicked: app.send("dlogs " + modelData.rt + " " + modelData.name) }
                                        // compose theo project: chỉ container có project, chỉ runtime docker/podman (collector không nhận runtime khác)
                                        IconBtn { visible: row.canCompose && !!modelData.project; icon: "rocket_launch"; hot: row.hov; locked: !!row.pa || !!row.cpa; busy: row.cpa === "up"
                                            tip: app.tr("Compose up: bật project ", "Compose up: start project ") + modelData.project + " (up -d)"; onClicked: app.dcompAct("up", modelData) }
                                        IconBtn { visible: row.canCompose && !!modelData.project; icon: "layers_clear"; hot: row.hov; locked: !!row.pa || !!row.cpa; busy: row.cpa === "down"
                                            tip: app.tr("Compose down: dừng project ", "Compose down: stop project ") + modelData.project; onClicked: app.dcompAct("down", modelData) }
                                        IconBtn { visible: row.canCompose && !!modelData.project; icon: "cloud_download"; hot: row.hov; locked: !!row.pa || !!row.cpa; busy: row.cpa === "pull"
                                            tip: app.tr("Compose pull: kéo image mới cho project ", "Compose pull: fetch new images for project ") + modelData.project; onClicked: app.dcompAct("pull", modelData) }
                                        IconBtn { visible: row.canCompose && !!modelData.project; icon: "sync"; hot: row.hov; locked: !!row.pa || !!row.cpa; busy: row.cpa === "restart"
                                            tip: app.tr("Compose restart: khởi động lại project ", "Compose restart: restart project ") + modelData.project; onClicked: app.dcompAct("restart", modelData) }
                                        // xoá container ĐÃ DỪNG (không hiện khi đang chạy / restarting)
                                        IconBtn { visible: row.canCompose && modelData.state !== "running" && modelData.state !== "restarting"; icon: "delete_forever"; danger: true; hot: row.hov; locked: !!row.pa
                                            tip: app.tr("Xoá container đã dừng", "Remove stopped container"); onClicked: app.askDockRm(modelData) }
                                    } }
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
                                        tip: app.tr("Kết thúc tiến trình (SIGTERM)", "Terminate process (SIGTERM)"); onClicked: app.askKill(modelData) } }
                                }
                            }
                        }
                    }

                    // ---------------- Terminal: ssh tương tác vào máy đang xem (pty thật qua term.py: htop, vim, sudo… đều chạy)
                    Item {
                        id: termPage
                        anchors.fill: parent; visible: app.page === "terminal"
                        // đo bằng implicitWidth của dòng mẫu (có báo đổi khi font nạp xong); tfm.advanceWidth() là lời gọi hàm nên binding chỉ tính một lần, có thể ra giá trị lúc font chưa nạp → con trỏ lệch
                        readonly property real cw: Math.max(1, cwProbe.implicitWidth / 200)
                        readonly property real lh: Math.max(1, Math.ceil(tfm.height))
                        readonly property bool running: app.termState === "run"
                        function scrollBy(n: int) {
                            const max = termView.originY + Math.max(0, termView.contentHeight - termView.height);
                            termView.contentY = Math.max(termView.originY, Math.min(max, termView.contentY + n * lh));
                            app.termFollow = termView.contentY >= max - 1;
                        }
                        function toEnd() { app.termFollow = true; termView.positionViewAtEnd(); }
                        onVisibleChanged: if (visible) { if (app.termState === "idle" || app.termOther) app.termStart(); Qt.callLater(() => termIn.forceActiveFocus()); }
                        FontMetrics { id: tfm; font.family: "monospace"; font.pixelSize: app.termFontPx }
                        Text { id: cwProbe; visible: false; textFormat: Text.RichText; text: "M".repeat(100) + "&nbsp;".repeat(100)
                            font.family: "monospace"; font.pixelSize: app.termFontPx }
                        Binding { target: app; property: "termColsFit"; value: Math.max(10, Math.floor(termView.width / termPage.cw)); when: termView.width > 0 }
                        Binding { target: app; property: "termRowsFit"; value: Math.max(3, Math.floor(termView.height / termPage.lh)); when: termView.height > 0 }
                        TextInput { id: termPasteBuf; visible: false }

                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 20; anchors.topMargin: 16; spacing: 12
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Sym { text: "terminal"; size: 22; color: app.accent }
                                ColumnLayout {
                                    Layout.fillWidth: true; spacing: 1
                                    Txt { Layout.fillWidth: true; elide: Text.ElideRight; size: 18; bold: true
                                        text: "Terminal · " + app.hostName(app.termHost ?? app.curHost) }
                                    Txt { Layout.fillWidth: true; elide: Text.ElideRight; size: 11; color: app.muted
                                        text: (app.termTitle !== "" ? app.termTitle + "  ·  " : "") + ((app.termHost ?? app.curHost).host === "local" ? app.tr("shell trên máy này", "shell on this machine")
                                            : "ssh " + (app.termHost ?? app.curHost).host + ":" + ((app.termHost ?? app.curHost).port ?? 22)) + "  ·  Ctrl+Shift+C / Ctrl+Shift+V" }
                                }
                                Item { implicitWidth: termPill.implicitWidth; implicitHeight: 24
                                Pill { id: termPill; text: termPage.running ? app.tr("Đang mở", "Open") : app.termState === "exited" ? app.tr("Đã đóng", "Closed") : app.tr("Chưa mở", "Not started")
                                    tone: termPage.running ? "good" : app.termState === "exited" ? "warn" : "muted" } }
                                Btn { visible: app.termOther; icon: "swap_horiz"; text: app.tr("Mở cho ", "Open for ") + app.hostName(app.curHost)
                                    tip: app.tr("Phiên đang mở là của máy khác: đóng và mở terminal cho máy đang xem", "This session belongs to another machine: close it and open one for the current machine")
                                    onClicked: app.termStart() }
                                Btn { icon: "content_copy"; text: app.tr("Sao chép", "Copy")
                                    tip: app.tr("Sao chép vùng đang chọn (kéo chuột để chọn), không chọn thì sao chép toàn bộ · Ctrl+Shift+C", "Copy the selection (drag to select), or everything if nothing is selected · Ctrl+Shift+C")
                                    onClicked: { app.termCopy(); termIn.forceActiveFocus(); } }
                                Btn { icon: "content_paste"; text: app.tr("Dán", "Paste"); tip: app.tr("Dán từ clipboard · Ctrl+Shift+V", "Paste from the clipboard · Ctrl+Shift+V")
                                    onClicked: { app.termPaste(); termIn.forceActiveFocus(); } }
                                Btn { icon: "open_in_new"; tip: app.tr("Mở phiên ssh trong ứng dụng terminal riêng (kitty, foot…)", "Open the ssh session in a separate terminal app (kitty, foot…)")
                                    text: app.tr("Cửa sổ riêng", "New window"); onClicked: app.termExternal() }
                                Btn { primary: !termPage.running; icon: termPage.running ? "restart_alt" : "play_arrow"; text: termPage.running ? app.tr("Mở lại", "Restart") : app.tr("Kết nối", "Connect")
                                    tip: app.tr("Mở phiên mới cho máy đang xem", "Start a new session for the current machine"); onClicked: { app.termStart(); termIn.forceActiveFocus(); } }
                                Btn { visible: termPage.running; danger: true; icon: "link_off"; text: app.tr("Ngắt", "Disconnect"); tip: app.tr("Đóng phiên terminal", "Close the terminal session"); onClicked: app.termStop() }
                            }

                            Rectangle {
                                id: termBox
                                Layout.fillWidth: true; Layout.fillHeight: true
                                radius: 10; color: app.termBg; clip: true
                                border.width: 1; border.color: termIn.activeFocus ? Qt.rgba(app.accent.r, app.accent.g, app.accent.b, 0.6) : app.line

                                ListView {
                                    id: termView
                                    // chiều cao khớp đúng bội số dòng: nếu không, bám cuối làm dòng trên cùng bị cắt nửa chữ
                                    x: 12; y: 10; width: parent.width - 24
                                    height: Math.max(termPage.lh, Math.floor((parent.height - 20) / termPage.lh) * termPage.lh)
                                    model: termModel; interactive: false; clip: true; boundsBehavior: Flickable.StopAtBounds
                                    cacheBuffer: 0; reuseItems: true
                                    delegate: Item {
                                        id: tl
                                        required property string h
                                        required property int index
                                        width: termView.width; height: termPage.lh
                                        readonly property var sel: {
                                            const s = app.termSel; if (!s) return null;
                                            let a = s.a, b = s.b;
                                            if (b.r < a.r || (b.r === a.r && b.c < a.c)) { const t = a; a = b; b = t; }
                                            if (tl.index < a.r || tl.index > b.r) return null;
                                            const c0 = tl.index === a.r ? a.c : 0, c1 = tl.index === b.r ? b.c : 100000;
                                            return c1 > c0 ? { c0: c0, c1: c1 } : null;
                                        }
                                        Rectangle { visible: tl.sel !== null; x: (tl.sel?.c0 ?? 0) * termPage.cw; height: parent.height
                                            width: Math.min(parent.width - x, ((tl.sel?.c1 ?? 0) - (tl.sel?.c0 ?? 0)) * termPage.cw)
                                            color: Qt.rgba(app.accent.r, app.accent.g, app.accent.b, 0.32) }
                                        Text { width: parent.width; height: parent.height; text: tl.h; textFormat: Text.RichText; wrapMode: Text.NoWrap
                                            color: app.fg; font.family: "monospace"; font.pixelSize: app.termFontPx; verticalAlignment: Text.AlignVCenter }
                                    }
                                    onContentHeightChanged: if (app.termFollow) Qt.callLater(termPage.toEnd)
                                    onHeightChanged: if (app.termFollow) Qt.callLater(termPage.toEnd)
                                }

                                // con trỏ: đặc khi đang focus, viền khi không
                                Rectangle {
                                    id: termCursor
                                    readonly property real cy: termView.y + (app.termSb + app.termCy) * termPage.lh - (termView.contentY - termView.originY)
                                    x: termView.x + app.termCx * termPage.cw; y: cy
                                    width: termPage.cw; height: termPage.lh; radius: 1
                                    visible: termPage.running && app.termCv && app.termRows > 0 && cy >= termView.y - 1 && cy + height <= termView.y + termView.height + 1
                                    color: termIn.activeFocus ? Qt.rgba(app.accent.r, app.accent.g, app.accent.b, 0.55) : "transparent"
                                    border.width: termIn.activeFocus ? 0 : 1; border.color: app.accent
                                }
                                // ô nhập ẩn đặt tại con trỏ: nhận phím và chữ từ IME (gõ tiếng Việt), gửi ngay cho pty rồi xoá
                                TextInput {
                                    id: termIn
                                    x: termCursor.x; y: termCursor.y; width: 2; height: termPage.lh; opacity: 0
                                    font.pixelSize: app.termFontPx
                                    Keys.onShortcutOverride: e => { e.accepted = !((e.modifiers & Qt.ControlModifier) && (e.modifiers & Qt.ShiftModifier)); }
                                    Keys.onPressed: e => { if (app.termKey(e)) e.accepted = true; }
                                    onTextChanged: if (text !== "") { const t = text; text = ""; if (termPage.running) app.termText(t); }
                                }
                                // chữ đang soạn của bộ gõ (Unikey, Bamboo…: giữ cả từ tới khi gõ cách / Enter): vẽ tại con trỏ
                                Rectangle {
                                    visible: termIn.preeditText !== "" && termPage.running
                                    x: termCursor.x; y: termCursor.y; z: 2
                                    width: preTxt.implicitWidth + 2; height: termPage.lh; color: app.termBg
                                    Text { id: preTxt; anchors.verticalCenter: parent.verticalCenter; text: termIn.preeditText; textFormat: Text.PlainText
                                        color: app.fg; font.family: "monospace"; font.pixelSize: app.termFontPx; font.underline: true }
                                    Rectangle { x: parent.width - 2; width: 2; height: parent.height; color: app.accent }
                                }

                                MouseArea {
                                    id: termMouse
                                    anchors.fill: termView
                                    cursorShape: Qt.IBeamCursor
                                    property var start: null
                                    function cell(mx: real, my: real): var {
                                        const r = Math.floor((my + termView.contentY - termView.originY) / termPage.lh);
                                        return { r: Math.max(0, Math.min(termModel.count - 1, r)), c: Math.max(0, Math.round(mx / termPage.cw)) };
                                    }
                                    onPressed: m => { termIn.forceActiveFocus(); start = cell(m.x, m.y); app.termSel = null; }
                                    onPositionChanged: m => {
                                        if (!pressed || start === null) return;
                                        if (m.y < 0) termPage.scrollBy(-1); else if (m.y > height) termPage.scrollBy(1);
                                        const c = cell(m.x, m.y);
                                        app.termSel = c.r === start.r && c.c === start.c ? null : { a: start, b: c };
                                    }
                                    onDoubleClicked: m => {
                                        const c = cell(m.x, m.y), p = app.termPlain(termModel.get(c.r)?.h ?? "");
                                        let a = Math.min(c.c, p.length), b = a;
                                        while (a > 0 && /\S/.test(p[a - 1])) a--;
                                        while (b < p.length && /\S/.test(p[b])) b++;
                                        app.termSel = b > a ? { a: { r: c.r, c: a }, b: { r: c.r, c: b } } : null;
                                    }
                                    onWheel: w => {
                                        const n = Math.round(-w.angleDelta.y / 120 * 3) || (w.angleDelta.y > 0 ? -1 : w.angleDelta.y < 0 ? 1 : 0);
                                        if (app.termAlt && termPage.running) {
                                            // màn hình phụ (vim, less, htop): cuộn chuột = phím mũi tên
                                            for (let i = 0; i < Math.abs(n); i++) app.termWrite({ t: "key", k: n < 0 ? "up" : "down", m: 0 });
                                        } else termPage.scrollBy(n);
                                    }
                                }

                                // xuống cuối khi đang xem lại
                                Rectangle {
                                    visible: !app.termFollow && termModel.count > app.termRows
                                    anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 14
                                    implicitWidth: dnRow.implicitWidth + 20; implicitHeight: 30; radius: 15
                                    color: app.dark ? "#2e2e31" : "#1d1d1f"
                                    Row { id: dnRow; anchors.centerIn: parent; spacing: 6
                                        Sym { text: "arrow_downward"; size: 15; color: "#fff"; anchors.verticalCenter: parent.verticalCenter }
                                        Txt { text: app.tr("Xuống cuối", "Jump to bottom"); size: 12; color: "#fff"; anchors.verticalCenter: parent.verticalCenter } }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { termPage.toEnd(); termIn.forceActiveFocus(); } }
                                }

                                // phiên đã đóng
                                Rectangle {
                                    visible: app.termState === "exited"
                                    anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: 16
                                    implicitWidth: exRow.implicitWidth + 28; implicitHeight: 36; radius: 18
                                    color: app.dark ? "#2e2e31" : "#1d1d1f"; border.width: 1; border.color: app.warn
                                    Row { id: exRow; anchors.centerIn: parent; spacing: 8
                                        Sym { text: "power_settings_new"; size: 16; color: app.warn; anchors.verticalCenter: parent.verticalCenter }
                                        Txt { anchors.verticalCenter: parent.verticalCenter; size: 12; color: "#fff"
                                            text: app.tr("Phiên đã kết thúc", "Session ended") + (app.termCode !== 0 ? app.tr(" (mã ", " (code ") + app.termCode + ")" : "")
                                                + (app.termErr !== "" ? " · " + app.termErr : "") + app.tr("  ·  Enter để mở lại", "  ·  Enter to reconnect") }
                                        Txt { anchors.verticalCenter: parent.verticalCenter; text: app.tr("Mở lại", "Reconnect"); size: 12; bold: true; color: app.accent
                                            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: { app.termStart(); termIn.forceActiveFocus(); } } }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- Âm thanh & sự kiện: bật/tắt, chọn âm cho từng sự kiện đăng nhập / ban; nguồn log; nhật ký gần đây
                    Flickable {
                        anchors.fill: parent; visible: app.page === "alerts"
                        contentHeight: alCol.implicitHeight + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: alCol
                            x: 24; y: 20; width: parent.width - 48; spacing: 14

                            SecHeader {
                                icon: "notifications_active"; title: app.tr("Âm thanh & sự kiện", "Sounds & events")
                                sub: app.tr("Phát âm khi có đăng nhập, đăng nhập lỗi, IP bị ban… trên máy đang kết nối", "Plays a sound for logins, failed logins, bans… on the connected machine")
                                stateText: app.alertPrefs.enabled ? app.tr("Đang bật", "On") : app.tr("Đã tắt", "Muted")
                                state: app.alertPrefs.enabled ? "good" : "muted"
                                Btn { icon: app.alertPrefs.enabled ? "volume_off" : "volume_up"; text: app.alertPrefs.enabled ? app.tr("Tắt âm", "Mute") : app.tr("Bật âm", "Unmute")
                                    tip: app.tr("Tắt hoặc bật toàn bộ âm thanh cảnh báo của dashboard", "Mute or unmute all dashboard alert sounds")
                                    onClicked: app.evPrefSet("", "enabled", !app.alertPrefs.enabled) }
                                Btn { icon: "play_arrow"; text: app.tr("Thử âm", "Test"); tip: app.tr("Phát thử âm thông báo", "Play a test sound"); onClicked: app.evPlay("notification") }
                            }

                            TableCard {
                                THead {
                                    HCell { icon: "notifications"; text: app.tr("Sự kiện", "Event"); w: 360 }
                                    HCell { icon: "music_note"; text: app.tr("Âm thanh (bấm để đổi, tự nghe thử)", "Sound (click to change, auto-preview)"); w: 280 }
                                    HCell { icon: "power_settings_new"; text: app.tr("Bật", "On"); w: 80; last: true }
                                }
                                Repeater {
                                    model: app.evDefs
                                    delegate: Rectangle {
                                        id: evRow
                                        required property var modelData
                                        readonly property var pref: app.alertPrefs.events[modelData.id] ?? ({ on: false, sound: "" })
                                        Layout.fillWidth: true; implicitHeight: 60
                                        color: evHov.hovered ? (app.dark ? "#18181a" : "#f0f0f3") : "transparent"
                                        HoverHandler { id: evHov }
                                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line; opacity: 0.6 }
                                        RowLayout {
                                            anchors.fill: parent; anchors.leftMargin: 20; spacing: 0
                                            RowLayout {
                                                Layout.preferredWidth: 360; Layout.fillHeight: true; spacing: 12
                                                Sym { text: evRow.modelData.icon; size: 20; color: evRow.pref.on ? app.accent : app.muted }
                                                ColumnLayout {
                                                    Layout.fillWidth: true; spacing: 2
                                                    Txt { text: evRow.modelData.title; size: 13; bold: true; color: evRow.pref.on ? app.fg : app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
                                                    Txt { text: evRow.modelData.sub; size: 11; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
                                                }
                                            }
                                            Item {
                                                Layout.preferredWidth: 280; Layout.fillHeight: true
                                                Row {
                                                    anchors.verticalCenter: parent.verticalCenter; spacing: 6
                                                    Btn { text: evRow.pref.sound; icon: "music_note"; tip: app.tr("Bấm để đổi sang âm kế tiếp và nghe thử", "Click for the next sound and preview it"); onClicked: app.evCycle(evRow.modelData.id) }
                                                    IconBtn { anchors.verticalCenter: parent.verticalCenter; icon: "play_arrow"; tip: app.tr("Nghe thử âm này", "Preview this sound"); onClicked: app.evPlay(evRow.pref.sound) }
                                                }
                                            }
                                            Item {
                                                Layout.preferredWidth: 80; Layout.fillHeight: true
                                                OnOff { anchors.verticalCenter: parent.verticalCenter; checked: evRow.pref.on; onToggled: app.evPrefSet(evRow.modelData.id, "on", !evRow.pref.on) }
                                            }
                                        }
                                    }
                                }
                            }
                            Txt {
                                Layout.fillWidth: true; wrapMode: Text.Wrap; size: 11; color: app.muted
                                text: app.tr("Bộ âm: ", "Sound pack: ") + app.evPack + app.tr(" · âm lượng ", " · volume ") + Math.round((app.settings.sounds?.volume ?? 0.6) * 100) + "%"
                                    + app.tr(" (lấy từ cài đặt âm thanh của Quantum). Âm chỉ phát khi dashboard đang kết nối tới máy; máy cục bộ không báo 'Vào VPS'.",
                                             " (taken from the Quantum sound settings). Sounds play only while the dashboard is connected; the local machine does not announce 'Connected'.")
                            }

                            Rectangle {
                                Layout.fillWidth: true; implicitHeight: 56; radius: 12; color: app.card; border.width: 1; border.color: app.line
                                RowLayout {
                                    anchors.fill: parent; anchors.margins: 16; spacing: 12
                                    Sym { text: "notifications"; size: 20; color: app.muted }
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 2
                                        Txt { text: app.tr("Hiện thông báo kèm âm thanh", "Show a notification with the sound"); size: 13; bold: true }
                                        Txt { Layout.fillWidth: true; elide: Text.ElideRight; size: 11; color: app.muted
                                            text: app.tr("notify-send; mỗi loại sự kiện chỉ giữ một thông báo", "notify-send; one notification per event type") + (app.hasNotify ? "" : app.tr(" · chưa có notify-send", " · notify-send not installed")) }
                                    }
                                    OnOff { checked: app.alertPrefs.notify; onToggled: app.evPrefSet("", "notify", !app.alertPrefs.notify) }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true; implicitHeight: srcCol.implicitHeight + 32; radius: 12; color: app.card; border.width: 1; border.color: app.line
                                ColumnLayout {
                                    id: srcCol
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 16; spacing: 10
                                    Txt { text: app.tr("Nguồn log của máy đang kết nối", "Log sources of the connected machine"); size: 13; bold: true }
                                    Repeater {
                                        model: [{ k: "journal", t: "sshd · fail2ban (journal)" }, { k: "f2blog", t: app.tr("fail2ban (file log)", "fail2ban (file log)") }]
                                        delegate: RowLayout {
                                            required property var modelData
                                            readonly property var s: app.evSrc[modelData.k] ?? null
                                            Layout.fillWidth: true; spacing: 12
                                            Txt { text: modelData.t; size: 12; color: app.muted; Layout.preferredWidth: 220 }
                                            Item { implicitWidth: sp.implicitWidth; implicitHeight: 24
                                                Pill { id: sp; text: s === null ? app.tr("chưa có", "pending") : s.ok ? app.tr("đang theo dõi", "following") : app.tr("lỗi", "error"); tone: s === null ? "muted" : s.ok ? "good" : "bad" } }
                                            Txt { Layout.fillWidth: true; wrapMode: Text.Wrap; text: s?.err ?? ""; size: 11; color: app.muted }
                                        }
                                    }
                                }
                            }

                            Txt { text: app.tr("Nhật ký sự kiện gần đây", "Recent events"); size: 13; bold: true; Layout.topMargin: 6 }
                            Txt {
                                visible: app.evLog.length === 0; Layout.fillWidth: true; wrapMode: Text.Wrap
                                text: app.tr("Chưa có sự kiện nào. Dashboard ghi lại sự kiện trong lúc đang kết nối tới máy.", "No events yet. The dashboard records events while it is connected to a machine.")
                                color: app.muted; size: 12
                            }
                            TableCard {
                                visible: app.evLog.length > 0
                                THead {
                                    HCell { icon: "schedule"; text: app.tr("Lúc", "Time"); w: 130 }
                                    HCell { icon: "label"; text: app.tr("Sự kiện", "Event"); w: 200 }
                                    HCell { icon: "dns"; text: app.tr("Máy", "Machine"); w: 170 }
                                    HCell { icon: "info"; text: app.tr("Chi tiết", "Details"); last: true }
                                }
                                Repeater {
                                    model: app.evLog
                                    delegate: TRow {
                                        required property var modelData
                                        Cell { w: 130; Txt { anchors.verticalCenter: parent.verticalCenter; text: Qt.formatDateTime(new Date(modelData.at), "dd/MM HH:mm:ss"); size: 12; color: app.muted } }
                                        Cell { w: 200; Item { implicitWidth: lp.implicitWidth; implicitHeight: 24; anchors.verticalCenter: parent.verticalCenter
                                            Pill { id: lp; text: app.evTitle(modelData.k); tone: app.evTone(modelData.k) } } }
                                        Cell { w: 170; Txt { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 16; text: modelData.host; size: 12; elide: Text.ElideRight } }
                                        Cell { Txt { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 16; text: app.evBody(modelData.k, modelData); size: 12; color: app.muted; elide: Text.ElideRight } }
                                    }
                                }
                            }
                        }
                    }

                    // ---------------- Bảo mật / web: cổng mở, ufw, fail2ban, nginx
                    Flickable {
                        anchors.fill: parent; visible: app.st !== null && app.isSec; opacity: app.stale ? 0.5 : 1
                        contentHeight: secCol.implicitHeight + 56; clip: true; boundsBehavior: Flickable.StopAtBounds
                        ColumnLayout {
                            id: secCol
                            x: 24; y: 20; width: parent.width - 48; spacing: 14

                            // ===== Phiên SSH đang đăng nhập
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 14; visible: app.page === "sessions"
                                readonly property var items: app.secSess?.items ?? []
                                SecHeader {
                                    icon: "terminal"; title: app.tr("Phiên SSH đang đăng nhập", "Active SSH sessions")
                                    sub: parent.items.length + app.tr(" phiên · PID là tiến trình sshd của phiên · pts = terminal", " sessions · PID is the session's sshd process · pts = terminal")
                                    stateText: parent.items.length > 0 ? String(parent.items.length) : ""; state: "good"
                                    Btn { visible: app.logSources[0].ok; icon: "receipt_long"; text: "Log"
                                        tip: app.tr("Mở log sshd (đăng nhập, ngắt phiên) và theo dõi realtime", "Open sshd log (logins, disconnects) and follow it in real time")
                                        onClicked: app.send(app.logSources[0].cmd) }
                                }
                                Loading { visible: app.secSess === null }
                                TableCard {
                                    visible: app.secSess !== null
                                    THead {
                                        HCell { icon: "person"; text: "User"; w: 190 }
                                        HCell { icon: "terminal"; text: "Terminal"; w: 100 }
                                        HCell { icon: "tag"; text: app.tr("PID (sshd)", "PID (sshd)"); w: 100 }
                                        HCell { icon: "dns"; text: "Client"; w: 190 }
                                        HCell { icon: "memory"; text: app.tr("Shell / lệnh (PID)", "Shell / command (PID)") }
                                        HCell { icon: "schedule"; text: app.tr("Bắt đầu", "Started"); w: 120; last: true }
                                    }
                                    Repeater {
                                        model: app.secSess?.items ?? []
                                        delegate: TRow {
                                            required property var modelData
                                            implicitHeight: 56
                                            Cell { w: 190; Column { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 16; spacing: 4
                                                Txt { width: parent.width; text: modelData.user; size: 13; bold: true; elide: Text.ElideRight }
                                                Pill { visible: modelData.self; text: app.tr("Dashboard này", "This dashboard"); tone: "good"; anchors.verticalCenter: undefined } } }
                                            Cell { w: 100; Txt { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 16; text: modelData.tty !== "" ? modelData.tty : "notty"; size: 12; color: app.muted; elide: Text.ElideRight } }
                                            Cell { w: 100; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.pid; size: 13; bold: true } }
                                            Cell { w: 190; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.client !== "" ? modelData.client : "—"; size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.shell ? modelData.shell.cmd + "  (" + modelData.shell.pid + (modelData.shell.tty !== "" ? ", " + modelData.shell.tty : "") + ")" : "—"; size: 12; color: modelData.shell ? app.fg : app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                            Cell { w: 120; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.since > 0 ? Qt.formatDateTime(new Date(modelData.since * 1000), "dd/MM HH:mm:ss") : "—"; size: 12; color: app.muted } }
                                        }
                                    }
                                }
                            }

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
                                readonly property var banned: jails.reduce((a, j) => a.concat(j.ips.map(ip => ({ ip: ip, jail: j.name, until: (j.until ?? {})[ip] ?? "", count: (j.counts ?? {})[ip] ?? 0, at: (j.bans ?? {})[ip]?.start ?? "", dur: (j.bans ?? {})[ip]?.dur ?? 0 }))), [])
                                // "2026-12-19 15:00:00" → "19/12/2026 15:00"; "perm" → vĩnh viễn; không rõ → —
                                function untilText(v) {
                                    if (!v) return "—";
                                    if (v === "perm") return app.tr("Vĩnh viễn", "Permanent");
                                    return v.slice(8, 10) + "/" + v.slice(5, 7) + "/" + v.slice(0, 4) + " " + v.slice(11, 16);
                                }
                                function atText(v) {
                                    if (!v) return "—";
                                    return v.slice(8, 10) + "/" + v.slice(5, 7) + "/" + v.slice(0, 4) + " " + v.slice(11, 16);
                                }
                                function durText(sec) {
                                    if (!sec) return "—";
                                    const units = [[604800, app.tr(" tuần", " wk")], [86400, app.tr(" ngày", " d")], [3600, app.tr(" giờ", " h")], [60, app.tr(" phút", " min")]];
                                    for (const [u, name] of units)
                                        if (sec >= u && sec % u === 0) return (sec / u) + name;
                                    return sec + app.tr(" giây", " s");
                                }
                                SecHeader {
                                    icon: "shield"; title: "Fail2ban"
                                    sub: parent.f.perm ? parent.jails.length + " jail  ·  " + parent.banned.length + app.tr(" IP đang bị chặn", " IPs banned") : app.tr("Cần quyền sudo để đọc jail", "sudo needed to read jails")
                                    stateText: !app.secF2b ? "" : parent.f.unit === "active" ? "Active" : (parent.f.unit ?? ""); state: parent.f.unit === "active" ? "good" : "bad"
                                    Btn { icon: "receipt_long"; text: "Log"; tip: app.tr("Mở log fail2ban và theo dõi realtime", "Open fail2ban log and follow it in real time"); onClicked: app.send("flog fail2ban") }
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
                                        HCell { icon: "replay"; text: app.tr("Số lần bị ban", "Times banned"); w: 150 }
                                        HCell { icon: "schedule"; text: app.tr("Bị ban lúc", "Banned at"); w: 150 }
                                        HCell { text: app.tr("Thời lượng", "Duration"); w: 110 }
                                        HCell { text: app.tr("Hết hạn", "Expires"); w: 170 }
                                        HCell { w: 110; last: true }
                                    }
                                    Txt { visible: parent.parent.parent.banned.length === 0; text: app.tr("Không có IP nào đang bị chặn.", "No IPs are currently banned."); color: app.muted; size: 13; leftPadding: 20; topPadding: 14; bottomPadding: 14 }
                                    Txt { visible: !!f2bPage.f.dberr; Layout.fillWidth: true; wrapMode: Text.Wrap; leftPadding: 20; topPadding: 10; bottomPadding: 6; size: 11; color: app.warn
                                        text: app.tr("Không đọc được số lần bị ban: ", "Could not read ban counts: ") + (f2bPage.f.dberr ?? "") }
                                    Repeater {
                                        model: parent.parent.parent.banned
                                        delegate: TRow {
                                            id: brow
                                            required property var modelData
                                            readonly property string pa: app.pending[modelData.ip] ?? ""
                                            Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.ip; size: 13; bold: true } }
                                            Cell { w: 220; Txt { anchors.verticalCenter: parent.verticalCenter; text: modelData.jail; size: 12; color: app.muted } }
                                            Cell { w: 150; Txt { anchors.verticalCenter: parent.verticalCenter; text: f2bPage.f.dberr ? "—" : String(modelData.count); size: 13; bold: modelData.count > 1; color: modelData.count > 1 ? app.danger : app.fg } }
                                            Cell { w: 150; Txt { anchors.verticalCenter: parent.verticalCenter; text: f2bPage.atText(modelData.at); size: 12; color: app.muted } }
                                            Cell { w: 110; Txt { anchors.verticalCenter: parent.verticalCenter; text: f2bPage.durText(modelData.dur); size: 12; color: app.muted } }
                                            Cell { w: 170; Txt { anchors.verticalCenter: parent.verticalCenter; text: f2bPage.untilText(modelData.until); size: 12; color: app.muted } }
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
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 8; visible: !!f2bPage.f.allowed && !!f2bPage.f.perm
                                    Field { id: allowIp; Layout.fillWidth: true; hint: app.tr("IP được cho phép (vd 203.0.113.7)", "Allowed IP (e.g. 203.0.113.7)"); onAccepted: allowBtn.go() }
                                    Btn {
                                        id: allowBtn
                                        primary: true; fill: app.good; icon: "verified_user"; busy: app.hasPending; text: app.tr("Thêm IP", "Add IP")
                                        tip: app.tr("Thêm IP vào ignoreip của mọi jail (tới khi fail2ban khởi động lại)", "Add the IP to ignoreip in every jail (until fail2ban restarts)")
                                        function go() {
                                            const ip = allowIp.typed.trim();
                                            if (!ip || /\s/.test(ip)) { app.toast(app.tr("Nhập một IP hợp lệ", "Enter a valid IP"), true); return; }
                                            app.askConfirm(app.tr("Thêm IP được phép?", "Allow this IP?"), ip + app.tr("  sẽ không bao giờ bị fail2ban chặn ở mọi jail (tới khi fail2ban khởi động lại)", "  will never be banned by fail2ban in any jail (until fail2ban restarts)"), app.tr("Thêm", "Add"), "f2b allowip " + ip);
                                            allowIp.text = "";
                                        }
                                        onClicked: go()
                                    }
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
                                    Btn { icon: "receipt_long"; text: "Log"; tip: app.tr("Mở error log nginx và theo dõi realtime", "Open the nginx error log and follow it in real time"); onClicked: app.send("flog nginx-error") }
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
                                Rectangle {
                                    visible: !!app.confirmReq?.warn; Layout.fillWidth: true; implicitHeight: cfWarn.implicitHeight + 20; radius: 8
                                    color: Qt.rgba(1, 0.27, 0.23, 0.12); border.width: 1; border.color: app.danger
                                    RowLayout {
                                        id: cfWarn; anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; anchors.margins: 10; spacing: 8
                                        Sym { text: "warning"; size: 18; color: app.danger; Layout.alignment: Qt.AlignTop }
                                        Txt { text: app.confirmReq?.warn ?? ""; size: 12; bold: true; color: app.danger; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                    }
                                }
                                RowLayout {
                                    Layout.topMargin: 6
                                    Item { Layout.fillWidth: true }
                                    Btn { text: app.tr("Hủy", "Cancel"); onClicked: app.confirmReq = null }
                                    Btn { primary: true; fill: app.danger; text: app.confirmReq?.label ?? "OK"
                                        onClicked: { const r = app.confirmReq; app.confirmReq = null; app.runConfirm(r); } }
                                }
                            }
                        }
                    }

                    // ---------------- popup kết nối máy mới
                    Rectangle {
                        id: addBox
                        visible: app.addOpen
                        anchors.top: parent.top; anchors.right: parent.right; anchors.topMargin: 8; anchors.rightMargin: 20
                        implicitWidth: 360; implicitHeight: addCol.implicitHeight + 28; radius: 12; color: app.card; border.width: 1; border.color: app.line; z: 20
                        onVisibleChanged: if (visible) { addName.text = ""; addAddr.text = ""; addPort.text = ""; addKey.text = ""; addAddr.focusInput(); }
                        function go() { if (app.addHost(addName.text, addAddr.text, addPort.text, addKey.text)) app.addOpen = false; }
                        MouseArea { anchors.fill: parent }
                        ColumnLayout {
                            id: addCol; anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 14; spacing: 8
                            Txt { text: app.tr("Kết nối máy mới (SSH)", "Connect a machine (SSH)"); size: 13; bold: true }
                            Field { id: addName; Layout.fillWidth: true; hint: app.tr("Tên hiển thị (tuỳ chọn)", "Display name (optional)"); onAccepted: addBox.go(); onEscaped: app.addOpen = false }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Field { id: addAddr; Layout.fillWidth: true; hint: "user@1.2.3.4"; onAccepted: addBox.go(); onEscaped: app.addOpen = false }
                                Field { id: addPort; Layout.preferredWidth: 80; hint: app.tr("port 22", "port 22"); onAccepted: addBox.go(); onEscaped: app.addOpen = false }
                            }
                            Field { id: addKey; Layout.fillWidth: true; hint: app.tr("Key SSH (tuỳ chọn), vd ~/.ssh/id_ed25519", "SSH key (optional), e.g. ~/.ssh/id_ed25519"); onAccepted: addBox.go(); onEscaped: app.addOpen = false }
                            Txt { text: app.tr("Cần đăng nhập bằng SSH key. Nhấn Enter hoặc Thêm.", "Needs SSH key login. Press Enter or Add."); size: 11; color: app.muted; wrapMode: Text.Wrap; Layout.fillWidth: true }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Item { Layout.fillWidth: true }
                                Btn { text: app.tr("Hủy", "Cancel"); onClicked: app.addOpen = false }
                                Btn { primary: true; icon: "add"; text: app.tr("Thêm", "Add"); onClicked: addBox.go() }
                            }
                        }
                    }

                    // ---------------- popup chọn log: SSH / fail2ban / nginx
                    Rectangle {
                        anchors.fill: parent; visible: app.logPickOpen; color: Qt.rgba(0, 0, 0, 0.55); z: 29
                        MouseArea { anchors.fill: parent; onClicked: app.logPickOpen = false }
                        Rectangle {
                            anchors.centerIn: parent; width: Math.min(parent.width - 80, 460); implicitHeight: pickCol.implicitHeight + 32
                            radius: 14; color: app.card; border.width: 1; border.color: app.line
                            MouseArea { anchors.fill: parent }
                            ColumnLayout {
                                id: pickCol
                                anchors.fill: parent; anchors.margins: 16; spacing: 10
                                RowLayout {
                                    Layout.fillWidth: true
                                    Txt { text: app.tr("Log máy VPS", "VPS logs"); size: 15; bold: true; Layout.fillWidth: true }
                                    Btn { text: app.tr("Đóng", "Close"); onClicked: app.logPickOpen = false }
                                }
                                Txt { Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                                    text: app.tr("Đọc từ journalctl, theo dõi realtime như các log khác.", "Read from journalctl, followed in real time like other logs.") }
                                Repeater {
                                    model: app.logSources
                                    delegate: Rectangle {
                                        required property var modelData
                                        Layout.fillWidth: true; implicitHeight: 58; radius: 10
                                        color: pk.containsMouse && modelData.ok ? app.cardHover : app.dark ? "#1f1f22" : "#f5f5f7"
                                        border.width: 1; border.color: app.line
                                        opacity: modelData.ok ? 1 : 0.5
                                        RowLayout {
                                            anchors.fill: parent; anchors.margins: 12; spacing: 12
                                            Sym { text: modelData.icon; size: 22; color: app.accent }
                                            ColumnLayout {
                                                spacing: 1; Layout.fillWidth: true
                                                Txt { text: modelData.title; size: 14; bold: true }
                                                Txt { Layout.fillWidth: true; elide: Text.ElideRight; size: 11; color: app.muted
                                                    text: modelData.ok ? modelData.sub : modelData.missing }
                                            }
                                            Sym { visible: modelData.ok; text: "chevron_right"; size: 18; color: app.muted }
                                        }
                                        MouseArea {
                                            id: pk
                                            anchors.fill: parent; hoverEnabled: true; enabled: modelData.ok
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: app.openLog(modelData.cmd)
                                        }
                                    }
                                }
                            }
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
                                    TabChip { label: app.tr("Log", "Log"); icon: "article"; on: app.logTab === 0; onPicked: app.setLogTab(0) }
                                    TabChip { label: app.tr("Request lỗi", "Failed requests"); icon: "manage_search"; on: app.logTab === 1; onPicked: app.setLogTab(1) }
                                    LogChip { visible: app.logTab === 0; kind: "all"; label: app.tr("Tất cả", "All"); n: app.logParsed.length; c: app.muted }
                                    LogChip { visible: app.logTab === 0; kind: "err"; label: app.tr("Lỗi", "Errors"); n: app.logCounts.err; c: app.logRed }
                                    LogChip { visible: app.logTab === 0; kind: "warn"; label: app.tr("Cảnh báo", "Warnings"); n: app.logCounts.warn; c: app.logYellow }
                                    LogChip { visible: app.logTab === 0; kind: "ok"; label: "OK"; n: app.logCounts.ok; c: app.logGreen }
                                    Btn { visible: app.logTab === 0 && app.logKind !== ""; icon: app.logPaused ? "play_arrow" : "pause"; text: app.logPaused ? app.tr("Tiếp tục", "Resume") : app.tr("Tạm dừng", "Pause"); tip: app.logPaused ? app.tr("Tiếp tục theo dõi log (đọc dòng mới)", "Resume following the log (read new lines)") : app.tr("Tạm dừng theo dõi log", "Pause following the log"); onClicked: app.toggleFollow() }
                                    Btn { visible: app.logTab === 0; icon: "content_copy"; tip: app.tr("Sao chép toàn bộ log", "Copy the whole log"); onClicked: app.copyText(app.maskSecrets(app.stripAnsi(app.logText)), app.tr("Đã sao chép log (đã che giá trị bí mật)", "Log copied (secrets masked)"), true) }
                                    Btn { text: app.tr("Đóng", "Close"); onClicked: app.logId = "" }
                                }
                                Txt { visible: app.logTab === 0 && app.logErr !== ""; Layout.fillWidth: true; text: app.logErr; color: app.logRed; size: 11; elide: Text.ElideRight }
                                RowLayout {
                                    visible: app.logTab === 0 && app.reqSel !== ""; Layout.fillWidth: true; spacing: 8
                                    Sym { text: "filter_alt"; size: 15; color: app.accent }
                                    Txt { Layout.fillWidth: true; elide: Text.ElideRight; size: 12; text: app.tr("Đang lọc theo ", "Filtering by ") + app.reqSel }
                                    Btn { text: app.tr("Bỏ lọc", "Clear filter"); onClicked: app.reqSel = "" }
                                }
                                ColumnLayout {
                                    visible: app.logTab === 1
                                    Layout.fillWidth: true; Layout.fillHeight: true; spacing: 10
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 8
                                        Field { id: reqSearch; Layout.fillWidth: true; hint: app.tr("Tìm correlationId / traceId…", "Find correlationId / traceId…"); onTextChanged: app.reqQuery = text }
                                        TabChip { label: app.tr("Service này", "This service"); on: app.reqScope === "svc"; onPicked: app.reqScope = "svc" }
                                        TabChip { label: app.tr("Toàn máy", "Whole host"); icon: "dns"; on: app.reqScope === "all"; onPicked: app.setReqScope("all") }
                                        TabChip { label: app.tr("Chỉ lỗi", "Errors only"); icon: "error"; on: app.reqOnly === "err"; onPicked: app.reqOnly = app.reqOnly === "err" ? "all" : "err" }
                                        Btn { visible: app.reqScope === "all"; icon: "refresh"; tip: app.tr("Quét lại log toàn máy", "Scan the host logs again"); onClicked: app.reqRefresh() }
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 8
                                        Spin { visible: app.reqLoading; size: 14 }
                                        Txt {
                                            Layout.fillWidth: true; elide: Text.ElideRight; size: 11
                                            color: app.reqErr !== "" ? app.logRed : app.muted
                                            text: app.reqErr !== "" ? app.reqErr
                                                : (app.reqScope === "all" ? app.tr("Toàn máy (journal + container, 1 giờ gần nhất) · ", "Whole host (journal + containers, last 1 h) · ") : app.tr("Log đang mở · ", "Open log · "))
                                                  + app.tr("quét ", "scanned ") + app.reqScanned + app.tr(" dòng · ", " lines · ") + app.reqView.length + app.tr(" request", " requests")
                                        }
                                    }
                                    Rectangle {
                                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 8; color: app.win; border.width: 1; border.color: app.line; clip: true
                                        ColumnLayout {
                                            anchors.fill: parent; spacing: 0
                                            THead {
                                                HCell { icon: "fingerprint"; text: app.tr("Loại", "Type"); w: 110 }
                                                HCell { icon: "tag"; text: "ID"; w: 260 }
                                                HCell { visible: app.reqScope === "all"; icon: "dns"; text: "Service"; w: 200 }
                                                HCell { icon: "error"; text: app.tr("Lỗi", "Errors"); w: 70 }
                                                HCell { icon: "functions"; text: app.tr("Tổng", "Total"); w: 70 }
                                                HCell { icon: "schedule"; text: app.tr("Gần nhất", "Latest"); w: 150 }
                                                HCell { icon: "notes"; text: app.tr("Dòng mẫu", "Sample line"); last: true }
                                            }
                                            Txt {
                                                visible: app.reqView.length === 0 && !app.reqLoading
                                                Layout.fillWidth: true; wrapMode: Text.Wrap; color: app.muted; size: 13
                                                leftPadding: 20; topPadding: 16
                                                text: app.reqScope === "all" && !app.reqLoaded ? app.tr("Đang chờ kết quả quét…", "Waiting for the scan…")
                                                    : app.tr("Không tìm thấy correlationId / traceId nào trong log.", "No correlationId / traceId found in the logs.")
                                            }
                                            ListView {
                                                id: reqList
                                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; boundsBehavior: Flickable.StopAtBounds
                                                model: app.reqView
                                                delegate: Item {
                                                    id: rrow
                                                    required property var modelData
                                                    width: ListView.view.width; height: 44
                                                    TRow {
                                                        anchors.fill: parent
                                                        Cell { w: 110; Pill { text: rrow.modelData.kind === "trace" ? "Trace" : "Correlation"; tone: rrow.modelData.kind === "trace" ? "busy" : "muted" } }
                                                        Cell { w: 260; Txt { anchors.verticalCenter: parent.verticalCenter; text: rrow.modelData.id; size: 12; font.family: "monospace"; elide: Text.ElideRight; width: parent.width - 16 } }
                                                        Cell { w: 200; visible: app.reqScope === "all"; Txt { anchors.verticalCenter: parent.verticalCenter; text: rrow.modelData.svcs.join(", "); size: 12; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                                        Cell { w: 70; Txt { anchors.verticalCenter: parent.verticalCenter; text: rrow.modelData.err; size: 13; bold: true; color: rrow.modelData.err > 0 ? app.logRed : app.muted } }
                                                        Cell { w: 70; Txt { anchors.verticalCenter: parent.verticalCenter; text: rrow.modelData.n; size: 12; color: app.muted } }
                                                        Cell { w: 150; Txt { anchors.verticalCenter: parent.verticalCenter; text: rrow.modelData.last !== "" ? rrow.modelData.last : "—"; size: 11; color: app.muted; elide: Text.ElideRight; width: parent.width - 16 } }
                                                        Cell { Txt { anchors.verticalCenter: parent.verticalCenter; text: app.maskSecrets(rrow.modelData.sample); size: 11; font.family: "monospace"; color: rrow.modelData.err > 0 ? app.logRed : app.fg; elide: Text.ElideRight; width: parent.width - 16 } }
                                                    }
                                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: app.reqPick(rrow.modelData.id) }
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: app.logTab === 0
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
                                        property bool pinned: true     // ở cuối: dòng mới tự cuộn theo; người dùng cuộn lên thì giữ vị trí
                                        property real savedY: 0
                                        onVisibleChanged: if (visible) pinned = true
                                        onMovementEnded: { pinned = atYEnd; savedY = contentY; }
                                        onModelChanged: posTimer.restart()
                                        Timer { id: posTimer; interval: 30; onTriggered: { if (lv.pinned) lv.positionViewAtEnd(); else lv.contentY = lv.savedY; } }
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
                                            Text { id: lt; x: 54; y: 2; width: parent.width - 62; textFormat: Text.PlainText; text: ln.modelData.t; color: ln.modelData.lv === "" ? app.fg : ln.lc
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
                                CfgSearch {
                                    Layout.fillWidth: true
                                    visible: !app.cfgLoading && app.cfgTab !== "unit" && app.cfgTab !== "json" && app.cfgTab !== "files"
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
                                        query: app.cfgQuery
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
                                                        onClicked: app.copyText(app.maskSecrets(app.cfgFileData?.text ?? ""), app.tr("Đã sao chép", "Copied"), true) }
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
        signal escaped
        function focusInput() { ti.forceActiveFocus(); }
        implicitHeight: 32; radius: 8; color: app.win; border.width: 1; border.color: ti.activeFocus ? app.accent : app.line
        TextInput {
            id: ti
            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; verticalAlignment: TextInput.AlignVCenter
            color: app.fg; font.pixelSize: 12; clip: true; selectionColor: app.accent; activeFocusOnTab: true
            onAccepted: fd.accepted()
            Keys.onEscapePressed: fd.escaped()
            Txt { visible: !fd.typed; anchors.verticalCenter: parent.verticalCenter; text: fd.hint; color: app.muted; size: 12 }
        }
    }
    // thiếu quyền: hiện lệnh cấp sudo không mật khẩu cho đúng các lệnh app dùng
    component PermCard: Rectangle {
        id: pc
        property string err
        property bool copied: false     // đã bấm copy lệnh cài: gợi ý Thử lại để app kiểm lại helper / quyền
        onVisibleChanged: if (!visible) copied = false
        Layout.fillWidth: true; implicitHeight: pcCol.implicitHeight + 32; radius: 12
        color: Qt.rgba(1, 0.62, 0.04, 0.07); border.width: 1; border.color: Qt.rgba(1, 0.62, 0.04, 0.4)
        ColumnLayout {
            id: pcCol; anchors.fill: parent; anchors.margins: 16; spacing: 10
            RowLayout { spacing: 8
                Sym { text: "lock"; size: 18; color: app.warn }
                Txt { text: app.tr("Cần quyền sudo trên VPS", "sudo access needed on the VPS"); size: 14; bold: true } }
            Txt { Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                text: app.tr("User ", "User ") + (app.info.user ?? "?") + (app.helperInstall
                    ? app.tr(" chưa được chạy các lệnh này mà không nhập mật khẩu. Chạy lệnh dưới MỘT LẦN trên VPS để cài helper của app (chỉ cho đúng những lệnh app cần, không cấp sudo toàn quyền):",
                        " cannot run these commands without a password. Run this ONCE on the VPS to install the app helper (only the commands the app needs, not full sudo):")
                    : app.tr(" chưa được chạy các lệnh này mà không nhập mật khẩu. Chạy đoạn dưới MỘT LẦN trên VPS để cấp quyền cho đúng những lệnh app cần (không cấp sudo toàn quyền):",
                        " cannot run these commands without a password. Run this ONCE on the VPS to allow exactly the commands the app needs (not full sudo):")) }
            // helper có rồi mà thao tác vẫn thiếu quyền (thẻ này đang hiện): không báo "đã cài" như thể xong việc
            RowLayout { visible: app.info.helper_ok === true; spacing: 6
                Sym { text: "info"; size: 16; color: app.warn }
                Txt { text: app.tr("Helper có trên VPS nhưng lệnh này vẫn bị từ chối: bấm Thử lại; vẫn lỗi thì chạy lại lệnh cài dưới (helper có thể đã cũ).",
                    "The helper is on the VPS but this command was still refused: press Retry; if it persists, re-run the install command below (the helper may be outdated).");
                    size: 12; color: app.warn; wrapMode: Text.Wrap; Layout.fillWidth: true } }
            // lệnh cài helper do VPS gửi về (không tin được): cảnh báo rõ chỗ chạy
            Rectangle {
                visible: app.helperInstall !== ""; Layout.fillWidth: true; implicitHeight: hiWarn.implicitHeight + 16; radius: 8
                color: Qt.rgba(1, 0.27, 0.23, 0.10); border.width: 1; border.color: app.danger
                Txt { id: hiWarn; anchors.left: parent.left; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; anchors.margins: 10
                    wrapMode: Text.Wrap; size: 12; bold: true; color: app.danger
                    text: app.tr("Lệnh này do VPS gửi về; chỉ chạy TRÊN VPS, trong phiên ssh tới đúng máy ", "This command was sent by the VPS; run it ONLY ON THE VPS, in an ssh session to the right machine ")
                        + app.curHost.host + app.tr(", không chạy trên máy này. Đọc kỹ trước khi chạy.", ", never on this computer. Read it before running it.") }
            }
            Txt { visible: app.permCmd === ""; Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.danger
                text: app.info.helper_install_err ? app.info.helper_install_err
                    : (app.tr("Không tạo được lệnh cấp quyền: tên user hoặc đường dẫn lệnh VPS gửi về không hợp lệ (", "Cannot build the sudo command: the user name or a tool path sent by the VPS is invalid (")
                    + JSON.stringify({ user: app.info.user ?? null, tools: app.tools }).slice(0, 300) + ").") }
            Rectangle {
                visible: app.permCmd !== ""
                Layout.fillWidth: true; implicitHeight: code.implicitHeight + 20; radius: 8; color: app.win; border.width: 1; border.color: app.line
                TextEdit { id: code; anchors.fill: parent; anchors.margins: 10; readOnly: true; selectByMouse: true; wrapMode: TextEdit.WrapAnywhere; textFormat: TextEdit.PlainText
                    text: app.permCmd; color: app.fg; font.family: "monospace"; font.pixelSize: 11; selectionColor: app.accent }
            }
            Txt { visible: app.helperInstall === "" && app.permCmd !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                text: app.tr("Ban IP, allow/deny và xoá rule cần cài helper của app. Lệnh dự phòng này vẫn có wildcard cho các thao tác đó, chỉ chạy khi chấp nhận.",
                    "Banning IPs and allow/deny/delete rules need the app helper. This fallback command still has wildcards for those actions; run it only if you accept that.") }
            Txt { visible: pc.copied; Layout.fillWidth: true; wrapMode: Text.Wrap; size: 12; color: app.muted
                text: app.tr("Đã chạy lệnh trên VPS? Bấm Thử lại để app nối lại và kiểm tra helper / quyền.", "Ran it on the VPS? Press Retry so the app reconnects and re-checks the helper / permissions.") }
            RowLayout { spacing: 8
                Btn { visible: app.permCmd !== ""; icon: "content_copy"; text: app.tr("Sao chép lệnh", "Copy command"); onClicked: { app.copyText(app.permCmd, app.tr("Đã sao chép", "Copied"), false); pc.copied = true; } }
                Btn { visible: pc.copied || app.info.helper_ok === true; primary: pc.copied; icon: "refresh"; text: app.tr("Thử lại", "Retry")
                    tip: app.tr("Nối lại (giữ dữ liệu) để nạp lại trạng thái helper", "Reconnect (keeping data) to reload the helper status"); onClicked: { pc.copied = false; app.retryNow(); } }
                Btn { visible: !app.helperInstall; icon: app.permWrite ? "edit" : "visibility"; text: app.permWrite ? app.tr("Quyền: xem + thao tác", "Access: view + actions") : app.tr("Quyền: chỉ xem", "Access: view only")
                    tip: app.tr("Đổi giữa chỉ xem hoặc xem kèm thao tác (allow/deny/ban/reload)", "Switch between view-only and view + actions"); onClicked: app.permWrite = !app.permWrite }
                Item { Layout.fillWidth: true }
                Txt { visible: pc.err !== ""; text: pc.err; size: 10; color: app.muted; elide: Text.ElideRight; Layout.maximumWidth: 360 }
            }
        }
    }
    // danh sách nhóm key-value: [{ title, items: [{ k, v }] }]
    // ô tìm trong popup cấu hình: lọc key/value của tab hiện tại (không lọc danh sách nền)
    component CfgSearch: Rectangle {
        implicitHeight: 32; radius: 8; color: app.card
        border.width: 1; border.color: csi.activeFocus ? app.accent : app.line
        RowLayout {
            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 8; spacing: 8
            Sym { text: "search"; size: 16; color: app.muted }
            TextInput {
                id: csi
                Layout.fillWidth: true; verticalAlignment: TextInput.AlignVCenter
                color: app.fg; font.pixelSize: 12; clip: true; selectionColor: app.accent; selectByMouse: true
                // giữ chữ đang gõ dở của bộ gõ (fcitx5) trong preeditText, giống FilterBox
                readonly property string typed: text + preeditText
                onTypedChanged: if (app.cfgQuery !== typed) app.cfgQuery = typed
                Keys.onEscapePressed: { Qt.inputMethod.reset(); text = ""; }
                Connections {
                    target: app
                    function onCfgQueryChanged(): void { if (csi.typed !== app.cfgQuery) csi.text = app.cfgQuery; }
                }
                Txt { visible: !csi.typed; anchors.verticalCenter: parent.verticalCenter; text: app.tr("Tìm biến, nhãn, giá trị…", "Search variables, labels, values…"); color: app.muted; size: 12 }
            }
            Sym { visible: csi.typed !== ""; text: "close"; size: 14; color: app.muted
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { Qt.inputMethod.reset(); csi.text = ""; } } }
        }
    }
    component PropGroups: Flickable {
        id: pg2
        property var groups: []
        property string tab
        property string query: ""
        // nhóm đã lọc theo query (khớp tên hoặc giá trị, không phân biệt hoa thường)
        readonly property var shownGroups: {
            const q = query.trim().toLowerCase();
            if (q === "") return groups;
            return groups.map(g => ({ title: g.title, items: g.items.filter(i => (i.k + " " + i.v).toLowerCase().includes(q)) })).filter(g => g.items.length > 0);
        }
        clip: true; contentHeight: pcol2.implicitHeight + 12; boundsBehavior: Flickable.StopAtBounds
        Txt { visible: pg2.shownGroups.length === 0; anchors.centerIn: parent; text: pg2.query !== "" ? app.tr("Không khớp", "No matches") : app.tr("Không có dữ liệu.", "No data."); color: app.muted; size: 12 }
        ColumnLayout {
            id: pcol2; width: parent.width; spacing: 12
            Repeater {
                model: pg2.shownGroups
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
                                    Text { x: 14; anchors.verticalCenter: parent.verticalCenter; width: 190; textFormat: Text.PlainText; text: modelData.k; color: app.muted; font.pixelSize: 12; elide: Text.ElideMiddle }
                                    Text { id: pv2; x: 214; width: parent.width - 228 - (it.canEye ? 64 : 34); anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText
                                        text: it.shown ? app.revealed[it.slot] : modelData.v; color: it.shown ? app.logYellow : app.fg
                                        font.family: "monospace"; font.pixelSize: 11; wrapMode: Text.WrapAnywhere }
                                    IconBtn { visible: it.canEye; x: parent.width - 66; anchors.verticalCenter: parent.verticalCenter; width: 28; height: 26; hot: true
                                        icon: it.shown ? "visibility_off" : "visibility"; busy: !!app.revealBusy[it.slot]
                                        tip: it.shown ? app.tr("Ẩn giá trị", "Hide value") : app.tr("Hiện giá trị (tự ẩn lại sau 30 giây)", "Show value (auto-hides after 30 s)")
                                        onClicked: app.toggleReveal(it.slot, it.cmd) }
                                    IconBtn { x: parent.width - 32; anchors.verticalCenter: parent.verticalCenter; width: 26; height: 26; hot: true
                                        icon: "content_copy"
                                        tip: app.tr("Sao chép biến (KEY=VALUE)", "Copy variable (KEY=VALUE)")
                                        onClicked: app.copyVar(it.slot, it.cmd, modelData.k, modelData.v) }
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
    component TabChip: Rectangle {
        id: tc
        property string label; property string icon: ""; property bool on: false
        signal picked
        implicitWidth: tcr.implicitWidth + 20; implicitHeight: 28; radius: 8
        color: on ? Qt.rgba(app.accent.r, app.accent.g, app.accent.b, 0.16) : "transparent"; border.width: 1; border.color: on ? app.accent : app.line
        Row {
            id: tcr; anchors.centerIn: parent; spacing: 6
            Sym { visible: tc.icon !== ""; text: tc.icon; size: 15; color: tc.on ? app.accent : app.muted; anchors.verticalCenter: parent.verticalCenter }
            Txt { text: tc.label; size: 12; bold: tc.on; color: tc.on ? app.fg : app.muted; anchors.verticalCenter: parent.verticalCenter }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tc.picked() }
    }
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
    // mặc định PlainText: phần lớn chữ là dữ liệu từ VPS (tên unit, container, log…), không để Text tự đoán là rich text
    component Txt: Text {
        property int size: 13
        property bool bold: false
        textFormat: Text.PlainText
        color: app.fg
        font.pixelSize: size
        font.weight: bold ? Font.DemiBold : Font.Normal
    }
    // chữ chỉ-đọc nhưng bôi đen / copy được (Ctrl+C, hoặc nhấp đúp để chọn từ). Không có elide: chữ dài bị cắt ở mép cột.
    component STxt: TextInput {
        property int size: 13
        property bool bold: false
        readOnly: true; selectByMouse: true; clip: true
        color: app.fg
        selectionColor: app.accent; selectedTextColor: "#fff"
        font.pixelSize: size
        font.weight: bold ? Font.DemiBold : Font.Normal
        cursorVisible: false
        cursorDelegate: Item { }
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
        function focusInput() { si.forceActiveFocus(); si.selectAll(); }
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
    // vòng đo tròn (kiểu widget): % ở giữa, nhãn và dòng phụ bên dưới
    component OnOff: Rectangle {
        id: oo
        property bool checked: false
        signal toggled
        implicitWidth: 38; implicitHeight: 22; radius: 11
        color: checked ? app.accent : (app.dark ? "#3a3a3d" : "#c9c9ce")
        Rectangle {
            width: 18; height: 18; radius: 9; color: "#ffffff"; y: 2
            x: oo.checked ? oo.width - width - 2 : 2
            Behavior on x { NumberAnimation { duration: 120 } }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: oo.toggled() }
    }
    component Ring: ColumnLayout {
        id: rg
        property real pct: 0
        property string label: ""
        property string sub: ""
        readonly property color tone: app.level(pct)
        spacing: 4
        onPctChanged: ringCv.requestPaint()
        onToneChanged: ringCv.requestPaint()
        Item {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 88; implicitHeight: 88
            Canvas {
                id: ringCv
                anchors.fill: parent
                onWidthChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    // vòng tròn kiểu ảnh: nền xám + cung tô màu theo phần trăm, % ở giữa
                    const cx = width / 2, cy = height / 2, r = Math.min(width, height) / 2 - 5;
                    ctx.lineWidth = 6; ctx.lineCap = "round";
                    ctx.strokeStyle = app.dark ? "#2a2a2e" : "#e3e3e8";
                    ctx.beginPath(); ctx.arc(cx, cy, r, 0, 2 * Math.PI); ctx.stroke();
                    ctx.strokeStyle = rg.tone;
                    ctx.beginPath(); ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.min(100, Math.max(0, rg.pct)) / 100); ctx.stroke();
                }
            }
            Txt { anchors.centerIn: parent; text: Math.round(rg.pct) + "%"; size: 18; bold: true; color: rg.tone }
        }
        Txt { Layout.alignment: Qt.AlignHCenter; text: rg.label; size: 12; bold: true; color: app.muted }
        Txt { Layout.alignment: Qt.AlignHCenter; Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: rg.sub; size: 11; color: app.muted; elide: Text.ElideRight }
    }
    // ô thông số nhỏ: nhãn mờ phía trên, giá trị đậm, dòng phụ tuỳ chọn
    component HwTile: ColumnLayout {
        id: ht
        property string label: ""
        property string value: ""
        property string sub: ""
        property color tone: app.fg
        property real pct: -1                 // 0–100: vẽ thanh bar bên dưới; -1 = không có số để vẽ
        Layout.fillWidth: true; spacing: 2
        Txt { text: ht.label; size: 11; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
        Txt { text: ht.value; size: 15; bold: true; color: ht.tone; Layout.fillWidth: true; elide: Text.ElideRight }
        Bar { visible: ht.pct >= 0; Layout.fillWidth: true; Layout.topMargin: 3; Layout.bottomMargin: 2; pct: Math.max(0, ht.pct); fillColor: ht.tone }
        Txt { visible: ht.sub !== ""; text: ht.sub; size: 10; color: app.muted; Layout.fillWidth: true; elide: Text.ElideRight }
    }
    component Bar: Rectangle {
        property real pct: 0
        implicitHeight: 6; radius: 3; color: app.dark ? "#101011" : "#e8e8ed"
        property color fillColor: app.level(pct)
        Rectangle { width: parent.width * Math.min(100, parent.pct) / 100; height: parent.height; radius: 3; color: parent.fillColor
            Behavior on width { NumberAnimation { duration: 400 } } }
    }
    // biểu đồ vùng realtime: lưới, nhãn trục, nhiều đường, rê chuột để xem giá trị
    component Chart: Item {
        id: ch
        property var series: []
        property real ceil: 0                 // 0 = tự co giãn
        property int span: 60                 // số mẫu hiển thị (60 mẫu x 2 s = 2 phút)
        property real step: 2                 // giây giữa hai mẫu (chú thích khi rê chuột)
        property string ago: app.tr("2 phút trước", "2 min ago")   // nhãn mép trái trục thời gian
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
                c.fillText(ch.ago, L, height - 3);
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
                    text: { const n = ch.series[0]?.data.length ?? 0; return app.agoText((n - 1 - ch.hi) * ch.step); }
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
        property int span: 60
        property real step: 2
        property string ago: app.tr("2 phút trước", "2 min ago")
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
            Chart { Layout.fillWidth: true; Layout.fillHeight: true; series: cc.series; ceil: cc.ceil; fmt: cc.fmt; span: cc.span; step: cc.step; ago: cc.ago }
        }
    }
}
