import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// Tiempo de uso: barras de los últimos 7 días y las apps del día elegido.
ColumnLayout {
    id: page
    spacing: 16

    SystemClock { id: clock; precision: SystemClock.Hours }
    property int picked: 6      // 0 = hace seis días, 6 = hoy

    readonly property var week: Array.from({ length: 7 }, (_, i) => {
        const date = new Date(clock.date.getTime());
        date.setDate(date.getDate() - (6 - i));
        const apps = ScreenTime.days[ScreenTime.dayKey(date)] ?? {};
        return { date: date, apps: apps, total: Object.values(apps).reduce((a, b) => a + b, 0) };
    })
    readonly property real peak: Math.max(1, ...week.map(d => d.total))
    readonly property var topApps: Object.entries(week[picked].apps).sort((a, b) => b[1] - a[1]).slice(0, 12)

    function duration(s: int): string {
        const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
        return h > 0 ? h + " h " + m + " min" : m + " min";
    }

    Group {
        visible: !Settings.privacy.screenTime
        OptionRow {
            title: I18n.t("Registrar el tiempo de uso")
            help: I18n.t("Cuánto usas cada app. Se guarda solo en este equipo, 30 días.")
            Toggle { checked: false; onToggled: c => Settings.set("privacy", "screenTime", c) }
        }
    }

    Group {
        title: I18n.date(week[picked].date, "dddd, d MMMM") + " · " + duration(week[picked].total)
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 12
            Layout.bottomMargin: 10
            spacing: 10
            Repeater {
                model: 7
                ColumnLayout {
                    id: day
                    required property int index
                    readonly property var d: page.week[index]
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 4
                    Item {
                        Layout.fillWidth: true
                        implicitHeight: 110
                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: Math.max(3, parent.height * day.d.total / page.peak)
                            radius: 4
                            color: day.index === page.picked ? Theme.accent : Theme.alpha(Theme.fg, 0.18)
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.picked = day.index }
                    }
                    Txt {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: day.d.date.toLocaleDateString(I18n.locale, "ddd")
                        color: Theme.fgMuted
                        font.pixelSize: Theme.textSmall
                    }
                }
            }
        }
    }

    Group {
        title: I18n.t("Apps")
        OptionRow { visible: page.topApps.length === 0; title: I18n.t("Todavía no hay datos.") }
        Repeater {
            model: page.topApps
            OptionRow {
                required property var modelData
                readonly property var entry: DesktopEntries.heuristicLookup(modelData[0])
                title: entry?.name ?? modelData[0]
                appIcon: entry?.icon ?? modelData[0]
                Txt { text: page.duration(modelData[1]); color: Theme.fgMuted }
            }
        }
    }

    Group {
        OptionRow {
            title: I18n.t("Borrar los datos de uso")
            PillButton { text: I18n.t("Borrar"); implicitHeight: 28; onClicked: ScreenTime.clear() }
        }
    }
}
