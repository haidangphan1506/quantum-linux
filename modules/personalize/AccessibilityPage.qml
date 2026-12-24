import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// Accesibilidad: visión (texto, puntero, transparencia, movimiento, grises), zoom y lector.
ColumnLayout {
    id: page
    spacing: 16

    Group {
        title: I18n.t("Visión")
        OptionRow {
            title: I18n.t("Tamaño del texto")
            Slider {
                implicitWidth: 240
                from: 0.85; to: 1.5; step: 0.05
                value: Settings.appearance.textScale
                text: Math.round(_shown * 100) + "%"
                onMoved: v => Settings.set("appearance", "textScale", v)
            }
        }
        OptionRow {
            title: I18n.t("Tamaño del puntero")
            Slider {
                implicitWidth: 240
                from: 24; to: 64; step: 8
                value: Settings.mouse.cursorSize
                text: Math.round(_shown) + " px"
                onMoved: v => Settings.set("mouse", "cursorSize", Math.round(v))
            }
        }
        OptionRow {
            title: I18n.t("Reducir movimiento")
            Toggle {
                checked: Settings.windows.animations === "none"
                onToggled: c => Settings.set("windows", "animations", c ? "none" : "normal")
            }
        }
        OptionRow {
            title: I18n.t("Reducir transparencia")
            Toggle {
                checked: !Settings.appearance.liquid && !Settings.appearance.blur
                onToggled: c => Settings.setMany({ appearance: { liquid: !c, blur: !c, panelOpacity: c ? 1.0 : 0.86 } })
            }
        }
        OptionRow {
            title: I18n.t("Escala de grises")
            Toggle {
                checked: Settings.display.saturation === 0
                onToggled: c => Settings.set("display", "saturation", c ? 0 : 1)
            }
        }
    }

    Group {
        title: I18n.t("Zoom")
        help: I18n.t("Amplía la pantalla alrededor del puntero.")
        OptionRow { title: I18n.t("Acercar"); Txt { text: "Super + Alt + ="; color: Theme.fgMuted } }
        OptionRow { title: I18n.t("Alejar"); Txt { text: "Super + Alt + -"; color: Theme.fgMuted } }
    }

    Group {
        title: I18n.t("Lector de pantalla")
        OptionRow {
            title: "Orca"
            help: I18n.t("Lee en voz alta lo que hay en las aplicaciones.")
            PillButton {
                text: I18n.t("Activar o desactivar")
                implicitHeight: 28
                onClicked: Quickshell.execDetached(["sh", "-c",
                    "if pkill -x orca; then exit 0; elif command -v orca >/dev/null; then exec orca; else notify-send -a Quantum Orca \"$1\"; fi",
                    "sh", I18n.t("No está instalado (paquete orca).")])
            }
        }
    }
}
