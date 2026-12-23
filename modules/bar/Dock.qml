import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components

// Taskbar with the Quantum touch: Start and Search, pinned and open apps.
// Can go on any edge (bottom, top, left or right; Personalize).
// The app name on hover and the right-click menu are drawn above it
// (on the same surface).
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: dock

        required property ShellScreen modelData
        // hides with full-screen games or videos
        readonly property bool shown: !(Wm.active?.fullscreen ?? false)

        // Edge where the dock is (Personalize)
        readonly property string pos: ["bottom", "top", "left", "right"].includes(Settings.dock.position) ? Settings.dock.position : "bottom"
        readonly property bool vertical: pos === "left" || pos === "right"

        // Look (Personalize)
        readonly property bool floating: Settings.dock.floating
        // Look: liquid glass (macOS style) or classic (Personalize)
        readonly property bool liquid: Theme.liquid && Settings.dock.style !== "classic"
        readonly property bool full: !floating          // occupies the whole edge
        // Like the macOS dock: tall pill-shaped bar with large icons
        readonly property int barH: Math.round(64 * Theme.dockScale)
        // mouse position over the bar (-1 outside) along the bar: icons grow with proximity
        readonly property real pointerPos: cardHover.hovered ? (vertical ? cardHover.point.position.y : cardHover.point.position.x) : -1
        readonly property Item cardItem: card
        readonly property int gap: floating ? 8 : 0
        // "Left" (vertical: top): apps align to the start of the bar
        readonly property bool alignLeft: Settings.dock.align === "left"
        // screen side the icon is drawn toward as it grows (the edge side)
        readonly property int edgeOrigin: pos === "top" ? Item.Top : pos === "left" ? Item.Left : pos === "right" ? Item.Right : Item.Bottom
        // Auto-hide: peeks out when the mouse reaches the edge
        readonly property bool autohide: Settings.dock.autohide
        property bool hovering: false
        // also while dragging an icon (otherwise, dragging it off the bar to remove it would hide it)
        // also while dragging an icon (or a stack), with a stack open or while dropping a file on it
        readonly property bool revealed: !autohide || hovering || popup || Shell.clipboardOpen || taskbar.dragFrom >= 0
                                         || stackDrag || stackOpen || dropping

        // ---- Stacks: files and folders pinned next to the trash (like macOS)
        property bool stackDrag: false
        readonly property bool stackOpen: stackPopup.visible
        function openStack(item: Item, path: string, title: string): void { closeMenu(); hoverGroup = null; stackPopup.openStack(item, path, title); }
        function openStackMenu(item: Item): void { closeMenu(); hoverGroup = null; stackPopup.openMenu(item); }
        function removeStack(path: string): void { Settings.setStacks((Settings.dock.stacks ?? []).filter(p => p !== path)); }

        // Drop files or folders from the file manager (Thunar, Nautilus…) on the dock: they get pinned.
        // Accepted as COPY: with "move" the file manager could delete the original.
        readonly property bool dropping: cardDrop.containsDrag || peekDrop.containsDrag || dropHold.running
        Timer { id: dropHold; interval: 600 }   // the gap between the edge strip and the bar does not hide it
        function dropPaths(urls: var): var {
            const out = [];
            for (const u of urls ?? []) {
                let s = String(u);
                if (!s.startsWith("file://")) continue;
                s = s.slice(7);
                if (!s.startsWith("/")) s = s.slice(s.indexOf("/"));   // file://host/path
                try { s = decodeURIComponent(s); } catch (e) {}
                if (s.length > 1) s = s.replace(/\/+$/, "");
                if (s && !out.includes(s)) out.push(s);
            }
            return out;
        }
        function dropEnter(drag: var): void {
            if (!drag.hasUrls || dropPaths(drag.urls).length === 0) { drag.accepted = false; return; }
            drag.accept(Qt.CopyAction);
        }
        function dropDone(drop: var): void {
            dropHold.stop();
            const paths = dropPaths(drop.urls);
            if (paths.length === 0) { drop.accepted = false; return; }
            drop.accept(Qt.CopyAction);
            addStacks(paths);
        }
        function addStacks(paths: var): void {
            const list = (Settings.dock.stacks ?? []).slice();
            for (const p of paths)
                if (p && !list.includes(p) && p !== downloads.path) list.push(p);
            Settings.setStacks(list);
        }

        // State of the bubble (name or window list) and of the context menu
        property var hoverGroup: null
        property Item hoverItem: null
        property var menuGroup: null
        property Item menuItem: null
        function closeMenu(): void { menuGroup = null; menuItem = null; }
        function scheduleHide(): void { hideTimer.restart(); }
        function cancelHide(): void { hideTimer.stop(); }

        // Position of a bubble or menu next to an icon: beside the edge (vertical) or
        // above / below the bar (horizontal). Always inside the screen.
        function popupX(item: Item, w: real): real {
            if (vertical) return pos === "left" ? card.x + card.width + 8 : card.x - w - 8;
            const c = item.mapToItem(contentItem, item.width / 2, item.height / 2);
            return Math.max(8, Math.min(width - w - 8, c.x - w / 2));
        }
        function popupY(item: Item, h: real): real {
            if (!vertical) return pos === "top" ? card.y + card.height + 8 : card.y - h - 8;
            const c = item.mapToItem(contentItem, item.width / 2, item.height / 2);
            return Math.max(8, Math.min(height - h - 8, c.y - h / 2));
        }

        // Height of the top bar (a top/left/right dock sits below it)
        readonly property int topInset: Settings.layout.topBar.floating ? 54 : 30
        // Point of a dock item in screen coordinates, as if the dock were visible
        // (for the genie effect: DockTargets). Measured relative to the card without its transform.
        function screenPoint(item: Item, px: real, py: real): point {
            const q = item.mapToItem(card, px, py);
            const ox = pos === "right" ? dock.screen.width - dock.width : 0;
            const oy = pos === "bottom" ? dock.screen.height - dock.height : topInset;
            return Qt.point(ox + card.x + q.x, oy + card.y + q.y);
        }
        Component.onCompleted: if (modelData === Quickshell.screens[0]) { DockTargets.dock = dock; DockTargets.taskbar = taskbar; }
        Component.onDestruction: if (DockTargets.dock === dock) { DockTargets.dock = null; DockTargets.taskbar = null; }

        screen: modelData
        // "Hide bar and dock" (Control Center / Desktop & Dock): nothing is shown
        visible: (shown || card.opacity > 0.01) && !Settings.layout.chromeHidden
        WlrLayershell.namespace: "quantum-dock"
        WlrLayershell.layer: WlrLayer.Top
        anchors {
            top: pos !== "bottom"
            bottom: pos !== "top"
            left: pos !== "right"
            right: pos !== "left"
        }
        // The window ALWAYS has the same size on the axis perpendicular to the edge (changing it
        // made the bar jump for an instant when showing the bubble). Transparent areas do not eat
        // clicks: the mask below only lets the mouse through to the bar, the bubble and the menu.
        readonly property bool popup: (hoverGroup !== null && hoverItem !== null) || menuGroup !== null
        implicitWidth: vertical ? 360 : 0
        implicitHeight: vertical ? 0 : 360
        exclusiveZone: shown && !autohide && !Settings.layout.chromeHidden ? barH + gap + (floating ? 4 : 0) : 0
        // Toggling "Auto-hide" changes the work area: windows that were
        // full screen adjust to the new one (minimize.lua: cael_refit).
        property int lastZone: exclusiveZone
        onExclusiveZoneChanged: {
            if (modelData !== Quickshell.screens[0]) { lastZone = exclusiveZone; return; }
            refitTimer.delta = exclusiveZone - lastZone;
            refitTimer.side = pos;
            lastZone = exclusiveZone;
            if (refitTimer.delta !== 0) refitTimer.restart();
        }
        Timer {
            id: refitTimer
            property int delta: 0
            property string side: "bottom"
            interval: 350
            onTriggered: Quickshell.execDetached(["hyprctl", "eval", "cael_refit('" + side + "', " + delta + ")"])
        }
        color: "transparent"
        mask: Region {
            item: dock.menuGroup !== null ? catcher : dock.revealed ? cardArea : peek
            Region { item: dock.popup && dock.menuGroup === null ? bubble : null }
            // while dragging a file, also the edge strip (so the drag is not lost when peeking)
            Region { item: dock.dropping ? peek : null }
        }

        // Bar click zone: the same box as the card but WITHOUT its animation.
        // The mask is not recalculated when a transform changes: if it used the card,
        // turning off "Auto-hide" left it computed with the bar off
        // screen, and clicks did not reach the apps.
        Item {
            id: cardArea
            x: card.x
            y: card.y
            width: card.width
            height: card.height
        }

        // invisible 3 px strip to reveal the hidden bar
        Item {
            id: peek
            x: dock.pos === "right" ? dock.width - 3 : 0
            y: dock.pos === "bottom" ? dock.height - 3 : 0
            width: dock.vertical ? 3 : dock.width
            height: dock.vertical ? dock.height : 3
            // after peeking, it hides again on its own unless the mouse moves up to the bar
            HoverHandler { onHoveredChanged: if (hovered) { dock.hovering = true; revealTimer.interval = 1500; revealTimer.restart(); } }
            // a file dragged to the edge also reveals the bar
            DropArea {
                id: peekDrop
                anchors.fill: parent
                onEntered: drag => dock.dropEnter(drag)
                onExited: dropHold.restart()
                onDropped: drop => dock.dropDone(drop)
            }
        }
        Timer {
            id: revealTimer
            interval: 700
            onTriggered: dock.hovering = false
        }

        // To test without a mouse: qs ipc call dock hover|menu <n>
        IpcHandler {
            target: "dock"
            enabled: dock.modelData === Quickshell.screens[0]
            function hover(i: int): void { const b = taskbar.buttonAt(i); dock.hoverItem = b; dock.hoverGroup = b?.g ?? null; }
            function menu(i: int): void { const b = taskbar.buttonAt(i); dock.menuItem = b; dock.menuGroup = b?.g ?? null; }
            function click(i: int): void { taskbar.buttonAt(i)?.clicked(); }
            function launch(i: int): void { taskbar.buttonAt(i)?.middleClicked(); }
            function clear(): void { dock.closeMenu(); dock.hoverGroup = null; dock.hoverItem = null; }
            // Downloads stack: fan or right-click menu; stackClose closes it
            function stack(): void { dock.openStack(downloads, downloads.path, downloads.label); }
            function stackMenu(): void { dock.openStackMenu(downloads); }
            function stackClose(): void { stackPopup.close(); }
            // pin a file or folder as if it were dropped on the dock
            function pin(path: string): void { dock.addStacks([path]); }
            function unpin(path: string): void { dock.removeStack(path); }
            // click on pinned stack number i (0 = the first)
            function stackClick(i: int): void { stackRep.itemAt(i)?.clicked(); }
        }

        // Click outside the menu: closes it
        MouseArea {
            id: catcher
            anchors.fill: parent
            visible: dock.menuGroup !== null
            onClicked: dock.closeMenu()
        }

        Card {
            id: card
            width: dock.vertical ? dock.barH : (dock.full ? parent.width - 2 * dock.gap : row.implicitWidth + 12)
            height: dock.vertical ? (dock.full ? parent.height - 2 * dock.gap : row.implicitHeight + 16) : dock.barH
            x: dock.vertical ? (dock.pos === "left" ? dock.gap : parent.width - width - dock.gap)
                             : (dock.full ? dock.gap : (parent.width - width) / 2)
            y: dock.vertical ? (dock.full ? dock.gap : (parent.height - height) / 2)
                             : (dock.pos === "top" ? dock.gap : parent.height - height - dock.gap)
            // bo góc kiểu macOS: hình chữ nhật bo ~34% chiều cao (không phải viên thuốc)
            radius: dock.floating ? Math.round(dock.barH * 0.34) : 0
            // Glass like the macOS dock: NEUTRAL tint (white, not the theme color), very
            // translucent; Hyprland's blur (layer quantum-dock) does the rest.
            color: Theme.dark ? Qt.rgba(0.82, 0.82, 0.86, 0.08) : Qt.rgba(1, 1, 1, 0.16)
            border.width: dock.floating ? 1 : 0
            // light edge: a thin white reflection around the glass
            border.color: Theme.dark ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(1, 1, 1, 0.65)
            // inner reflection: soft light at the top fading downward (like macOS glass)
            Rectangle {
                visible: dock.floating
                anchors.fill: parent
                anchors.margins: 1
                radius: parent.radius - 1
                gradient: Gradient {
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.06 : 0.12) }
                    GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.02) }
                    GradientStop { position: 1; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.04 : 0.08) }
                }
            }
            // Ẩn/hiện al pasar el mouse: un valor 0..1 controla deslizar + opacidad + escala.
            // Hiện: bulle un poco (OutBack cuando flota). Ocultar: más rápido, acelerando (InCubic).
            property real reveal: dock.shown && dock.revealed ? 1 : 0
            // distance it slides toward its edge while hidden
            readonly property real hideShift: (1 - reveal) * (dock.barH + dock.gap + 6)
            Behavior on reveal {
                NumberAnimation {
                    duration: dock.revealed ? Theme.animSlow : Theme.anim
                    easing.type: dock.revealed ? (dock.floating ? Easing.OutBack : Easing.OutCubic) : Easing.InCubic
                    easing.overshoot: 1.1
                }
            }
            opacity: (dock.shown ? 1 : 0) * Math.max(0, Math.min(1, 0.15 + reveal * 1.2))
            scale: dock.floating ? 0.94 + 0.06 * reveal : 1
            transformOrigin: dock.edgeOrigin
            transform: Translate {
                x: dock.pos === "left" ? -card.hideShift : dock.pos === "right" ? card.hideShift : 0
                y: dock.pos === "bottom" ? card.hideShift : dock.pos === "top" ? -card.hideShift : 0
            }
            Behavior on width { enabled: !dock.full; NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }
            Behavior on height { enabled: !dock.full; NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }

            HoverHandler {
                id: cardHover
                onHoveredChanged: {
                    if (hovered) { revealTimer.stop(); dock.hovering = true; }
                    else { revealTimer.interval = 250; revealTimer.restart(); }
                }
            }

            // Liquid glass (macOS): double light edge, specular shine falling from the light edge
            // and a soft shadow on the opposite side. Hyprland provides translucency and blur (blur-quantum-dock).
            Rectangle {
                visible: dock.liquid && dock.floating
                anchors.fill: parent
                radius: parent.radius
                color: "transparent"
                border.width: 1.5
                border.color: Qt.rgba(1, 1, 1, Theme.dark ? 0.32 : 0.75)
            }
            Rectangle {
                visible: dock.liquid && dock.floating
                anchors.fill: parent
                anchors.margins: 2
                radius: Math.max(0, parent.radius - 2)
                color: "transparent"
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, Theme.dark ? 0.07 : 0.3)
            }
            Rectangle {
                visible: dock.liquid && dock.floating
                anchors.fill: parent
                anchors.margins: 2
                radius: Math.max(0, parent.radius - 2)
                gradient: Gradient {
                    orientation: dock.vertical ? Gradient.Horizontal : Gradient.Vertical
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, Theme.dark ? 0.2 : 0.5) }
                    GradientStop { position: 0.42; color: Qt.rgba(1, 1, 1, 0.03) }
                    GradientStop { position: 1; color: Qt.rgba(0, 0, 0, Theme.dark ? 0.16 : 0.04) }
                }
            }

            // line on the inner side when attached
            Rectangle {
                visible: !dock.floating
                anchors.top: dock.pos === "bottom" ? parent.top : undefined
                anchors.bottom: dock.pos === "top" ? parent.bottom : undefined
                anchors.left: dock.pos === "right" ? parent.left : undefined
                anchors.right: dock.pos === "left" ? parent.right : undefined
                width: dock.vertical ? 1 : parent.width
                height: dock.vertical ? parent.height : 1
                color: Theme.alpha(Theme.fg, 0.08)
            }

            // Apps in a row (horizontal) or column (vertical)
            readonly property bool startShown: Settings.dock.showStart
            readonly property bool searchShown: Settings.dock.showSearch
            readonly property bool dividerShown: (Settings.dock.showStart || Settings.dock.showSearch)
            readonly property bool downloadsShown: Settings.dock.showDownloads
            readonly property bool dropSlotShown: cardDrop.containsDrag
            // visible elements of the row (Start, Search, divider, apps, divider, stacks, drop gap,
            // downloads and trash): GridLayout needs the count
            readonly property int itemCount: Math.max(1, (startShown ? 1 : 0) + (searchShown ? 1 : 0) + (dividerShown ? 1 : 0) + 1 + 2
                                                         + stackRep.count + (dropSlotShown ? 1 : 0) + (downloadsShown ? 1 : 0))

            // drop files or folders on the bar: they are pinned next to the trash
            DropArea {
                id: cardDrop
                anchors.fill: parent
                onEntered: drag => dock.dropEnter(drag)
                onExited: dropHold.restart()
                onDropped: drop => dock.dropDone(drop)
            }
            GridLayout {
                id: row
                flow: dock.vertical ? GridLayout.TopToBottom : GridLayout.LeftToRight
                // vertical (TopToBottom): "rows" is how many elements fit in the column: the visible ones
                rows: dock.vertical ? card.itemCount : 1
                columns: dock.vertical ? 0 : card.itemCount
                x: dock.vertical
                    ? (card.width - width) / 2
                    : (!dock.full ? 8 : dock.alignLeft ? 8 : Math.max(8, (card.width - width) / 2))
                y: dock.vertical
                    ? (!dock.full ? 8 : dock.alignLeft ? 8 : Math.max(8, (card.height - height) / 2))
                    : (card.height - height) / 2
                Behavior on x { NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }
                Behavior on y { NumberAnimation { duration: Theme.anim; easing.type: Easing.OutCubic } }
                rowSpacing: 6
                columnSpacing: 6

                DockButton {
                    visible: Settings.dock.showStart
                    tip: "Launchpad"
                    active: Shell.launchpadOpen
                    // opens the full-screen app grid (modules/launchpad); another click closes it
                    onClicked: Shell.launchpadRequest(Shell.launchpadOpen ? "close" : "open")
                    // macOS Launchpad icon: gray square with the colored grid
                    Image {
                        anchors.centerIn: parent
                        width: Math.round(38 * Theme.dockScale); height: width
                        source: Quickshell.shellDir + "/assets/quantum-launchpad.svg"
                        sourceSize: Qt.size(128, 128)
                        smooth: true
                    }
                }
                DockButton {
                    visible: Settings.dock.showSearch
                    tip: I18n.t("Search")
                    onClicked: Shell.toggleSpotlight()
                    AppIcon { anchors.centerIn: parent; name: "system-search"; fallback: ""; glyph: "search"; size: Math.round(38 * Theme.dockScale) }
                }
                Rectangle {
                    visible: (Settings.dock.showStart || Settings.dock.showSearch)
                    Layout.leftMargin: dock.vertical ? 0 : 4
                    Layout.rightMargin: dock.vertical ? 0 : 4
                    Layout.topMargin: dock.vertical ? 4 : 0
                    Layout.bottomMargin: dock.vertical ? 4 : 0
                    implicitWidth: dock.vertical ? 28 : 1
                    implicitHeight: dock.vertical ? 1 : 28
                    color: Theme.alpha(Theme.fg, 0.14)
                }
                Taskbar { id: taskbar; dock: dock }
                // divider and trash at the end, as in macOS (same style as the taskbar divider)
                Rectangle {
                    Layout.leftMargin: dock.vertical ? 0 : 6
                    Layout.rightMargin: dock.vertical ? 0 : 4
                    Layout.topMargin: dock.vertical ? 6 : 0
                    Layout.bottomMargin: dock.vertical ? 4 : 0
                    implicitWidth: dock.vertical ? Math.round(34 * Theme.dockScale) : 1
                    implicitHeight: dock.vertical ? 1 : Math.round(34 * Theme.dockScale)
                    color: Theme.alpha(Theme.fg, 0.2)
                }
                // pinned files and folders (dropped from the file manager)
                Repeater {
                    id: stackRep
                    model: Settings.dock.stacks ?? []
                    // inside the delegate "dock: dock" would refer to its own property (undefined):
                    // the window is passed through here
                    readonly property var dockWindow: dock
                    StackButton {
                        required property var modelData
                        dock: stackRep.dockWindow
                        path: modelData
                        onRemoveRequested: dock.removeStack(modelData)
                    }
                }
                // gap where the item being dropped will land
                Rectangle {
                    visible: card.dropSlotShown
                    implicitWidth: Math.round(50 * Theme.dockScale)
                    implicitHeight: Math.round(50 * Theme.dockScale)
                    radius: Theme.radiusSmall
                    color: Theme.alpha(Theme.primary, 0.15)
                    border.width: 2
                    border.color: Theme.alpha(Theme.primary, 0.7)
                    Icon { anchors.centerIn: parent; text: "add"; size: Math.round(26 * Theme.dockScale); color: Theme.primary }
                }
                // downloads folder next to the trash, like macOS (one more stack)
                DownloadsButton { id: downloads; dock: dock; visible: card.downloadsShown }
                TrashButton {}
            }
        }

        // fan of a stack (and its right-click menu): own layer, taller than the dock
        StackPopup { id: stackPopup; dock: dock }

        // ------------------------------------------------ hover bubble
        Card {
            id: bubble
            readonly property var g: dock.hoverGroup
                        visible: g !== null && dock.menuGroup === null && dock.hoverItem !== null
            x: dock.hoverItem ? dock.popupX(dock.hoverItem, width) : 0
            y: dock.hoverItem ? dock.popupY(dock.hoverItem, height) : 0
            radius: Theme.radius
            color: Theme.glassPanel
            Glass {}
            implicitWidth: bubbleCol.implicitWidth + 20
            implicitHeight: bubbleCol.implicitHeight + 16
            opacity: visible ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

            ColumnLayout {
                id: bubbleCol
                anchors.centerIn: parent
                spacing: 2
                Txt {
                    // like macOS: only the app name (windows are listed in the menu)
                    text: bubble.g ? bubble.g.name : ""
                    font.weight: Font.DemiBold
                    Layout.maximumWidth: 320
                    elide: Text.ElideRight
                }
            }
            HoverHandler {
                onHoveredChanged: hovered ? hideTimer.stop() : hideTimer.restart()
            }
        }
        Timer {
            id: hideTimer
            interval: 220
            onTriggered: { dock.hoverGroup = null; dock.hoverItem = null; }
        }

        // ------------------------------------------------------ menu (right click)
        Card {
            id: menu
            readonly property var g: dock.menuGroup
            visible: g !== null && dock.menuItem !== null
            x: dock.menuItem ? dock.popupX(dock.menuItem, width) : 0
            y: dock.menuItem ? dock.popupY(dock.menuItem, height) : 0
            radius: Theme.radius
            color: Theme.glassPanel
            Glass {}
            implicitWidth: 240
            implicitHeight: menuCol.implicitHeight + 12

            ColumnLayout {
                id: menuCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 6
                spacing: 2

                // header: click = toggle 3/4 screen <-> full (if the app has windows)
                Rectangle {
                    id: head
                    readonly property bool hasWins: menu.g !== null && menu.g.wins.length > 0
                    Layout.fillWidth: true
                    implicitHeight: headRow.implicitHeight + 16
                    radius: Theme.radiusSmall
                    color: headArea.containsMouse && hasWins ? Theme.alpha(Theme.fg, 0.08) : "transparent"
                    RowLayout {
                        id: headRow
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 10
                        AppIcon { size: 22; name: menu.g ? menu.g.icon : "" }
                        Txt { Layout.fillWidth: true; text: menu.g ? menu.g.name : ""; font.weight: Font.Bold; elide: Text.ElideRight }
                    }
                    MouseArea {
                        id: headArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: head.hasWins ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (head.hasWins) Wm.toggleSizeGroup(menu.g);
                            dock.closeMenu();
                        }
                    }
                }
                // app windows (like macOS): click to bring to front
                Repeater {
                    model: menu.g ? menu.g.wins : []
                    Rectangle {
                        id: wrow
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 34
                        radius: Theme.radiusSmall
                        color: wArea.containsMouse ? Theme.alpha(Theme.fg, 0.08) : "transparent"
                        Txt {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            text: (Wm.isMinimized(wrow.modelData) ? "◦ " : wrow.modelData.activated ? "✓ " : "   ") + (wrow.modelData.title || menu.g.name)
                            elide: Text.ElideRight
                        }
                        MouseArea {
                            id: wArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { Wm.focus(wrow.modelData); dock.closeMenu(); }
                        }
                    }
                }
                Rectangle {
                    visible: menu.g !== null && menu.g.wins.length > 0
                    Layout.fillWidth: true
                    Layout.margins: 4
                    implicitHeight: 1
                    color: Theme.alpha(Theme.fg, 0.12)
                }
                Repeater {
                    model: menu.g ? [
                        { icon: "add", text: I18n.t("New window"), show: !!menu.g.entry, run: () => Apps.launch(menu.g.entry) },
                        { icon: menu.g.pinned ? "keep_off" : "keep", text: menu.g.pinned ? I18n.t("Unpin from the bar") : I18n.t("Pin to the bar"),
                          show: !!menu.g.entry, run: () => Wm.togglePin(menu.g.id) },
                        { icon: "visibility_off", text: I18n.t("Hide"),
                          show: menu.g.wins.some(w => !Wm.isMinimized(w)), run: () => menu.g.wins.forEach(w => Wm.minimize(w)) },
                        { icon: "power_settings_new", text: I18n.t("Quit"),
                          show: menu.g.wins.length > 0, run: () => menu.g.wins.forEach(w => w.close()) },
                    ].filter(o => o.show) : []
                    Rectangle {
                        id: opt
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 40
                        radius: Theme.radiusSmall
                        color: optArea.containsMouse ? Theme.alpha(Theme.fg, 0.08) : "transparent"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            spacing: 12
                            Icon { text: opt.modelData.icon; size: 20; color: Theme.fg }
                            Txt { Layout.fillWidth: true; text: opt.modelData.text }
                        }
                        MouseArea {
                            id: optArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { opt.modelData.run(); dock.closeMenu(); }
                        }
                    }
                }
            }
        }
    }
}
