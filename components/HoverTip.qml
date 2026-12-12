import QtQuick
import Quickshell
import qs.services

// Globo de información que aparece bajo un ícono de la barra al pasar el mouse (tras un breve
// retardo) y se oculta al salir. Se declara dentro del componente del ícono:
//   HoverTip { target: root; hovered: area.containsMouse; text: "…" }
PopupWindow {
    id: tip

    required property Item target
    property bool hovered: false
    property string text: ""
    property int delay: 400

    anchor.item: target
    // si el ícono está junto al borde de la pantalla, el globo se desliza hacia dentro en vez de cortarse
    anchor.adjustment: PopupAdjustment.SlideX
    anchor.rect.x: (target ? target.width : 0) / 2 - implicitWidth / 2
    anchor.rect.y: (target ? target.height : 0) + 6
    // đo độ rộng tự nhiên bằng một nhãn ẩn (không xuống dòng) để tránh vòng phụ thuộc làm co khung
    readonly property real textW: Math.min(measure.implicitWidth, 360)
    implicitWidth: textW + 24
    implicitHeight: label.implicitHeight + 12
    color: "transparent"
    visible: false

    onHoveredChanged: {
        if (hovered && text !== "") showTimer.restart();
        else { showTimer.stop(); visible = false; }
    }
    onTextChanged: if (text === "") visible = false

    Timer {
        id: showTimer
        interval: tip.delay
        onTriggered: tip.visible = tip.hovered && tip.text !== ""
    }

    Rectangle {
        anchors.fill: parent
        radius: 8
        color: Theme.popover
        Glass {}
        border.width: 1
        border.color: Theme.popoverBorder

        Txt {
            id: measure
            visible: false
            text: tip.text
            font.pixelSize: 13
        }

        Txt {
            id: label
            x: 12
            y: 6
            width: tip.textW
            text: tip.text
            font.pixelSize: 13
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            horizontalAlignment: Text.AlignHCenter
        }
    }
}
