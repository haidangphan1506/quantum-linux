import QtQuick
import qs.services
import qs.components

// Clima (cuadrado azul): ciudad, temperatura, estado y máxima / mínima.
DeskCard {
    id: card
    gradient: Gradient {
        GradientStop { position: 0; color: Weather.day ? "#1e4f8f" : "#10203f" }
        GradientStop { position: 1; color: Weather.day ? "#3b7cc0" : "#2a3f68" }
    }
    border.color: Qt.rgba(1, 1, 1, 0.18)
    Component.onCompleted: Weather.refresh()
    Timer { interval: 30 * 60 * 1000; repeat: true; running: card.visible; onTriggered: Weather.refresh() }

    Column {
        x: 14
        y: 10
        width: parent.width - 28
        visible: Weather.ready
        Row {
            width: parent.width
            spacing: 3
            Txt {
                width: Math.min(implicitWidth, parent.width - 18)
                text: Weather.place || I18n.t("Clima")
                font.pixelSize: 13
                font.weight: Font.Bold
                color: "white"
            }
            Icon { anchors.verticalCenter: parent.verticalCenter; text: "near_me"; size: 13; fill: 1; color: "white" }
        }
        Txt { text: Math.round(Weather.temp) + "°"; font.pixelSize: 46; font.weight: Font.Light; color: "white" }
        Item { width: 1; height: 8 }
        Icon { text: Weather.icon; size: 24; fill: 1; color: "#ffd60a" }
        Txt { width: parent.width; text: Weather.text; font.pixelSize: 12; font.weight: Font.DemiBold; color: "white" }
        Txt {
            text: I18n.t("H:%1° L:%2°").arg(Math.round(Weather.high)).arg(Math.round(Weather.low))
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: "white"
        }
    }
    Column {
        anchors.centerIn: parent
        visible: !Weather.ready
        spacing: 6
        Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "cloud_off"; size: 36; color: "white" }
        Txt { anchors.horizontalCenter: parent.horizontalCenter; text: I18n.t("Sin datos del clima"); font.pixelSize: 12; color: "white" }
    }
}
