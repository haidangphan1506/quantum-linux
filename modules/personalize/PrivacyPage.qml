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
        command: ["sh", Quickshell.shellDir + "/scripts/rust-run.sh", "quantum-helper", "privacy"]
        stdout: StdioCollector { onStreamFinished: if (text) page.state = JSON.parse(text) }
    }
    readonly property string recentFile: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/recently-used.xbel"
    // el aviso solo sale si la orden terminó bien
    Process {
        id: clearer
        onExited: code => { if (code === 0) Quickshell.execDetached(["notify-send", "-a", "Quantum", I18n.t("Historial borrado")]); }
    }
    function clear(command: var): void { clearer.command = command; clearer.running = true; }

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
            PillButton { text: I18n.t("Borrar"); implicitHeight: 28; onClicked: page.clear(["cliphist", "wipe"]) }
        }
        OptionRow {
            title: I18n.t("Archivos recientes")
            PillButton { text: I18n.t("Borrar"); implicitHeight: 28; onClicked: page.clear(["rm", "-f", "--", page.recentFile]) }
        }
        OptionRow {
            title: I18n.t("Registrar el tiempo de uso")
            help: I18n.t("Cuánto usas cada app. Se guarda solo en este equipo, 30 días.")
            Toggle { checked: Settings.privacy.screenTime; onToggled: c => Settings.set("privacy", "screenTime", c) }
        }
    }
}
