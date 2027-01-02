// Cỡ chuẩn theo Brave: đường kính 16, cách nhau 12. Rê chuột: hiện ký hiệu; giữ trên nút xanh: menu
// toàn màn hình / xếp nửa màn hình (modules/windowmenu, bật qua config/hypr/hyprlands/zoommenu.lua).
// Nút cửa sổ kiểu macOS (đỏ đóng, vàng thu xuống dock, xanh phóng to / trả về), dùng chung cho mọi app QML.
// Không phụ thuộc qs.services để app chạy riêng (apps/*) cũng import được.
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell

RowLayout {
    id: wb

    signal closeRequested()
    property color inactiveColor: "#66808080"   // màu nút khi cửa sổ không focus
    property var minimizeAction: null           // hàm thay cho hành động mặc định của nút vàng
    property var zoomAction: null               // hàm thay cho hành động mặc định của nút xanh

    spacing: 12
    readonly property bool focused: wb.Window.active
    HoverHandler { id: wbHover }

    // hàm của config/hypr/hyprlands/minimize.lua, áp cho cửa sổ đang focus (chính app khi vừa bấm)
    function run(a: string): void {
        if (a === "close") closeRequested();
        else if (a === "min") {
            if (minimizeAction) minimizeAction();
            else Quickshell.execDetached(["hyprctl", "eval", "cael_minimize('')"]);
        } else if (zoomAction) zoomAction();
        else Quickshell.execDetached(["hyprctl", "eval", "cael_toggle_size('')"]);
    }

    Repeater {
        // g: ký hiệu vẽ trong khung 314×314 quanh tâm (như nút thật của macOS)
        model: [
            { a: "close", c: "#fc5753", b: "#df4744", s: "#7f0508", w: 24, f: "transparent", g: "M -65 -65 L 65 65 M 65 -65 L -65 65" },
            { a: "min", c: "#fdbc40", b: "#de9f34", s: "#985712", w: 23, f: "transparent", g: "M -88 0 L 88 0" },
            { a: "max", c: "#34c749", b: "#27aa35", s: "transparent", w: 0, f: "#0b650d", g: "M -36 -78 L 78 -78 L 78 35 Z M -77 -37 L 36 76 L -77 76 Z" }
        ]
        Rectangle {
            id: btn
            required property var modelData
            readonly property bool lit: wb.focused || wbHover.hovered
            implicitWidth: 16; implicitHeight: 16; radius: 8
            color: lit ? modelData.c : wb.inactiveColor
            border.width: lit ? 1 : 0
            border.color: modelData.b
            Shape {
                x: 8; y: 8
                visible: wbHover.hovered
                preferredRendererType: Shape.CurveRenderer
                transform: Scale { xScale: 16 / 314; yScale: 16 / 314 }
                ShapePath {
                    strokeColor: btn.modelData.s
                    strokeWidth: btn.modelData.w || -1
                    fillColor: btn.modelData.f
                    capStyle: ShapePath.FlatCap
                    PathSvg { path: btn.modelData.g }
                }
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                onPressed: btn.opacity = 0.75
                onReleased: btn.opacity = 1
                onClicked: wb.run(btn.modelData.a)
            }
            Timer {
                interval: 500
                running: btn.modelData.a === "max" && area.containsMouse && wb.focused && !wb.zoomAction
                onTriggered: Quickshell.execDetached(["hyprctl", "eval", "cael_zoom_hover()"])
            }
        }
    }
}
