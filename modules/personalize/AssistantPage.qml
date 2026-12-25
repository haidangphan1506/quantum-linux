import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Trợ lý giọng nói: tình trạng cài đặt, cách nói chuyện, gọi tên và quyền điều khiển máy.
ColumnLayout {
    id: page
    spacing: 16

    readonly property var opt: Settings.assistant
    property bool checked_: false
    property bool hasVoice: false
    property bool hasClaude: false

    PageHero {
        icon: "graphic_eq"
        color: "#54C9B8"
        title: I18n.t("Asistente de Quantum")
        text: I18n.t("Pulsa Super+D y habla en vietnamita. La voz se procesa en este equipo; solo el texto se envía a Claude.")
    }

    // cài xong ở terminal rồi quay lại thì tự thấy
    Timer {
        interval: 3000
        repeat: true
        triggeredOnStart: true
        running: page.visible && !(page.hasVoice && page.hasClaude)
        onTriggered: check.running = true
    }
    Process {
        id: check
        command: ["sh", "-c",
            "d=\"${XDG_DATA_HOME:-$HOME/.local/share}/quantum/assistant\"; " +
            "[ -x \"$d/venv/bin/python\" ] && [ -d \"$d/models/vits-piper-vi_VN-vais1000-medium\" ] && echo voice; " +
            "PATH=\"$HOME/.local/bin:$PATH\" command -v claude >/dev/null && echo claude; true"]
        stdout: StdioCollector {
            onStreamFinished: {
                page.hasVoice = text.includes("voice");
                page.hasClaude = text.includes("claude");
                page.checked_ = true;
            }
        }
    }

    Group {
        title: I18n.t("Instalación")
        shown: page.checked_ && !(page.hasVoice && page.hasClaude)
        OptionRow {
            visible: !page.hasVoice
            title: I18n.t("Voces y reconocimiento en vietnamita")
            help: I18n.t("Descarga unos 130 MB, una sola vez.")
            PillButton { implicitHeight: 32; primary: true; text: I18n.t("Instalar"); onClicked: Assistant.install() }
        }
        OptionRow {
            visible: !page.hasClaude
            title: I18n.t("Falta el comando claude en este equipo.")
            help: I18n.t("Instala Claude Code, ábrelo una vez en la terminal e inicia sesión.")
            PillButton { implicitHeight: 32; text: I18n.t("Abrir la guía"); onClicked: Quickshell.execDetached(["xdg-open", "https://code.claude.com/docs"]) }
        }
    }

    Group {
        title: I18n.t("Conversación")
        help: I18n.t("Usa el mismo límite de 5 horas y 7 días que Claude Code.")
        OptionRow {
            title: I18n.t("Modelo")
            help: I18n.t("Haiku responde antes; Sonnet entiende mejor lo que se oye mal.")
            Segmented {
                options: [{ v: "sonnet", t: "Sonnet" }, { v: "haiku", t: "Haiku" }]
                value: page.opt.model
                onPicked: v => Assistant.setOption("model", v)
            }
        }
        OptionRow {
            title: I18n.t("Leer las respuestas en voz alta")
            Toggle { checked: page.opt.voice; onToggled: c => Assistant.setOption("voice", c) }
        }
        OptionRow {
            title: I18n.t("Velocidad de la voz")
            dim: !page.opt.voice
            Slider {
                from: 0.7; to: 1.6; step: 0.1
                value: page.opt.speed
                minText: I18n.t("Lenta")
                maxText: I18n.t("Rápida")
                onMoved: v => Assistant.setOption("speed", v)
            }
        }
    }

    Group {
        title: I18n.t("Manos libres")
        help: I18n.t("Lo que se oye sin la frase «Trợ lý ơi» se descarta en este equipo: no se guarda ni se envía. Se pausa al bloquear la pantalla y con poca batería.")
        OptionRow {
            title: I18n.t("Despertar al decir «Trợ lý ơi»")
            help: I18n.t("El micrófono queda abierto; la barra lo indica en naranja.")
            Toggle { checked: page.opt.wake; onToggled: c => Assistant.setWake(c) }
        }
        OptionRow {
            title: I18n.t("Conversación continua")
            help: I18n.t("Tras responder a tu voz, sigue escuchando unos segundos. Di «thôi» para terminar.")
            Toggle { checked: page.opt.follow; onToggled: c => Assistant.setOption("follow", c) }
        }
        OptionRow {
            title: I18n.t("Interrumpir hablando")
            help: I18n.t("Habla mientras responde y se calla. Desactívalo si la tele lo corta.")
            dim: !page.opt.voice
            Toggle { checked: page.opt.barge; onToggled: c => Assistant.setOption("barge", c) }
        }
    }

    Group {
        title: I18n.t("Controlar el equipo")
        help: I18n.t("Nunca puede leer archivos, ejecutar comandos, borrar nada ni apagar el equipo.")
        OptionRow {
            title: I18n.t("Permitir acciones")
            help: I18n.t("Volumen, brillo, música, abrir apps y ajustes, modo oscuro. Bloquear, apagar Wi-Fi o Bluetooth y el modo juego piden confirmación con el ratón.")
            Toggle { checked: page.opt.actions; onToggled: c => Assistant.setOption("actions", c) }
        }
    }
}
