import QtQuick
import QtQuick.Shapes
import Quickshell.Services.UPower
import qs.services
import qs.components

// Batería (como el widget de macOS): un anillo para el equipo y uno por cada dispositivo
// Bluetooth conectado que informe su carga; los huecos quedan como anillos vacíos.
DeskCard {
    id: card
    property string size: "m"       // s: cuatro anillos en cuadrado, sin porcentaje
    readonly property bool small: size === "s"

    readonly property var laptop: UPower.displayDevice
    readonly property var entries: {
        const out = [];
        if (laptop?.isLaptopBattery)
            out.push({ icon: "laptop_mac", level: laptop.percentage });
        for (const d of Bt.connected)
            if (d.batteryAvailable)
                out.push({ icon: Bt.deviceIcon(d), level: d.battery });
        while (out.length < 4)
            out.push(null);
        return out.slice(0, 4);
    }

    Grid {
        anchors.centerIn: parent
        columns: card.small ? 2 : 4
        rowSpacing: 12
        Repeater {
            model: card.entries
            Column {
                id: slot
                required property var modelData
                width: (card.width - 24) / (card.small ? 2 : 4)
                spacing: 10
                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 60
                    height: 60
                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: Qt.rgba(0, 0, 0, 0.12)
                            strokeWidth: 6
                            PathAngleArc { centerX: 30; centerY: 30; radiusX: 26; radiusY: 26; startAngle: 0; sweepAngle: 360 }
                        }
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: !slot.modelData ? "transparent" : slot.modelData.level <= 0.2 ? Theme.macRed : Theme.macGreen
                            strokeWidth: 6
                            capStyle: ShapePath.RoundCap
                            PathAngleArc { centerX: 30; centerY: 30; radiusX: 26; radiusY: 26; startAngle: -90; sweepAngle: 360 * (slot.modelData?.level ?? 0) }
                        }
                    }
                    Icon { anchors.centerIn: parent; visible: !!slot.modelData; text: slot.modelData?.icon ?? ""; size: 26; color: card.ink }
                }
                Txt {
                    visible: !card.small
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: slot.modelData ? Math.round(slot.modelData.level * 100) + "%" : " "
                    font.pixelSize: 17
                    color: card.ink
                }
            }
        }
    }
}
