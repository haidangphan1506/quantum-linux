import QtQuick
import Quickshell
import qs.services
import qs.components
import "lunar.js" as Lunar

// Calendario: a la izquierda hoy (con la fecha lunar), a la derecha el mes.
DeskCard {
    id: card
    SystemClock { id: clk; precision: SystemClock.Hours }
    readonly property date today: clk.date
    readonly property int year: today.getFullYear()
    readonly property int month: today.getMonth()
    readonly property int first: (new Date(year, month, 1).getDay() + 6) % 7   // lunes = 0
    readonly property int days: new Date(year, month + 1, 0).getDate()
    readonly property var lunar: Lunar.fromSolar(today.getDate(), month + 1, year)
    readonly property color red: "#d70015"

    Column {
        width: 146
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Txt {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: card.today.toLocaleDateString(I18n.locale, "MMMM")
            font.capitalization: Font.Capitalize
            font.pixelSize: 19
            font.weight: Font.DemiBold
            color: card.ink
        }
        Txt {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: card.today.getDate()
            font.pixelSize: 44
            font.weight: Font.Bold
            color: card.ink
        }
        Txt {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: card.today.toLocaleDateString(I18n.locale, "dddd")
            font.capitalization: Font.Capitalize
            font.pixelSize: 17
            font.weight: Font.DemiBold
            color: card.ink
        }
        Txt {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: I18n.t("Lunar: %1/%2").arg(card.lunar.day).arg(card.lunar.month)
            font.pixelSize: 11
            color: card.ink
        }
    }

    Grid {
        id: grid
        x: 150
        y: 10
        columns: 7
        readonly property real cellW: (card.width - x - 10) / 7
        readonly property real cellH: (card.height - 36) / Math.ceil((card.first + card.days) / 7)
        Repeater {
            model: I18n.weekdaysShort
            Txt {
                required property string modelData
                required property int index
                width: grid.cellW
                height: 16
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                font.pixelSize: 9
                font.weight: Font.Bold
                color: index >= 5 ? card.red : card.inkMuted
            }
        }
        Repeater {
            model: card.first + card.days
            Item {
                id: cell
                required property int index
                readonly property int day: index - card.first + 1
                readonly property bool today: day === card.today.getDate()
                readonly property color ink: today ? "white" : index % 7 >= 5 ? card.red : card.ink
                readonly property var lunar: day > 0 ? Lunar.fromSolar(day, card.month + 1, card.year) : null
                width: grid.cellW
                height: grid.cellH
                Rectangle {
                    visible: cell.today
                    anchors.centerIn: parent
                    width: Math.min(parent.width, parent.height) + 1
                    height: parent.height
                    radius: 6
                    color: "#e0245e"
                }
                Column {
                    anchors.centerIn: parent
                    visible: cell.day > 0
                    spacing: -2
                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: cell.day
                        font.pixelSize: 11
                        font.weight: Font.Bold
                        color: cell.ink
                    }
                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: !cell.lunar ? "" : cell.lunar.day === 1 ? "1/" + cell.lunar.month : cell.lunar.day
                        font.pixelSize: 7
                        color: cell.ink
                        opacity: 0.8
                    }
                }
            }
        }
    }
}
