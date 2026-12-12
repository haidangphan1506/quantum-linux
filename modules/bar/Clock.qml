import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

Item {
    id: root
    property bool compact: false
    implicitWidth: row.implicitWidth + 20
    implicitHeight: 34

    SystemClock {
        id: clock
        precision: Settings.clock.showSeconds ? SystemClock.Seconds : SystemClock.Minutes
    }

    MouseArea { id: clockHover; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
    HoverTip {
        target: root
        hovered: clockHover.containsMouse
        text: I18n.date(clock.date, I18n.lang === "en" ? "dddd, MMMM d, yyyy" : "dddd, d MMMM yyyy")
    }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 10

        Txt {
            text: Qt.formatDateTime(clock.date, (Settings.clock.format24h ? "HH:mm" : "h:mm") + (Settings.clock.showSeconds ? ":ss" : "")
                + (Settings.clock.format24h ? "" : " AP"))
            font.pixelSize: Theme.textNormal + 1
            font.weight: Font.Bold
        }
        Txt {
            visible: !parent.parent.compact && Settings.clock.showDate
            text: clock.date.toLocaleDateString(I18n.locale, "ddd d MMM")
            color: Theme.fgMuted
        }
    }
}
