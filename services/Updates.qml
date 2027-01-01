pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Avisa cuando hay actualizaciones. Los datos vienen del tema «updates» de quantumd, que usa
// checkupdates (copia aparte de la base de pacman: no toca el sistema ni pide contraseña) y
// revisa cada 3 días; el aviso de reinicio se lee allí mismo.
Singleton {
    id: root

    property int count: 0
    property int quantumCount: 0        // de ellas, cuántas son de Quantum
    property var list: []               // [{ name, from, to, quantum }]
    property bool checking: false
    property int notifiedFor: 0

    // ---- reinicio pendiente: el hook de pacman quantum-reboot.hook anota en /run qué se
    // actualizó (con quantum-update, la Tienda, yay o pacman). /run se borra al reiniciar.
    property var rebootPackages: []
    readonly property bool rebootNeeded: rebootPackages.length > 0
    property bool rebootAsk: false          // se muestra el aviso
    property double snoozedUntil: 0
    signal rebootPrompt()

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
    DaemonTopic {
        topic: "updates"
        onReceived: d => root.apply(d)
    }
    // Llega completo cada vez (lista, reinicio y si está buscando); aquí solo se decide el aviso
    function apply(d: var): void {
        const pk = d.rebootPackages ?? [];
        const had = root.rebootPackages.length;
        root.rebootPackages = pk;
        if (pk.length > had && Date.now() >= root.snoozedUntil) root.rebootAsk = true;
        root.checking = d.checking === true;
        root.list = d.list ?? [];
        root.quantumCount = d.quantumCount ?? 0;
        root.count = d.count ?? 0;
        if (root.count > 0 && root.count !== root.notifiedFor && !root.checking) {
            root.notifiedFor = root.count;
            const extra = root.quantumCount > 0 ? I18n.t(", con ") + root.quantumCount + I18n.t(" mejoras de Quantum") : "";
            // ícono PNG propio (no uno SVG del tema): evita el crash de QtSvg
            Quickshell.execDetached(["notify-send", "-a", "Quantum Linux", "-i", Quickshell.shellDir + "/assets/system-software-update.png",
                                     I18n.t("Hay ") + root.count + I18n.t(" actualizaciones") + extra,
                                     I18n.t("Toca el ícono de actualizaciones en la barra para instalarlas.")]);
        }
    }
    Timer {     // «Más tarde»: vuelve a preguntar a las 2 horas
        interval: 60000; running: root.rebootNeeded && !root.rebootAsk; repeat: true
        onTriggered: if (Date.now() >= root.snoozedUntil) root.rebootAsk = true
    }

    // Pide a quantumd una revisión ahora (la de cada 3 días la hace el propio daemon)
    function check(): void {
        checking = true;
        Daemon.call("updates", "check", null, null);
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
        onExited: { root.selected = ({}); root.check(); }
    }

    // quantum-update avisa al terminar: qs -c quantum ipc call updates check
    IpcHandler {
        target: "updates"
        function check(): void { root.check(); }
        function rebootPrompt(): void { root.rebootAsk = true; }
    }

}
