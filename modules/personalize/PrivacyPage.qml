import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Privacidad y seguridad: estado del equipo, micrófono, historiales y tiempo de uso.
ColumnLayout {
    id: page
    spacing: 16

    property var state: ({})

    Component.onCompleted: probe.running = true
    Process {
        id: probe
        command: ["sh", "-c",
            "lsblk -rno FSTYPE | grep -qx crypto_LUKS && echo 'luks 1' || echo 'luks 0'\n"
            + "f=$(ls /sys/firmware/efi/efivars/SecureBoot-* 2>/dev/null | head -1); [ -n \"$f\" ] && echo \"secure $(od -An -tu1 -j4 -N1 \"$f\" | tr -d ' ')\"\n"
            + "echo \"mic $(pactl list short source-outputs 2>/dev/null | wc -l)\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const o = {};
                for (const l of text.split("\n")) {
                    const p = l.split(" ");
                    if (p.length === 2) o[p[0]] = Number(p[1]);
                }
                page.state = o;
            }
        }
    }
    function done(msg: string, cmd: string): void {
        Quickshell.execDetached(["sh", "-c", cmd + " && notify-send -a Quantum \"$1\"", "sh", msg]);
    }

    Group {
        title: I18n.t("Seguridad")
        OptionRow {
            title: I18n.t("Cifrado del disco (LUKS)")
            help: I18n.t("Solo se puede activar al instalar el sistema.")
            icon: "encrypted"; iconColor: "#007AFF"
            Txt { text: page.state.luks === 1 ? I18n.t("Activado") : I18n.t("Desactivado"); color: Theme.fgMuted }
        }
        OptionRow {
            title: I18n.t("Arranque seguro")
            icon: "verified_user"; iconColor: "#34C759"
            Txt { text: page.state.secure === 1 ? I18n.t("Activado") : page.state.secure === 0 ? I18n.t("Desactivado") : "—"; color: Theme.fgMuted }
        }
        NavRow {
            title: I18n.t("Bloqueo automático")
            icon: "lock"; iconColor: "#3A3A3C"
            onClicked: Shell.settingsGo("lock")
        }
    }

    Group {
        title: I18n.t("Micrófono")
        OptionRow {
            title: I18n.t("Apps usando el micrófono ahora")
            icon: "mic"; iconColor: "#FF9500"
            Txt { text: String(page.state.mic ?? "—"); color: Theme.fgMuted }
        }
        OptionRow {
            title: I18n.t("Escuchar para despertar al asistente")
            Toggle { checked: Settings.assistant.wake; onToggled: c => Settings.set("assistant", "wake", c) }
        }
    }

    Group {
        title: I18n.t("Historial")
        OptionRow {
            title: I18n.t("Historial del portapapeles")
            PillButton { text: I18n.t("Borrar"); implicitHeight: 28; onClicked: page.done(I18n.t("Historial borrado"), "cliphist wipe") }
        }
        OptionRow {
            title: I18n.t("Archivos recientes")
            PillButton { text: I18n.t("Borrar"); implicitHeight: 28; onClicked: page.done(I18n.t("Historial borrado"), "rm -f \"${XDG_DATA_HOME:-$HOME/.local/share}/recently-used.xbel\"") }
        }
        OptionRow {
            title: I18n.t("Registrar el tiempo de uso")
            help: I18n.t("Cuánto usas cada app. Se guarda solo en este equipo, 30 días.")
            Toggle { checked: Settings.privacy.screenTime; onToggled: c => Settings.set("privacy", "screenTime", c) }
        }
    }
}
