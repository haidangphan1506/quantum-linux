import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// Top bar: active app | tray, status, time and power. Floating (separate
// sections) or attached (full strip), depending on Personalize. In "single
// bar" mode it is not shown: everything goes in the taskbar (Dock.qml).
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: bar

        required property ShellScreen modelData

        readonly property bool floating: Settings.layout.topBar.floating

        // "Hide bar and dock": the window is not shown (no strip or hover)
        visible: !Settings.layout.chromeHidden

        screen: modelData
        // with "single bar" the dock carries the tray and clock; if the dock moves to another edge, this bar returns
        WlrLayershell.namespace: "quantum-bar"
        anchors { top: true; left: true; right: true }
        // attached = macOS-style menu bar (MacBar.qml), thin
        implicitHeight: floating ? 54 : 30
        // ẩn → không giữ chỗ nữa; đổi giá trị thì cael_refit co/giãn cửa sổ (xem bên dưới)
        exclusiveZone: Settings.layout.chromeHidden ? 0 : implicitHeight
        color: "transparent"

        // Vùng làm việc đổi (ẩn/hiện, đổi kiểu bar): các cửa sổ đang full theo vùng cũ được co/giãn lại.
        // Chỉ màn hình chính gọi, như Dock.qml.
        property int lastZone: exclusiveZone
        onExclusiveZoneChanged: {
            if (modelData !== Quickshell.screens[0]) { lastZone = exclusiveZone; return; }
            refitTimer.delta = exclusiveZone - lastZone;
            lastZone = exclusiveZone;
            if (refitTimer.delta !== 0) refitTimer.restart();
        }
        Timer {
            id: refitTimer
            property int delta: 0
            interval: 350
            onTriggered: Quickshell.execDetached(["hyprctl", "eval", "cael_refit('top', " + delta + ")"])
        }

        // full strip (attached mode)
        Rectangle {
            anchors.fill: parent
            visible: !bar.floating
            // translucent: Hyprland blurs what is behind (layer_rule blur in decorators.lua)
            color: Theme.alpha(Theme.surface, 0.85)
        }

        MacBar {
            anchors.fill: parent
            visible: !bar.floating
            window: bar
            compact: bar.width < 1300
        }

        component Section: Card {
            radius: height / 2
            color: bar.floating ? Theme.glassPanel : "transparent"
            glass: bar.floating
            border.width: bar.floating ? 1 : 0
            implicitHeight: 42
            implicitWidth: row.implicitWidth + 12
            default property alias content: row.data
            RowLayout {
                id: row
                anchors.centerIn: parent
                spacing: 4
            }
        }

        // Left: the active app (or the logo if there is none)
        Section {
            id: activeApp
            readonly property var win: Wm.active && !Wm.isMinimized(Wm.active) ? Wm.active : null
            visible: bar.floating && Settings.layout.topBar.showApp
            anchors.left: parent.left
            anchors.leftMargin: bar.floating ? 10 : 6
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: bar.floating ? 3 : 0
            // Full strip = macOS menu bar style: the logo always in the corner
            // (like the apple) and next to it the active app name in bold, without icon.
            Item {
                implicitWidth: bar.floating ? 26 : 20
                implicitHeight: implicitWidth
                Layout.leftMargin: bar.floating ? 0 : 8
                Layout.rightMargin: bar.floating ? 0 : 8
                Image {
                    anchors.fill: parent
                    visible: !activeApp.win || !bar.floating
                    source: Quickshell.shellDir + "/assets/quantum-mark.svg"
                    sourceSize: Qt.size(52, 52)
                }
                AppIcon {
                    anchors.fill: parent
                    visible: !!activeApp.win && bar.floating
                    size: 22
                    name: activeApp.win ? Wm.iconFor(activeApp.win.appId, activeApp.win.title) : ""
                }
            }
            Txt {
                Layout.leftMargin: 4
                Layout.rightMargin: 6
                Layout.maximumWidth: bar.width * 0.3 - 40
                text: activeApp.win ? Wm.nameFor(activeApp.win.appId, activeApp.win.title) : "Quantum"
                font.weight: Font.Bold
                elide: Text.ElideRight
            }
        }

        // Right: tray, status, time, notifications and power
        Section {
            visible: bar.floating
            anchors.right: parent.right
            anchors.rightMargin: bar.floating ? 10 : 6
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: bar.floating ? 3 : 0
            SystemArea { window: bar; compact: bar.width < 1300 }
        }
    }
}
