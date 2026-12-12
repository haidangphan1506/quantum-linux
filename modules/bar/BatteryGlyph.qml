import QtQuick
import qs.services

// Pin kiểu macOS Tahoe (vẽ tay): thân bo tròn, mức pin bên trong, đầu pin, tia sét khi đang sạc.
Item {
    id: root
    property real pct: 1                 // 0..1
    property bool charging: false
    property color fg: Theme.fg
    property color fillColor: Theme.fg

    implicitWidth: 25
    implicitHeight: 12

    Rectangle {
        id: body
        width: 22; height: 12; radius: 3.5
        color: "transparent"
        border.width: 1
        border.color: Theme.alpha(root.fg, 0.55)
        Rectangle {
            x: 1.5; y: 1.5
            width: Math.max(2, (parent.width - 3) * Math.min(1, root.pct))
            height: parent.height - 3
            radius: 2
            color: root.fillColor
        }
    }
    Rectangle { x: 23; y: 4; width: 2; height: 4; radius: 1; color: Theme.alpha(root.fg, 0.55) }
    Canvas {
        visible: root.charging
        anchors.centerIn: body
        width: 9; height: 9
        onVisibleChanged: requestPaint()
        onPaint: {
            var c = getContext("2d");
            c.reset();
            c.fillStyle = Theme.dark ? "#111111" : "#ffffff";
            c.beginPath();
            c.moveTo(5.6, 0); c.lineTo(1.2, 5); c.lineTo(4.2, 5);
            c.lineTo(3.4, 9); c.lineTo(7.8, 3.8); c.lineTo(4.8, 3.8);
            c.closePath(); c.fill();
        }
    }
}
