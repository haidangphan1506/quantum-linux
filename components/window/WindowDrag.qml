// Vùng kéo cửa sổ (đặt dưới các nút trong header): kéo để di chuyển, bấm đúp để phóng to / trả về.
import QtQuick
import Quickshell

MouseArea {
    id: drag
    property point start
    onPressed: m => start = Qt.point(m.x, m.y)
    onPositionChanged: m => {
        if (pressed && Math.abs(m.x - start.x) + Math.abs(m.y - start.y) > 6)
            drag.Window.window.startSystemMove();
    }
    onDoubleClicked: Quickshell.execDetached(["hyprctl", "eval", "cael_toggle_size('')"])
}
