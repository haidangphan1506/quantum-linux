import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// General → Language & Region (as in macOS): Quantum preferred language, sample
// date and time format, system language (locale) and input method.
ColumnLayout {
    id: page
    spacing: 16

    property string sysLang: ""
    Component.onCompleted: loc.running = true
    Process {
        id: loc
        command: ["sh", "-c", "localectl status | sed -n 's/.*LANG=//p' | head -1"]
        stdout: StdioCollector { onStreamFinished: page.sysLang = text.trim() }
    }
    SystemClock { id: clock; precision: SystemClock.Minutes }

    Group {
        title: I18n.t("Preferred Languages")
        help: I18n.t("The language of the bar, menus, panels and this window. Applies instantly.")
        Repeater {
            model: I18n.languages
            OptionRow {
                id: lr
                required property var modelData
                required property int index
                readonly property bool on: I18n.lang === modelData.v
                title: modelData.t
                help: on ? I18n.t("Primary") : ""
                MouseArea {
                    parent: lr
                    z: -1
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: I18n.setLang(lr.modelData.v)
                }
                Icon { visible: lr.on; text: "check"; size: 20; color: "#007aff" }
            }
        }
    }

    Group {
        title: I18n.t("Region")
        OptionRow {
            title: I18n.t("Date format")
            Txt { text: clock.date.toLocaleDateString(I18n.locale, I18n.dayMonth) + ", " + clock.date.getFullYear(); color: Theme.fgMuted }
        }
        OptionRow {
            title: I18n.t("Time format")
            Segmented {
                options: [{ v: true, t: "24h" }, { v: false, t: "12h" }]
                value: Settings.clock.format24h
                onPicked: v => Settings.set("clock", "format24h", v)
            }
        }
        OptionRow {
            title: I18n.t("First day of week")
            Txt { text: I18n.t("Monday"); color: Theme.fgMuted }
        }
    }

    Group {
        title: I18n.t("System")
        help: I18n.t("App language comes from the system locale. Vietnamese typing uses Fcitx5 (switch input method with its shortcut, Ctrl + Shift by default).")
        OptionRow {
            title: I18n.t("System language")
            Txt { text: page.sysLang || "—"; color: Theme.fgMuted }
        }
        OptionRow {
            title: I18n.t("Input methods")
            PillButton { text: I18n.t("Configure Fcitx5…"); implicitHeight: 28; onClicked: Quickshell.execDetached(["fcitx5-configtool"]) }
        }
    }
}
