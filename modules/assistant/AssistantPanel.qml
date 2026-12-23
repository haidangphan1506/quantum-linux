import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// Khung trò chuyện của trợ lý: nổi ở giữa phía dưới, không chặn các cửa sổ khác.
// Mở bằng Super+D thì tự ẩn khi nói xong một lúc, trừ khi đang rê chuột, đang gõ hoặc có lỗi.
PanelWindow {
    id: win

    readonly property bool open: Assistant.open
    property real enter: open ? 1 : 0
    Behavior on enter { NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }

    visible: open || enter > 0.001
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-panel"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors { bottom: true }
    margins { bottom: 96 }
    implicitWidth: 460
    implicitHeight: 560
    color: "transparent"
    mask: Region { item: win.open ? view : null }

    Timer {
        interval: 12000
        running: win.open && !Assistant.busy && Assistant.error === "" && !view.inUse
        onTriggered: Assistant.close()
    }

    AssistantView {
        id: view
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - 20
        maxHeight: parent.height - 20
        opacity: win.enter
        scale: 0.96 + 0.04 * win.enter
        transformOrigin: Item.Bottom
    }
}
