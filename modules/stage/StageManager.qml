import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.components

// Stage Manager (like macOS Ventura+ / the one in MacOsSHell-New, QML-only version):
//   · ONLY the active window stays in the center;
//   · the other windows of the workspace move aside (special:stage<ws>) and appear as thumbnails
//     in a column on the left, tilted in 3D (perspective) with their title;
//   · click on a thumbnail = swap: that window goes to the center and the previous one moves aside;
//   · when a new window opens, the previous one moves aside by itself.
// The thumbnail is a capture (grim) taken just before moving the window aside.
// Enable/disable:  qs -c quantum ipc call stagemanager toggle | on | off
Scope {
    id: root

    property bool enabled: false
    // addr -> { addr, title, cls, ws, w, h, img }
    property var stash: ({})
    property int rev: 0                       // bumps when some window's thumbnail changes
    property var queue: []                    // pending captures (one at a time)
    property string prevAddr: ""
    readonly property string dir: "/tmp/quantum-stage"

    readonly property var focusedWs: Hyprland.focusedMonitor?.activeWorkspace ?? Hyprland.focusedWorkspace
    readonly property int wsId: focusedWs?.id ?? 1

    function addr(t: var): string {
        const a = t?.address ?? "";
        return a === "" ? "" : (a.startsWith("0x") ? a : "0x" + a);
    }
    function find(a: string): var {
        return Hyprland.toplevels.values.find(t => root.addr(t) === a) ?? null;
    }
    function stageName(ws: int): string { return "special:stage" + ws; }

    // windows moved aside from the current workspace, most recent first
    readonly property var items: {
        root.rev;
        const out = [];
        for (const k in root.stash) {
            const e = root.stash[k];
            if (e.ws === root.wsId) out.push(e);
        }
        return out.sort((a, b) => b.t - a.t);
    }

    function manageable(t: var): bool {
        if (!t || !t.wayland || !t.workspace) return false;
        const n = t.workspace.name ?? "";
        return !n.startsWith("special:") && t.workspace.id > 0;
    }

    // ── move a window aside: capture, then move it to the special workspace ──
    function stashWindow(t: var): void {
        const a = root.addr(t);
        if (a === "" || root.stash[a]) return;
        const o = t.lastIpcObject ?? {};
        const at = o.at ?? [0, 0], sz = o.size ?? [0, 0];
        if (sz[0] < 40 || sz[1] < 40) return;
        root.queue = root.queue.concat([{
            addr: a, title: t.title ?? "", cls: o.class ?? "", ws: t.workspace.id,
            x: at[0], y: at[1], w: sz[0], h: sz[1]
        }]);
        pump();
    }
    function pump(): void {
        if (grim.running || root.queue.length === 0) return;
        const j = root.queue[0];
        root.queue = root.queue.slice(1);
        grim.job = j;
        grim.command = ["sh", "-c", "mkdir -p " + root.dir + " && grim -l 0 -g '" + j.x + "," + j.y + " " + j.w + "x" + j.h + "' "
            + root.dir + "/" + j.addr + ".png"];
        grim.running = true;
    }
    Process {
        id: grim
        property var job: null
        onExited: code => {
            const j = grim.job;
            if (j && root.find(j.addr)) {
                const s = Object.assign({}, root.stash);
                s[j.addr] = { addr: j.addr, title: j.title, cls: j.cls, ws: j.ws, w: j.w, h: j.h,
                              img: "file://" + root.dir + "/" + j.addr + ".png?" + Date.now(), t: Date.now(), ok: code === 0 };
                root.stash = s;
                root.rev++;
                Hyprland.dispatch("movetoworkspacesilent " + root.stageName(j.ws) + ",address:" + j.addr);
            }
            root.pump();
        }
    }

    // ── bring a window to the center ──
    function bring(a: string): void {
        const e = root.stash[a];
        if (!e) return;
        const s = Object.assign({}, root.stash);
        delete s[a];
        root.stash = s;
        root.rev++;
        Hyprland.dispatch("movetoworkspacesilent " + e.ws + ",address:" + a);
        Hyprland.dispatch("focuswindow address:" + a);
    }

    // ── the active window changed: the previous one moves aside ──
    Connections {
        target: Hyprland
        function onActiveToplevelChanged(): void {
            if (!root.enabled) return;
            const cur = Hyprland.activeToplevel;
            const ca = root.addr(cur);
            const pa = root.prevAddr;
            if (ca !== "") root.prevAddr = ca;
            if (ca === "" || ca === pa) return;
            // an active window that was aside (e.g. via a shortcut) returns to the center
            if (root.stash[ca]) {
                const s = Object.assign({}, root.stash);
                delete s[ca];
                root.stash = s;
                root.rev++;
            }
            const prev = root.find(pa);
            if (root.manageable(prev) && root.manageable(cur) && prev.workspace.id === cur.workspace.id) {
                Hyprland.refreshToplevels();
                root.stashWindow(prev);
            }
        }
        function onRawEvent(ev): void {
            if (ev.name === "closewindow") {
                const a = "0x" + ev.data;
                if (root.stash[a]) {
                    const s = Object.assign({}, root.stash);
                    delete s[a];
                    root.stash = s;
                    root.rev++;
                }
            }
        }
    }

    function setEnabled(on: bool): void {
        if (on === root.enabled) return;
        root.enabled = on;
        if (on) {
            root.prevAddr = root.addr(Hyprland.activeToplevel);
            Hyprland.refreshToplevels();
            initT.restart();
        } else {
            // return all windows to the workspace
            for (const k in root.stash)
                Hyprland.dispatch("movetoworkspacesilent " + root.stash[k].ws + ",address:" + k);
            root.stash = ({});
            root.queue = [];
            root.rev++;
        }
    }
    onEnabledChanged: Shell.stageManager = enabled

    // when enabled, windows already open in this workspace also move aside (except the active one)
    Timer {
        id: initT
        interval: 250
        onTriggered: {
            if (!root.enabled) return;
            const act = root.addr(Hyprland.activeToplevel);
            for (const t of Hyprland.toplevels.values)
                if (root.manageable(t) && root.addr(t) !== act && t.workspace.id === root.wsId)
                    root.stashWindow(t);
        }
    }

    IpcHandler {
        target: "stagemanager"
        function toggle(): void { root.setEnabled(!root.enabled); }
        function on(): void { root.setEnabled(true); }
        function off(): void { root.setEnabled(false); }
    }

    // ── left column ──
    LazyLoader {
        active: root.enabled && root.items.length > 0

        PanelWindow {
            id: win
            screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
            color: "transparent"
            // Overlay: stays above full-screen windows, so the left edge works there too
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quantum-stage"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true }
            exclusionMode: ExclusionMode.Ignore
            implicitWidth: 190

            readonly property real thumbW: 128
            readonly property real maxH: 96

            // Show when the mouse reaches the left edge; hide on leave (with a small delay)
            property bool reveal: false
            Timer { id: hideT; interval: 450; onTriggered: if (!col.hovering && !edge.containsMouse) win.reveal = false }
            Item {
                id: edge
                readonly property bool containsMouse: edgeMa.containsMouse
                x: 0; y: 0; width: 6; height: parent.height
                MouseArea {
                    id: edgeMa
                    anchors.fill: parent
                    hoverEnabled: true
                    onEntered: { win.reveal = true; hideT.stop(); }
                    onExited: hideT.restart()
                }
            }

            Column {
                id: col
                x: win.reveal ? 10 : -(win.thumbW + 40)
                Behavior on x { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                opacity: win.reveal ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 220 } }
                anchors.verticalCenter: parent.verticalCenter
                spacing: 18
                property bool hovering: false
                HoverHandler {
                    onHoveredChanged: { col.hovering = hovered; if (hovered) { win.reveal = true; hideT.stop(); } else hideT.restart(); }
                }

                Repeater {
                    model: root.items

                    delegate: Item {
                        id: card
                        required property var modelData
                        required property int index
                        readonly property real ar: Math.max(0.5, Math.min(2.2, modelData.w / Math.max(1, modelData.h)))
                        readonly property real tw: Math.min(win.thumbW, win.maxH * ar)
                        readonly property real th: tw / ar
                        width: win.thumbW + 20
                        height: th + 18
                        property bool hot: ma.containsMouse
                        property bool leaving: false
                        // on click the thumbnail grows toward the center and fades while the window comes in
                        opacity: leaving ? 0 : 1
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                        // staggered entrance when the column is revealed
                        transform: Translate {
                            x: win.reveal ? 0 : -30
                            Behavior on x { NumberAnimation { duration: 300 + card.index * 70; easing.type: Easing.OutBack } }
                        }
                        Timer { id: goT; interval: 190; onTriggered: root.bring(card.modelData.addr) }

                        Item {
                            id: tilt
                            x: 0; y: 0
                            width: card.tw; height: card.th
                            scale: card.leaving ? 1.7 : (card.hot ? 1.06 : 1)
                            transformOrigin: Item.Left
                            Behavior on scale { NumberAnimation { duration: card.leaving ? 200 : 140; easing.type: Easing.OutCubic } }
                            // perspective: rotates on the Y axis and shrinks toward the edge, as in macOS
                            transform: Rotation {
                                origin.x: 0; origin.y: tilt.height / 2
                                axis { x: 0; y: 1; z: 0 }
                                angle: card.leaving ? 0 : (card.hot ? 18 : 30)
                                Behavior on angle { NumberAnimation { duration: 160 } }
                            }
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: -1
                                radius: 8
                                color: "#33000000"
                                border.width: 1
                                border.color: Qt.rgba(1, 1, 1, card.hot ? 0.5 : 0.28)
                            }
                            Image {
                                anchors.fill: parent
                                source: card.modelData.img
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                                smooth: true
                                mipmap: true
                            }
                            Glass {}
                        }
                        Txt {
                            anchors.top: tilt.bottom
                            anchors.topMargin: 3
                            width: card.tw
                            text: card.modelData.title || card.modelData.cls
                            color: "white"
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignHCenter
                            style: Text.Outline
                            styleColor: "#66000000"
                        }
                        MouseArea {
                            id: ma
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { card.leaving = true; goT.start(); win.reveal = false; }
                        }
                    }
                }
            }
            // only the column receives the mouse; the rest of the edge lets clicks through
            mask: Region { item: win.reveal ? col : edge }
        }
    }
}
