import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.components

// macOS-style drop-down menu (menu bar). items: list of
// { text, shortcut?, enabled?, action: function } o { separator: true }.
//
// It is its own layer (PanelWindow) and not a PopupWindow: in Hyprland 0.57 the
// bar's xdg_popups did not receive the mouse (no hover or click: the click fell on the
// window below and the grab was released), so no action ran.
PanelWindow {
    id: menu

    property Item anchorItem
    property var items: []
    property var barWindow: null   // the bar joins the grab: moving to another button switches menu (like macOS)
    property real closedAt: 0      // prevents reopening when clicking the same button to close it
    property bool pressing: false
    signal opened()

    function open(): void {
        if (anchorItem) {
            const p = anchorItem.mapToItem(null, 0, anchorItem.height);
            posX = Math.round(p.x);
            posY = Math.round(p.y + 3);
        }
        visible = true;
        opened();
    }
    function close(): void { if (visible) { visible = false; closedAt = Date.now(); pressing = false; } }
    function toggle(): void { if (visible) close(); else if (Date.now() - closedAt > 200) open(); }
    function run(entry: var): void {
        if (!entry.on) return;
        const act = entry.modelData.action;
        close();
        if (act) act();
    }

    property int posX: 0
    property int posY: 0

    visible: false
    screen: barWindow?.screen ?? null
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-menu"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; left: true }
    margins { top: posY; left: Math.min(posX, (screen?.width ?? 1920) - implicitWidth - 4) }
    implicitWidth: Math.max(230, col.implicitWidth + 12)
    implicitHeight: col.implicitHeight + 12
    color: "transparent"

    HyprlandFocusGrab {
        windows: menu.barWindow ? [menu, menu.barWindow] : [menu]
        active: menu.visible
        // just in case: if the click is inside the menu, do not close before receiving it
        onCleared: if (!hover.hovered && !menu.pressing) menu.close()
    }

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: Theme.glassPanel   // translucent glass (Hyprland blur)
        Glass {}
        border.width: 1
        border.color: Theme.glassBorder

        HoverHandler { id: hover }

        ColumnLayout {
            id: col
            anchors.fill: parent
            anchors.margins: 6
            spacing: 0

            Repeater {
                model: menu.items

                Item {
                    id: entry
                    required property var modelData
                    readonly property bool sep: !!modelData.separator
                    readonly property bool on: modelData.enabled === undefined || modelData.enabled
                    readonly property bool hot: area.containsMouse && on

                    Layout.fillWidth: true
                    implicitHeight: sep ? 11 : 26
                    implicitWidth: sep ? 0 : label.implicitWidth + keys.implicitWidth + 44

                    Rectangle {
                        visible: entry.sep
                        anchors.centerIn: parent
                        width: parent.width - 16
                        height: 1
                        color: Theme.alpha(Theme.fg, 0.12)
                    }

                    // hover highlight (accent color, like macOS)
                    Rectangle {
                        visible: !entry.sep
                        anchors.fill: parent
                        radius: 6
                        color: entry.hot ? (area.pressed ? Qt.darker(Theme.primary, 1.15) : Theme.primary) : "transparent"
                        Behavior on color { ColorAnimation { duration: 90 } }
                    }
                    Txt {
                        id: label
                        visible: !entry.sep
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.text ?? ""
                        font.pixelSize: 13
                        color: !entry.on ? Theme.fgMuted : entry.hot ? Theme.primaryFg : Theme.fg
                    }
                    Txt {
                        id: keys
                        visible: !entry.sep && !!entry.modelData.shortcut
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: entry.modelData.shortcut ?? ""
                        font.pixelSize: 12
                        color: entry.hot ? Theme.alpha(Theme.primaryFg, 0.8) : Theme.fgMuted
                    }
                    MouseArea {
                        id: area
                        anchors.fill: parent
                        enabled: !entry.sep
                        hoverEnabled: true
                        cursorShape: entry.on ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onPressed: menu.pressing = true
                        onCanceled: menu.pressing = false
                        onReleased: {
                            menu.pressing = false;
                            if (containsMouse) menu.run(entry);
                        }
                    }
                }
            }
        }
    }
}
