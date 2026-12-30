import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// Popup tiến trình cài đặt: hiện ngay khi có lệnh cài (pacman / paru qua quantum-install),
// tự ẩn 4 giây sau khi xong. Nhỏ, góc trên bên phải, không phủ màn hình.
// Nút «−» thu popup lại thành viên nhỏ ghi %, bấm vào viên đó để mở lại.
PanelWindow {
    id: win

    readonly property bool busy: Updates.installing
    property bool holding: false
    property bool collapsed: false

    visible: busy || holding
    onBusyChanged: {
        if (busy) { holding = false; collapsed = false; hold.stop(); }
        else { holding = true; hold.restart(); }
    }
    Timer { id: hold; interval: 4000; onTriggered: win.holding = false }

    anchors { top: true; right: true }
    margins { top: 40; right: 40 }
    implicitWidth: collapsed ? pill.width + 24 : 600
    implicitHeight: collapsed ? pill.height + 24 : card.implicitHeight + 24
    color: "transparent"
    exclusiveZone: 0
    WlrLayershell.namespace: "quantum-panel"   // para que Hyprland difumine el fondo

    InstallProgress {
        id: card
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
        alwaysShow: true
        visible: !win.collapsed
        canHide: true
        onHideRequested: win.collapsed = true
    }

    Card {
        id: pill
        visible: win.collapsed
        x: 12
        y: 12
        width: pillRow.width + 28
        height: 36
        radius: 18
        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 8
            Icon { anchors.verticalCenter: parent.verticalCenter; text: win.busy ? "deployed_code" : "check_circle"; size: 18; color: Theme.primary }
            Txt { anchors.verticalCenter: parent.verticalCenter; text: (Updates.progress.percent ?? 0) + "%"; font.weight: Font.DemiBold }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: win.collapsed = false
        }
    }
}
