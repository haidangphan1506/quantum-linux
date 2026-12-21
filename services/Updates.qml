pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Avisa cuando hay actualizaciones. Usa checkupdates (copia aparte de la base de
// pacman: no toca el sistema ni pide contraseña) y revisa cada 3 días.
Singleton {
    id: root

    property int count: 0
    property int quantumCount: 0        // de ellas, cuántas son de Quantum
    property var list: []               // [{ name, from, to, quantum }]
    property bool checking: false
    property int notifiedFor: 0

    // ---- reinicio pendiente: el hook de pacman quantum-reboot.hook anota en /run qué se
    // actualizó (con quantum-update, la Tienda, yay o pacman). /run se borra al reiniciar.
    readonly property string rebootFile: Quickshell.env("QUANTUM_REBOOT_FILE") || "/run/quantum/reboot-required"
    property var rebootPackages: []
    readonly property bool rebootNeeded: rebootPackages.length > 0
    property bool rebootAsk: false          // se muestra el aviso
    property double snoozedUntil: 0
    signal rebootPrompt()

    function checkReboot(): void { if (!rebootProc.running) rebootProc.running = true; }
    function snoozeReboot(): void { rebootAsk = false; snoozedUntil = Date.now() + 2 * 3600 * 1000; }
    function reboot(): void { Quickshell.execDetached(["systemctl", "reboot"]); }

    // Nombres que entiende cualquiera, para el aviso
    function friendly(): string {
        const names = { "linux-zen": I18n.t("el kernel"), "linux": I18n.t("el kernel"), "mesa": I18n.t("los drivers de video"), "nvidia-open-dkms": I18n.t("el driver de NVIDIA"),
                        "quantum-shell": I18n.t("el escritorio"), "wayfire": I18n.t("el gestor de ventanas"), "systemd": I18n.t("el sistema base"),
                        "glibc": I18n.t("el sistema base"), "firefox": "Firefox", "steam": "Steam" };
        const out = [];
        for (const p of rebootPackages) {
            const n = names[p] ?? (p.startsWith("quantum-") ? I18n.t("las apps de Quantum") : null);
            if (n && !out.includes(n)) out.push(n);
            if (out.length >= 3) break;
        }
        return out.length ? out.join(", ") : "";
    }
    Timer { interval: 15000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.checkReboot() }
    Timer {     // «Más tarde»: vuelve a preguntar a las 2 horas
        interval: 60000; running: root.rebootNeeded && !root.rebootAsk; repeat: true
        onTriggered: if (Date.now() >= root.snoozedUntil) root.rebootAsk = true
    }
    Process {
        id: rebootProc
        command: ["cat", root.rebootFile]
        stdout: StdioCollector {
            onStreamFinished: {
                const pk = text.split("\n").map(l => l.trim()).filter(l => l !== "");
                const had = root.rebootPackages.length;
                root.rebootPackages = pk;
                if (pk.length > had && Date.now() >= root.snoozedUntil) root.rebootAsk = true;
            }
        }
    }

    function check(): void {
        if (!proc.running) {
            checking = true;
            proc.running = true;
        }
    }

    // Abre una terminal con paru / pacman (solo Arch + Hyprland + Caelestia, sin quantum-update).
    // Al terminar el comando se vuelve a revisar solo (IPC inmediato + al cerrarse la terminal).
    function update(): void {
        if (updateProc.running) return;
        updateProc.pkgArg = "";
        updateProc.running = true;
    }
    // Chọn từng gói để cập nhật (không cập nhật tất cả)
    property var selected: ({})         // { tên: true }
    readonly property int selectedCount: Object.keys(selected).length
    function isSelected(name: string): bool { return selected[name] === true; }
    function toggle(name: string): void {
        const s = Object.assign({}, selected);
        if (s[name]) delete s[name]; else s[name] = true;
        selected = s;
    }
    function selectAll(on: bool): void {
        const s = {};
        if (on) for (const it of list) s[it.name] = true;
        selected = s;
    }
    function updateSelected(): void {
        if (updateProc.running || selectedCount === 0) return;
        updateProc.pkgArg = Object.keys(selected).join(" ");
        updateProc.running = true;
    }
    // Tiến trình từng gói (scripts/install-progress.py ghi file, xem InstallProgress.qml).
    // «script» giả lập TTY để pacman vẫn in thanh tải xuống; terminal vẫn thấy đầy đủ.
    readonly property string progressFile: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quantum/install-progress.json"
    property var progress: ({ active: false, total: 0, done: 0, percent: 0, packages: [], log: [] })
    readonly property bool installing: progress.active === true
    FileView {
        path: root.progressFile
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { root.progress = JSON.parse(text()); } catch (e) { }
        }
    }

    // Chạy nền, không mở terminal: toàn bộ tiến trình hiện trong popup (InstallPopup.qml).
    // --noconfirm: không hỏi Y/n; --skipreview: bỏ bước xem PKGBUILD của AUR;
    // mật khẩu hỏi qua hộp thoại polkit (pkexec) thay vì sudo trong terminal.
    Process {
        id: updateProc
        property string pkgArg: ""      // vacío = cập nhật tất cả; có tên = chỉ các gói đó
        command: ["bash", "-c",
            "set -o pipefail; " +
            "if [ -n \"$2\" ]; then read -ra P <<< \"$2\"; ARGS=\"-S --needed $(printf '%q ' \"${P[@]}\")\"; else ARGS='-Syu'; fi; " +
            "if command -v paru >/dev/null; then C=\"paru --sudo pkexec --noconfirm --skipreview $ARGS\"; else C=\"pkexec pacman --noconfirm $ARGS\"; fi; " +
            "script -qfec \"$C\" /dev/null | python3 \"$1\"; rc=$?; " +
            "[ $rc -ne 0 ] && notify-send -u critical -a 'Quantum Linux' 'Cập nhật không thành công' 'Chạy lại hoặc kiểm tra bằng: paru -Syu'; exit $rc",
            "bash", Quickshell.shellDir + "/scripts/install-progress.py", pkgArg]
        onExited: { root.selected = ({}); root.check(); root.checkReboot(); }
    }

    // primera revisión 2 min después de iniciar sesión, luego cada 3 días
    Timer { interval: 120000; running: true; onTriggered: root.check() }
    Timer { interval: 3 * 24 * 3600 * 1000; running: true; repeat: true; onTriggered: root.check() }

    // quantum-update avisa al terminar: qs -c quantum ipc call updates check
    IpcHandler {
        target: "updates"
        function check(): void { root.check(); root.checkReboot(); }
        function rebootPrompt(): void { root.rebootAsk = true; }
    }

    Process {
        id: proc
        // repo chính thức (checkupdates) + AUR (paru -Qua, không cần sudo)
        command: ["sh", "-c", "checkupdates 2>/dev/null; if command -v paru >/dev/null; then paru -Qua 2>/dev/null; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                const quantum = {};
                const items = [];
                for (const line of text.split("\n")) {
                    if (line.startsWith("#")) { quantum[line.slice(1)] = true; continue; }
                    const m = line.match(/^(\S+) (\S+) -> (\S+)/);
                    if (m && !items.some(i => i.name === m[1])) items.push({ name: m[1], from: m[2], to: m[3] });
                }
                for (const it of items) it.quantum = !!quantum[it.name];
                items.sort((a, b) => (b.quantum - a.quantum) || a.name.localeCompare(b.name));
                root.list = items;
                root.count = items.length;
                root.quantumCount = items.filter(i => i.quantum).length;
                root.checking = false;
                if (root.count > 0 && root.count !== root.notifiedFor) {
                    root.notifiedFor = root.count;
                    const extra = root.quantumCount > 0 ? I18n.t(", con ") + root.quantumCount + I18n.t(" mejoras de Quantum") : "";
                    // ícono PNG propio (no uno SVG del tema): evita el crash de QtSvg
                    Quickshell.execDetached(["notify-send", "-a", "Quantum Linux", "-i", Quickshell.shellDir + "/assets/system-software-update.png",
                                             I18n.t("Hay ") + root.count + I18n.t(" actualizaciones") + extra,
                                             I18n.t("Toca el ícono de actualizaciones en la barra para instalarlas.")]);
                }
            }
        }
    }
}
