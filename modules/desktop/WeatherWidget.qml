import QtQuick
import qs.services
import qs.components

// Clima (cuadrado azul): ciudad, temperatura, estado y máxima / mínima.
DeskCard {
    id: card
    property string size: "s"
    property var opts: ({})         // { city, unit }: sin ciudad, la del sistema
    readonly property string city: opts.city ?? ""
    property var own: null          // pronóstico de la ciudad propia del widget
    readonly property var now: city ? own : Weather.ready ? Weather : null
    function degrees(c: real): int { return Math.round(opts.unit === "f" ? c * 9 / 5 + 32 : c); }
    function refresh(): void {
        if (!city) { Weather.refresh(); return; }
        const asked = city;
        // save: false → no cambia la ubicación de la luz nocturna
        Daemon.call("weather", "get", { city: asked, save: false }, (res, err) => {
            if (card && asked === card.city && !err && res) card.own = res;
        });
    }
    onCityChanged: { own = null; refresh(); }
    gradient: Gradient {
        GradientStop { position: 0; color: card.now?.day !== false ? "#1e4f8f" : "#10203f" }
        GradientStop { position: 1; color: card.now?.day !== false ? "#3b7cc0" : "#2a3f68" }
    }
    border.color: Qt.rgba(1, 1, 1, 0.18)
    Component.onCompleted: refresh()
    Timer { interval: 30 * 60 * 1000; repeat: true; running: card.visible; onTriggered: card.refresh() }

    Column {
        x: 14
        y: 10
        width: (card.size === "s" ? card.width : 170) - 28
        visible: !!card.now
        Row {
            width: parent.width
            spacing: 3
            Txt {
                width: Math.min(implicitWidth, parent.width - 18)
                text: card.now?.place || I18n.t("Clima")
                font.pixelSize: 13
                font.weight: Font.Bold
                color: "white"
            }
            Icon { anchors.verticalCenter: parent.verticalCenter; text: "near_me"; size: 13; fill: 1; color: "white" }
        }
        Txt { text: card.degrees(card.now?.temp ?? 0) + "°"; font.pixelSize: 46; font.weight: Font.Light; color: "white" }
        Item { width: 1; height: 8 }
        Icon { text: card.now ? Weather.iconFor(card.now.code, card.now.day) : ""; size: 24; fill: 1; color: "#ffd60a" }
        Txt { width: parent.width; text: card.now ? Weather.describe(card.now.code) : ""; font.pixelSize: 12; font.weight: Font.DemiBold; color: "white" }
        Txt {
            text: I18n.t("H:%1° L:%2°").arg(card.degrees(card.now?.high ?? 0)).arg(card.degrees(card.now?.low ?? 0))
            font.pixelSize: 12
            font.weight: Font.DemiBold
            color: "white"
        }
    }
    // mediano: además, sensación térmica
    Column {
        anchors.right: parent.right
        anchors.rightMargin: 18
        anchors.verticalCenter: parent.verticalCenter
        visible: card.size === "m" && !!card.now
        Txt { anchors.right: parent.right; text: I18n.t("Sensación de "); font.pixelSize: 12; color: "white" }
        Txt { anchors.right: parent.right; text: card.degrees(card.now?.feels ?? 0) + "°"; font.pixelSize: 34; font.weight: Font.Light; color: "white" }
    }
    Column {
        anchors.centerIn: parent
        visible: !card.now
        spacing: 6
        Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "cloud_off"; size: 36; color: "white" }
        Txt { anchors.horizontalCenter: parent.horizontalCenter; text: I18n.t("Sin datos del clima"); font.pixelSize: 12; color: "white" }
    }
}
