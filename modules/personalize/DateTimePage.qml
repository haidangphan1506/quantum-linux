import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// General → Fecha y hora (como en macOS): hora automática (NTP), zona horaria y
// formato de 24 horas. Los cambios del sistema piden la contraseña (polkit).
ColumnLayout {
    id: page
    spacing: 16

    property string tz: ""
    property bool ntp: true
    property bool synced: false
    property var zones: []

    readonly property var helper: ["sh", Quickshell.shellDir + "/scripts/rust-run.sh", "quantum-helper", "datetime"]
    function read(): void { show.running = true; }
    Component.onCompleted: { read(); list.running = true; }

    Process {
        id: show
        command: page.helper
        stdout: StdioCollector {
            onStreamFinished: {
                if (!text) return;
                const d = JSON.parse(text);
                page.tz = d.timezone;
                page.ntp = d.ntp;
                page.synced = d.synced;
            }
        }
    }
    Process {
        id: list
        command: page.helper.concat(["zones"])
        stdout: StdioCollector { onStreamFinished: page.zones = JSON.parse(text || "[]").map(z => ({ v: z, t: z.replace(/_/g, " ") })) }
    }
    Process { id: setter; onExited: page.read() }
    function set(args: var): void { setter.command = helper.concat(args); setter.running = true; }

    SystemClock { id: clock; precision: SystemClock.Seconds }

    Group {
        OptionRow {
            title: I18n.t("Ajustar fecha y hora automáticamente")
            help: page.ntp ? (page.synced ? I18n.t("Sincronizada por internet.") : I18n.t("Esperando la sincronización…")) : ""
            Toggle { checked: page.ntp; onToggled: c => page.set(["ntp", c ? "true" : "false"]) }
        }
        OptionRow {
            title: I18n.t("Fecha y hora")
            Txt {
                text: clock.date.toLocaleDateString(I18n.locale, I18n.longDate) + "   " + Qt.formatTime(clock.date, Settings.clock.format24h ? "HH:mm:ss" : "h:mm:ss AP")
                color: Theme.fgMuted
            }
        }
    }

    Group {
        OptionRow {
            title: I18n.t("Zona horaria")
            Choice {
                options: page.zones
                value: page.tz
                placeholder: page.tz || "—"
                onPicked: v => page.set(["zone", v])
            }
        }
        OptionRow {
            title: I18n.t("Formato de 24 horas")
            Toggle { checked: Settings.clock.format24h; onToggled: c => Settings.set("clock", "format24h", c) }
        }
    }
}
