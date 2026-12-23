pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Icon packs (welcome and Personalize → Colors and wallpaper). They come from the
// [quantum] repo: one not installed is downloaded when chosen (asks for the password).
// quantum-theme picks the variant (violet folders;
// dark or light) and reloads the desktop, because the shell takes its icons at startup.
Singleton {
    id: root

    readonly property var packs: [
        { id: "papirus", name: "Papirus", desc: I18n.t("The classic ones: clear and complete."), pkg: "papirus-icon-theme", size: "" },
        { id: "tela", name: "Tela", desc: I18n.t("Rounded and very colorful."), pkg: "tela-icon-theme", size: "19 MB" },
        { id: "fluent", name: "Fluent", desc: I18n.t("Like Windows 11."), pkg: "fluent-icon-theme", size: "11 MB" },
        { id: "whitesur", name: "WhiteSur", desc: I18n.t("Like macOS."), pkg: "whitesur-icon-theme", size: "10 MB" },
        { id: "colloid", name: "Colloid", desc: I18n.t("Flat, soft and modern."), pkg: "colloid-icon-theme", size: "21 MB" },
        { id: "candy", name: "Candy", desc: I18n.t("Neon gradients, for gamers."), pkg: "candy-icons-git", size: "2 MB" },
        { id: "mactahoe", name: "MacTahoe", desc: I18n.t("The macOS Tahoe ones."), pkg: "mactahoe-icon-theme", size: "" },
    ]
    readonly property string current: Settings.appearance.iconTheme || "papirus"
    property var installed: ({})
    property string installing: ""

    function preview(id: string): string {
        return Quickshell.shellDir + "/assets/icon-previews/" + id + "-" + "purple" + ".png";
    }
    function refresh(): void { check.running = true; }
    function choose(id: string): void {
        if (id === current || installing) return;
        const pk = packs.find(p => p.id === id);
        if (!pk) return;
        if (installed[id]) { Settings.set("appearance", "iconTheme", id); return; }
        installing = id;
        Quickshell.execDetached(["notify-send", "-a", "Quantum", "-i", "folder-download", I18n.t("Downloading icons ") + pk.name,
                                 I18n.t("It will ask for your password. The desktop reloads for a second when done.")]);
        install.command = ["pkexec", "pacman", "-S", "--needed", "--noconfirm", pk.pkg];
        install.running = true;
    }

    Component.onCompleted: refresh()
    Process {
        id: check
        // installed with pacman, or put by hand in ~/.local/share/icons or /usr/share/icons
        command: ["sh", "-c", "for x in papirus-icon-theme:Papirus mactahoe-icon-theme:MacTahoe tela-icon-theme:Tela fluent-icon-theme:Fluent whitesur-icon-theme:WhiteSur colloid-icon-theme:Colloid candy-icons-git:candy-icons; do " +
                  "p=${x%%:*}; d=${x#*:}; if pacman -Q $p >/dev/null 2>&1 || [ -e \"${XDG_DATA_HOME:-$HOME/.local/share}/icons/$d/index.theme\" ] || [ -e /usr/share/icons/$d/index.theme ]; then echo $p; fi; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.split("\n");
                const inst = {};
                for (const pk of root.packs) if (lines.includes(pk.pkg)) inst[pk.id] = true;
                root.installed = inst;
            }
        }
    }
    Process {
        id: install
        onExited: code => {
            const pk = root.packs.find(p => p.id === root.installing);
            if (code === 0 && pk) {
                const inst = Object.assign({}, root.installed); inst[pk.id] = true; root.installed = inst;
                Settings.set("appearance", "iconTheme", pk.id);
            } else if (pk) {
                Sounds.play("warning");
                Quickshell.execDetached(["notify-send", "-a", "Quantum", "-i", "dialog-warning", I18n.t("Could not download icons ") + pk.name,
                                         I18n.t("Check your internet and try again in Personalize → Colors and wallpaper.")]);
            }
            root.installing = "";
        }
    }
}
