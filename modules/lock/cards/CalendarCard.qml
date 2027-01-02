import QtQuick
import Quickshell
import qs.services
import qs.components
import "../../desktop/lunar.js" as Lunar

// Calendario del mes con el día de hoy resaltado y la fecha lunar en la esquina de cada día.
LockCard {
    id: card
    animated: true
    implicitHeight: 300
    property int rowHeight: 32
    readonly property real k: rowHeight / 32   // escala del contenido de cada día
    SystemClock { id: clk; precision: SystemClock.Hours }
    readonly property date today: clk.date
    readonly property int first: (new Date(today.getFullYear(), today.getMonth(), 1).getDay() + 6) % 7   // lunes = 0
    readonly property int days: new Date(today.getFullYear(), today.getMonth() + 1, 0).getDate()
    Txt {
        id: head
        text: card.today.toLocaleDateString(I18n.locale, "MMMM yyyy")
        font.pixelSize: 18; font.weight: Font.Bold; color: Theme.fg
        font.capitalization: Font.Capitalize
    }
    Grid {
        y: head.height + 14
        columns: 7
        readonly property real cell: (card.width - 44) / 7
        Repeater {
            model: I18n.weekdaysLetter
            Txt { required property string modelData; width: parent.cell; height: 28; horizontalAlignment: Text.AlignHCenter; text: modelData; color: Theme.fgMuted; font.weight: Font.DemiBold }
        }
        Repeater {
            model: card.first + card.days
            Item {
                required property int index
                readonly property int day: index - card.first + 1
                readonly property bool isToday: day === card.today.getDate()
                readonly property var lunar: day > 0 ? Lunar.fromSolar(day, card.today.getMonth() + 1, card.today.getFullYear()) : null
                width: parent.cell; height: card.rowHeight
                Rectangle {
                    // onda: 1,6 s creciendo y 0,4 s de pausa
                    readonly property real e: visible ? 1 - Math.pow(1 - Math.min(1, card.time % 2 / 1.6), 3) : 0
                    anchors.centerIn: parent
                    width: Math.round(32 * Math.min(card.k, 1.4)); height: width; radius: Math.round(8 * card.k)
                    visible: parent.isToday
                    color: "transparent"
                    border.width: 2; border.color: Theme.primary
                    scale: 1 + 0.6 * e
                    opacity: 0.8 * (1 - e)
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: Math.round(32 * Math.min(card.k, 1.4)); height: width; radius: Math.round(8 * card.k)
                    visible: parent.isToday
                    color: Theme.primary
                }
                Txt {
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: -2 * card.k
                    anchors.verticalCenterOffset: -2 * card.k
                    visible: parent.day > 0
                    text: parent.day
                    font.pixelSize: Math.round(Theme.textNormal * Math.min(card.k, 1.3))
                    color: parent.isToday ? Theme.primaryFg : Theme.fg
                    font.weight: parent.isToday ? Font.Bold : Font.Normal
                }
                // fecha lunar; el día 1 muestra también el mes
                Txt {
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: 6 * card.k
                    anchors.verticalCenterOffset: 6 * card.k
                    text: !parent.lunar ? "" : parent.lunar.day === 1 ? "1/" + parent.lunar.month : parent.lunar.day
                    font.pixelSize: Math.round(8 * card.k)
                    color: parent.isToday ? Theme.primaryFg : Theme.fgMuted
                }
            }
        }
    }
}
