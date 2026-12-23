import QtQuick
import Quickshell
import qs.services

// Info bubble that appears under a bar icon on mouse hover (after a short
// delay) and hides on leave. Declared inside the icon component:
//   HoverTip { target: root; hovered: area.containsMouse; text: "…" }
PopupWindow {
    id: tip

    required property Item target
    property bool hovered: false
    property string text: ""
    property int delay: 400

    anchor.item: target
    // if the icon is next to the screen edge, the bubble slides inward instead of being clipped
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
