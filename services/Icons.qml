pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Paquetes de íconos (bienvenida y Personalizar → Colores y fondo). Vienen del repo
// [quantum]: el que no está instalado se descarga al elegirlo (pide la contraseña).
// quantum-theme elige la variante (carpetas violetas;
// oscura o clara) y recarga el escritorio, porque el shell toma sus íconos al arrancar.
Singleton {
    id: root

    readonly property var packs: [
        { id: "papirus", name: "Papirus", desc: I18n.t("Los de siempre: claros y completos."), pkg: "papirus-icon-theme", dir: "Papirus", size: "" },
        { id: "tela", name: "Tela", desc: I18n.t("Redondeados y muy coloridos."), pkg: "tela-icon-theme", dir: "Tela", size: "19 MB" },
        { id: "fluent", name: "Fluent", desc: I18n.t("Como Windows 11."), pkg: "fluent-icon-theme", dir: "Fluent", size: "11 MB" },
        { id: "whitesur", name: "WhiteSur", desc: I18n.t("Como macOS."), pkg: "whitesur-icon-theme", dir: "WhiteSur", size: "10 MB" },
        { id: "colloid", name: "Colloid", desc: I18n.t("Planos, suaves y modernos."), pkg: "colloid-icon-theme", dir: "Colloid", size: "21 MB" },
        { id: "candy", name: "Candy", desc: I18n.t("Degradados de neón, para gamers."), pkg: "candy-icons-git", dir: "candy-icons", size: "2 MB" },
        { id: "mactahoe", name: "MacTahoe", desc: I18n.t("Los de macOS Tahoe."), pkg: "mactahoe-icon-theme", dir: "MacTahoe", size: "" },
    ]
    readonly property string current: Settings.appearance.iconTheme || "papirus"
    property var installed: ({})
    property string installing: ""

    function preview(id: string): string {
        return Quickshell.shellDir + "/assets/icon-previews/" + id + "-" + "purple" + ".png";
    }
    // Qué paquetes están instalados lo dice quantumd (base de pacman o carpeta de iconos)
    function refresh(): void {
        Daemon.call("info", "icon_packs", { packs: packs.map(p => ({ pkg: p.pkg, dir: p.dir })) }, (r, err) => {
            if (err || !Array.isArray(r)) return;
            const inst = {};
            for (const pk of packs) if (r.includes(pk.pkg)) inst[pk.id] = true;
            installed = inst;
        });
    }
    function choose(id: string): void {
        if (id === current || installing) return;
        const pk = packs.find(p => p.id === id);
        if (!pk) return;
        if (installed[id]) { Settings.set("appearance", "iconTheme", id); return; }
        installing = id;
        Quickshell.execDetached(["notify-send", "-a", "Quantum", "-i", "folder-download", I18n.t("Descargando los íconos ") + pk.name,
                                 I18n.t("Te pedirá tu contraseña. El escritorio se recarga un segundo al terminar.")]);
        install.command = ["pkexec", "pacman", "-S", "--needed", "--noconfirm", pk.pkg];
        install.running = true;
    }

    Component.onCompleted: refresh()
    Process {
        id: install
        onExited: code => {
            const pk = root.packs.find(p => p.id === root.installing);
            if (code === 0 && pk) {
                const inst = Object.assign({}, root.installed); inst[pk.id] = true; root.installed = inst;
                Settings.set("appearance", "iconTheme", pk.id);
            } else if (pk) {
                Sounds.play("warning");
                Quickshell.execDetached(["notify-send", "-a", "Quantum", "-i", "dialog-warning", I18n.t("No se pudieron descargar los íconos ") + pk.name,
                                         I18n.t("Revisa tu internet e inténtalo de nuevo en Personalizar → Colores y fondo.")]);
            }
            root.installing = "";
        }
    }
}
