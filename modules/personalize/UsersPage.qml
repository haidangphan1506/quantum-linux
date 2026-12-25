import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Usuarios y grupos: las cuentas del equipo, contraseña, foto y crear una cuenta.
// Lo que necesita privilegios se hace en una terminal, a la vista.
ColumnLayout {
    id: page
    spacing: 16

    readonly property string me: Quickshell.env("USER") ?? ""
    property var users: []

    function load(): void { list.running = true; }
    Component.onCompleted: load()
    Process {
        id: list
        command: ["sh", "-c", "getent passwd | awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1 \"\\t\" $5}' | while IFS=\"$(printf '\\t')\" read -r u g; do printf '%s\\t%s\\t%s\\n' \"$u\" \"${g%%,*}\" \"$(id -nG \"$u\")\"; done"]
        stdout: StdioCollector {
            onStreamFinished: page.users = text.split("\n").filter(l => l).map(l => {
                const p = l.split("\t");
                return { name: p[0], full: p[1], groups: (p[2] ?? "").split(" ") };
            })
        }
    }
    function terminal(script: string): void {
        Quickshell.execDetached(["kitty", "sh", "-c", script + "; printf '\\nEnter…'; read _"]);
    }

    Group {
        title: I18n.t("Cuentas")
        Repeater {
            model: page.users
            OptionRow {
                required property var modelData
                title: (modelData.full || modelData.name) + (modelData.name === page.me ? " (" + I18n.t("tú") + ")" : "")
                help: modelData.name + " · " + (modelData.groups.includes("wheel") ? I18n.t("Administrador") : I18n.t("Estándar"))
                icon: "person"
                iconColor: "#007AFF"
                PillButton {
                    visible: modelData.name === page.me
                    text: I18n.t("Cambiar contraseña…")
                    implicitHeight: 28
                    onClicked: page.terminal("passwd")
                }
            }
        }
    }

    Group {
        title: I18n.t("Tu foto")
        help: I18n.t("Se usa en la pantalla de bloqueo.")
        OptionRow {
            title: I18n.t("Imagen")
            RowLayout {
                spacing: 8
                Field { id: photo; placeholder: "~/Pictures/foto.png"; onAccepted: setPhoto.clicked() }
                PillButton {
                    id: setPhoto
                    text: I18n.t("Usar")
                    implicitHeight: 28
                    enabled_: photo.text.trim() !== ""
                    onClicked: Quickshell.execDetached(["sh", "-c",
                        "f=\"$1\"; case $f in '~/'*) f=\"$HOME/${f#??}\";; esac; [ -f \"$f\" ] && cp -- \"$f\" \"$HOME/.face\" && notify-send -a Quantum \"$2\"",
                        "sh", photo.text.trim(), I18n.t("Foto actualizada")])
                }
            }
        }
    }

    Group {
        help: I18n.t("Se abre una terminal y pide la contraseña de administrador.")
        OptionRow {
            title: I18n.t("Crear una cuenta")
            icon: "person_add"
            iconColor: "#34C759"
            PillButton {
                text: I18n.t("Crear…")
                implicitHeight: 28
                onClicked: page.terminal("printf 'User: '; read u; [ -n \"$u\" ] && sudo useradd -m \"$u\" && sudo passwd \"$u\"")
            }
        }
        OptionRow {
            title: I18n.t("Actualizar la lista")
            PillButton { text: I18n.t("Volver a leer"); implicitHeight: 28; onClicked: page.load() }
        }
    }
}
