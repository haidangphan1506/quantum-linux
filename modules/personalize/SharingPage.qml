import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Compartir: nombre del equipo, inicio de sesión remoto (SSH), enviar archivos a otros
// dispositivos (LocalSend, como AirDrop) y conectar el teléfono (KDE Connect).
ColumnLayout {
    id: page
    spacing: 16

    property var state: ({})

    function load(): void { probe.running = true; }
    Component.onCompleted: load()
    Process {
        id: probe
        command: ["sh", "-c",
            "echo \"host $(uname -n)\"; echo \"ssh $(systemctl is-active sshd 2>/dev/null)\"\n"
            + "for c in localsend kdeconnect-app; do command -v $c >/dev/null && echo \"$c yes\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const o = {};
                for (const l of text.split("\n")) {
                    const i = l.indexOf(" ");
                    if (i > 0) o[l.slice(0, i)] = l.slice(i + 1);
                }
                page.state = o;
            }
        }
    }
    // pkexec pide la contraseña con el agente de polkit
    Process { id: admin; onExited: page.load() }
    function asAdmin(args: var): void { admin.command = ["pkexec"].concat(args); admin.running = true; }

    Group {
        title: I18n.t("Este equipo")
        OptionRow {
            title: I18n.t("Nombre")
            help: I18n.t("Letras, números y guiones.")
            RowLayout {
                spacing: 8
                Field { id: host; implicitWidth: 200; text: page.state.host ?? ""; onAccepted: rename.clicked() }
                PillButton {
                    id: rename
                    text: I18n.t("Cambiar")
                    implicitHeight: 28
                    enabled_: /^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/.test(host.text) && host.text !== page.state.host
                    onClicked: page.asAdmin(["hostnamectl", "set-hostname", host.text])
                }
            }
        }
        OptionRow {
            title: I18n.t("Inicio de sesión remoto (SSH)")
            help: I18n.t("Permite entrar en este equipo desde otro con tu usuario y contraseña.")
            icon: "terminal"; iconColor: "#8E8E93"
            Toggle {
                checked: page.state.ssh === "active"
                onToggled: c => page.asAdmin(["systemctl", c ? "enable" : "disable", "--now", "sshd"])
            }
        }
    }

    Group {
        title: I18n.t("Otros dispositivos")
        Repeater {
            model: [
                { cmd: "localsend", t: "LocalSend", h: I18n.t("Envía archivos a teléfonos y equipos cercanos, como AirDrop."), i: "share" },
                { cmd: "kdeconnect-app", t: "KDE Connect", h: I18n.t("Notificaciones, portapapeles y archivos con tu teléfono."), i: "smartphone" },
            ]
            OptionRow {
                required property var modelData
                title: modelData.t
                help: modelData.h + (page.state[modelData.cmd] ? "" : " " + I18n.t("No está instalado."))
                icon: modelData.i; iconColor: "#007AFF"
                PillButton {
                    text: I18n.t("Abrir")
                    implicitHeight: 28
                    enabled_: !!page.state[modelData.cmd]
                    onClicked: Quickshell.execDetached([modelData.cmd])
                }
            }
        }
    }
}
