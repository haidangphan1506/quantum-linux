import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs.services
import qs.components

// Pinned + open apps, grouped by app as in Windows.
// Click: open / focus / minimize (or choose a window if there are several).
// Middle click: new window. Right click: menu.
// On a vertical dock (left / right) apps go in a column.
GridLayout {
    id: root

    required property var dock
    readonly property bool vertical: dock.vertical
    // outward from the dock (the edge side): -1 = left or top, +1 = right or bottom
    readonly property real outSign: dock.pos === "bottom" || dock.pos === "left" ? -1 : 1
    flow: vertical ? GridLayout.TopToBottom : GridLayout.LeftToRight
    // vertical (TopToBottom): "rows" is how many elements fit in the column: all those in the bar
    rows: vertical ? itemCount : 1
    columns: vertical ? 0 : itemCount
    rowSpacing: 2
    columnSpacing: 2
    function buttonAt(i: int): Item { return rep.itemAt(i); }
    // size of a button without magnification, and center of a button in the unmagnified row: magnification is measured
    // against these fixed positions (not the magnified position), so it does not feed back while growing
    readonly property real baseSize: Math.round(50 * Theme.dockScale)
    function baseCenter(i: int): real {
        const gs = Wm.groups;
        let p = i * (baseSize + (vertical ? rowSpacing : columnSpacing));
        for (let k = 1; k <= i; k++) if (gs[k] && !gs[k].pinned && gs[k - 1].pinned) p += 12;   // divider between pinned and open
        return p + baseSize / 2;
    }
    // row elements: app buttons + divider and minimized (GridLayout needs the count)
    readonly property int itemCount: Math.max(1, rep.count + (minRep.count > 0 ? minRep.count + 1 : 0))
    // mouse position along the bar, in this row's coordinates (for distance-based magnification)
    readonly property real pointerRow: {
        if (dock.pointerPos < 0) return -1e6;
        const p = vertical ? mapFromItem(dock.cardItem, 0, dock.pointerPos) : mapFromItem(dock.cardItem, dock.pointerPos, 0);
        return vertical ? p.y : p.x;
    }

    // Drag to reorder: dragged index, how far it moved along the bar and where it would drop
    property int dragFrom: -1
    property real dragAlong: 0
    // Dragging a pinned app off the bar removes it from the bar (like macOS)
    property real dragCross: 0
    property bool dragPinned: false
    readonly property real dragOut: outSign * dragCross
    readonly property real unpinDist: Math.round(60 * Theme.dockScale)
    readonly property bool unpinning: dragFrom >= 0 && dragPinned && dragOut > unpinDist
    // how far it can follow the mouse outward: what remains of the dock window (360 px)
    // above the bar; an unpinned app barely lifts (it cannot be removed)
    readonly property real maxOut: Math.max(unpinDist + 20, 360 - dock.barH - dock.gap - Math.round(70 * Theme.dockScale))
    readonly property real slot: (rep.itemAt(0) ? (vertical ? rep.itemAt(0).height : rep.itemAt(0).width) : 46) + (vertical ? rowSpacing : columnSpacing)
    // drop position: the button whose center (in the layout) is closest to the dragged one's center
    // (accounts for the divider margin between pinned and open, which a fixed step misses)
    readonly property int dragTo: {
        if (dragFrom < 0) return -1;
        const a = rep.itemAt(dragFrom);
        if (!a) return dragFrom;
        const at = (vertical ? a.y + a.height / 2 : a.x + a.width / 2) + dragAlong;
        let best = dragFrom, bestD = 1e9;
        for (let i = 0; i < rep.count; i++) {
            const b = rep.itemAt(i);
            if (!b) continue;
            const d = Math.abs((vertical ? b.y + b.height / 2 : b.x + b.width / 2) - at);
            if (d < bestD) { bestD = d; best = i; }
        }
        return best;
    }
    // while dragging, the app list is not recalculated (it would recreate the buttons and cut the drag)
    onDragFromChanged: Wm.holdGroups = dragFrom >= 0
    function resetDrag(): void { dragFrom = -1; dragAlong = 0; dragCross = 0; dragPinned = false; }

    Repeater {
        id: rep
        model: Wm.groups

        DockButton {
            id: btn
            required property var modelData
            required property int index
            readonly property var g: modelData
            readonly property bool running: g.wins.length > 0
            readonly property bool focused: g.wins.some(w => w.activated && !Wm.isMinimized(w))
            property bool launching: false
            // icon position for the genie effect (only the main screen's dock)
            property string regId: ""
            Component.onCompleted: if (root.dock.modelData === Quickshell.screens[0]) { regId = g.id; DockTargets.register(regId, btn); }
            Component.onDestruction: {
                DockTargets.unregister(regId, btn);
                if (btn.dragging) root.resetDrag();
            }

            active: focused
            flat: true
            // divider between pinned apps and ones that are only open (like macOS)
            readonly property bool firstUnpinned: index > 0 && !g.pinned && Wm.groups[index - 1].pinned
            Layout.leftMargin: firstUnpinned && !root.vertical ? 12 : 0
            Layout.topMargin: firstUnpinned && root.vertical ? 12 : 0
            Rectangle {
                visible: btn.firstUnpinned
                x: root.vertical ? (btn.width - width) / 2 : -7
                y: root.vertical ? -7 : (btn.height - height) / 2
                width: root.vertical ? Math.round(34 * Theme.dockScale) : 1
                height: root.vertical ? 1 : Math.round(34 * Theme.dockScale)
                color: Theme.alpha(Theme.fg, 0.2)
            }
            // while the app opens, the mouse pointer over the button shows waiting (like macOS)
            busy: launching
            // bouncing continues until there is a visible window (not just a hidden or still-opening one)
            readonly property bool shown: g.wins.some(w => !Wm.isMinimized(w))
            onShownChanged: if (shown) launching = false

            // reorder by dragging: the dragged one follows the mouse and the others shift
            draggable: true
            z: dragging ? 10 : 0
            // on release outside the bar, a pinned app is removed; otherwise it is reordered
            readonly property bool unpinHere: btn.index === root.dragFrom && root.unpinning
            onDragMoved: (dx, dy) => {
                root.dragFrom = index;
                root.dragAlong = root.vertical ? dy : dx;
                root.dragCross = root.vertical ? dx : dy;
                root.dragPinned = g.pinned;
                root.dock.closeMenu(); root.dock.hoverGroup = null;
            }
            onDropped: {
                const id = g.id;
                const from = index;
                const to = root.dragTo;
                const unpin = root.unpinning;
                root.resetDrag();
                if (unpin) Wm.togglePin(id);
                else if (to !== from) Wm.moveGroup(id, to);
            }
            transform: Translate {
                id: shift
                // displacement along the bar (reorder)
                readonly property real along: {
                    if (root.dragFrom < 0) return 0;
                    if (btn.index === root.dragFrom) return root.dragAlong;
                    // outside the dock (about to be removed) the others return to place: no reorder
                    if (root.unpinning) return 0;
                    const f = root.dragFrom, t = root.dragTo;
                    if (f < t && btn.index > f && btn.index <= t) return -root.slot;
                    if (f > t && btn.index < f && btn.index >= t) return root.slot;
                    return 0;
                }
                // the dragged app also follows the mouse outward (without entering the bar)
                readonly property real cross: btn.index === root.dragFrom
                    ? root.outSign * Math.max(0, Math.min(root.dragPinned ? root.maxOut : root.unpinDist / 2, root.dragOut)) : 0
                x: root.vertical ? cross : along
                y: root.vertical ? along : cross
                Behavior on x { enabled: !btn.dragging; NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }
                Behavior on y { enabled: !btn.dragging; NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }
            }

            onClicked: {
                root.dock.closeMenu();
                if (!running) {
                    if (g.entry) {
                        if (btn.launching)
                            return;
                        launching = true;
                        launchTimer.restart();
                        Apps.launch(g.entry);
                    }
                } else {
                    Wm.activateGroup(g);
                }
            }
            onMiddleClicked: if (g.entry) {
                if (btn.launching)
                    return;
                launching = true;
                launchTimer.restart();
                Apps.launch(g.entry);
            }
            onRightClicked: { root.dock.hoverGroup = null; root.dock.menuItem = btn; root.dock.menuGroup = g; }
            onHoveredChanged: {
                if (hovered) {
                    root.dock.cancelHide();
                    root.dock.hoverItem = btn;
                    root.dock.hoverGroup = g;
                } else if (root.dock.hoverItem === btn) {
                    root.dock.scheduleHide();
                }
            }
            Timer { id: launchTimer; interval: 8000; onTriggered: btn.launching = false }

            // continuous magnification: the closer to the mouse, the bigger (Hermite smoothing),
            // so the icon grows and shrinks as the mouse moves from one app to another.
            // Measured from the unmagnified position (+ the reorder displacement).
            readonly property real near: {
                const c = root.baseCenter(index) + shift.along;
                const d = Math.abs(c - root.pointerRow);
                const t = Math.max(0, 1 - d / (Math.round(130 * Theme.dockScale)));
                return t * t * (3 - 2 * t);
            }
            // the cell grows too: neighbors move aside to make room, as in the macOS dock
            // (no magnification while dragging, so the row does not move under the mouse)
            property real cell: root.baseSize * (1 + ((Settings.dock.magnify && root.dragFrom < 0) ? Settings.dock.magnifyAmount * near : 0))
            Behavior on cell { NumberAnimation { duration: 90; easing.type: Easing.OutQuad } }
            Layout.preferredWidth: root.vertical ? -1 : cell
            Layout.preferredHeight: root.vertical ? cell : -1

            AppIcon {
                id: icon
                anchors.centerIn: parent
                size: Math.round(38 * Theme.dockScale)
                // kitty: macOS Terminal icon (the theme one has the cat)
                name: ["kitty", "kitty-open"].includes(btn.g.icon) ? "utilities-terminal" : btn.g.icon
                opacity: (btn.running && btn.g.wins.every(w => Wm.isMinimized(w)) ? 0.6 : 1) * (btn.unpinHere ? 0.45 : 1)
                Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                // like macOS: the icon bounces several times while the app opens, with a pause between bounces
                // (the bounce moves toward the dock's edge side)
                property real lift: 0
                transform: Translate {
                    x: root.dock.pos === "left" ? -icon.lift : root.dock.pos === "right" ? icon.lift : 0
                    y: root.dock.pos === "bottom" ? -icon.lift : root.dock.pos === "top" ? icon.lift : 0
                }
                SequentialAnimation on lift {
                    running: btn.launching && Settings.dock.animateOpen
                    loops: Animation.Infinite
                    alwaysRunToEnd: true
                    NumberAnimation { to: Math.round(16 * Theme.dockScale); duration: 220; easing.type: Easing.OutCubic }
                    NumberAnimation { to: 0; duration: 260; easing.type: Easing.OutBounce }
                    NumberAnimation { to: Math.round(8 * Theme.dockScale); duration: 160; easing.type: Easing.OutCubic }
                    NumberAnimation { to: 0; duration: 200; easing.type: Easing.OutBounce }
                    PauseAnimation { duration: 500 }
                }
                transformOrigin: root.dock.edgeOrigin
                scale: (1 + (Settings.dock.magnify ? Settings.dock.magnifyAmount : 0) * btn.near) * (btn.pressed && !btn.dragging ? 0.92 : 1)
                Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutQuad } }
            }

            // Dragged off the dock (like macOS "Remove"): a label by the icon warns that releasing unpins it
            Rectangle {
                id: unpinTag
                z: 5
                opacity: btn.unpinHere ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                width: unpinText.implicitWidth + 16
                height: unpinText.implicitHeight + 8
                radius: height / 2
                color: Theme.alpha(Theme.surface, 0.92)
                border.width: 1
                border.color: Theme.alpha(Theme.fg, 0.15)
                // on the outer side of the icon (above with a bottom dock, to the right with a left dock…)
                x: root.vertical ? (root.outSign > 0 ? btn.width + 6 : -width - 6) : (btn.width - width) / 2
                y: root.vertical ? (btn.height - height) / 2 : (root.outSign > 0 ? btn.height + 6 : -height - 6)
                Txt {
                    id: unpinText
                    anchors.centerIn: parent
                    text: I18n.t("Unpin from the bar")
                    font.weight: Font.DemiBold
                }
            }

            // Indicator as in macOS: a dot on the dock edge if the app is open
            Rectangle {
                anchors.bottom: root.dock.pos === "bottom" ? parent.bottom : undefined
                anchors.top: root.dock.pos === "top" ? parent.top : undefined
                anchors.left: root.dock.pos === "left" ? parent.left : undefined
                anchors.right: root.dock.pos === "right" ? parent.right : undefined
                anchors.horizontalCenter: root.vertical ? undefined : parent.horizontalCenter
                anchors.verticalCenter: root.vertical ? parent.verticalCenter : undefined
                anchors.margins: 2
                // while opening (no window yet) the dot blinks softly, like macOS
                visible: (btn.running || btn.launching) && Settings.dock.showIndicators
                width: 5; height: 5
                radius: 2.5
                color: btn.focused ? Theme.fg : Theme.alpha(Theme.fg, 0.55)
                SequentialAnimation on opacity {
                    running: btn.launching && !btn.running
                    loops: Animation.Infinite
                    alwaysRunToEnd: true
                    NumberAnimation { to: 0.15; duration: 450; easing.type: Easing.InOutQuad }
                    NumberAnimation { to: 1; duration: 450; easing.type: Easing.InOutQuad }
                }
            }
        }
    }

    // Minimized windows: right of (below, when vertical) a divider, one icon per window (click = restore)
    Rectangle {
        visible: Wm.minimizedItems.length > 0
        Layout.leftMargin: root.vertical ? 0 : 6
        Layout.rightMargin: root.vertical ? 0 : 4
        Layout.topMargin: root.vertical ? 6 : 0
        Layout.bottomMargin: root.vertical ? 4 : 0
        implicitWidth: root.vertical ? Math.round(34 * Theme.dockScale) : 1
        implicitHeight: root.vertical ? 1 : Math.round(34 * Theme.dockScale)
        color: Theme.alpha(Theme.fg, 0.2)
    }
    Repeater {
        id: minRep
        model: Wm.minimizedItems

        DockButton {
            id: mbtn
            required property var modelData
            flat: true
            onClicked: { root.dock.closeMenu(); root.dock.hoverGroup = null; Wm.restore(modelData.win); }
            onHoveredChanged: {
                if (hovered) {
                    root.dock.cancelHide();
                    root.dock.hoverItem = mbtn;
                    root.dock.hoverGroup = { name: modelData.title || I18n.t("Minimized window"), wins: [], entry: null, pinned: false, icon: modelData.icon };
                } else if (root.dock.hoverItem === mbtn) {
                    root.dock.scheduleHide();
                }
            }
            // real window thumbnail (live preview) with the app badge, as in macOS
            implicitWidth: Math.round(64 * Theme.dockScale)
            ClippingRectangle {
                anchors.centerIn: parent
                width: Math.round(56 * Theme.dockScale)
                height: Math.round(38 * Theme.dockScale)
                radius: 6
                color: Theme.alpha(Theme.fg, 0.1)
                border.width: 1
                border.color: Theme.alpha(Theme.fg, 0.25)
                ScreencopyView {
                    id: shot
                    anchors.fill: parent
                    captureSource: mbtn.modelData.win
                    live: true
                }
                // no capture available: the app icon stays
                AppIcon {
                    visible: !shot.hasContent
                    anchors.centerIn: parent
                    size: Math.round(22 * Theme.dockScale)
                    name: mbtn.modelData.icon
                }
            }
            AppIcon {
                visible: shot.hasContent
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 2
                size: Math.round(20 * Theme.dockScale)
                name: mbtn.modelData.icon
            }
        }
    }
}
