import QtQuick
import Quickshell
import qs.services

// Popup tiến trình cài đặt: hiện ngay khi có lệnh cài (pacman / paru qua quantum-install),
// tự ẩn 4 giây sau khi xong. Nhỏ, góc trên bên phải, không phủ màn hình.
PanelWindow {
    id: win

    readonly property bool busy: Updates.installing
    property bool holding: false

    visible: busy || holding
    onBusyChanged: {
        if (busy) { holding = false; hold.stop(); }
        else { holding = true; hold.restart(); }
    }
    Timer { id: hold; interval: 4000; onTriggered: win.holding = false }

    anchors { top: true; right: true }
    margins { top: 40; right: 40 }
    implicitWidth: 600
    implicitHeight: card.implicitHeight + 24
    color: "transparent"
    exclusiveZone: 0

    InstallProgress {
        id: card
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
        alwaysShow: true
    }
}
