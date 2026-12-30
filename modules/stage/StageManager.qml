import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services
import qs.components

// Stage Manager (como macOS Ventura+ / el de MacOsSHell-New, versión solo QML):
//   · en el centro queda SOLO la ventana activa;
//   · las demás ventanas del escritorio se apartan (special:stage<ws>) y aparecen como miniaturas
//     en una columna a la izquierda, inclinadas en 3D (perspectiva) y con su título;
//   · clic en una miniatura = intercambio: esa ventana pasa al centro y la que estaba se aparta;
//   · al abrir una ventana nueva, la anterior se aparta sola.
// La miniatura es una captura (grim) tomada justo antes de apartar la ventana.
// Activar/desactivar:  qs -c quantum ipc call stagemanager toggle | on | off
Scope {
    id: root

    property bool enabled: false
    // addr -> { addr, title, cls, ws, w, h, img }
    property var stash: ({})
    property int rev: 0                       // sube cuando cambia la miniatura de alguna ventana
    property var queue: []                    // capturas pendientes (una a la vez)
    property string prevAddr: ""
    // carpeta privada del usuario: son capturas de sus ventanas (en /tmp las leería cualquiera)
    readonly property string dir: (Quickshell.env("XDG_RUNTIME_DIR") || Quickshell.env("HOME") + "/.cache") + "/quantum-stage"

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

    // ventanas apartadas del escritorio actual, la más reciente primero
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

    // ── apartar una ventana: captura y luego muévela al workspace especial ──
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
        grim.command = ["sh", "-c", "mkdir -p -m 700 " + root.dir + " && grim -l 0 -g '" + j.x + "," + j.y + " " + j.w + "x" + j.h + "' "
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

    // ── traer una ventana al centro ──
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

    // ── la ventana activa cambió: la anterior se aparta ──
    Connections {
        target: Hyprland
        function onActiveToplevelChanged(): void {
            if (!root.enabled) return;
            const cur = Hyprland.activeToplevel;
            const ca = root.addr(cur);
            const pa = root.prevAddr;
            if (ca !== "") root.prevAddr = ca;
            if (ca === "" || ca === pa) return;
            // la activa que estaba apartada (p. ej. por un atajo) vuelve al centro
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
            // devolver todas las ventanas al escritorio
            for (const k in root.stash)
                Hyprland.dispatch("movetoworkspacesilent " + root.stash[k].ws + ",address:" + k);
            root.stash = ({});
            root.queue = [];
            root.rev++;
        }
    }
    onEnabledChanged: Shell.stageManager = enabled

    // al activarlo, las ventanas que ya estaban abiertas en este escritorio también se apartan (menos la activa)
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

    // ── columna izquierda ──
    LazyLoader {
        active: root.enabled && root.items.length > 0

        PanelWindow {
            id: win
            screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
            color: "transparent"
            // Overlay: queda por encima de las ventanas a pantalla completa, así el borde izquierdo funciona también ahí
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quantum-stage"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true }
            exclusionMode: ExclusionMode.Ignore
            implicitWidth: 190

            readonly property real thumbW: 128
            readonly property real maxH: 96

            // Mostrar al llevar el ratón al borde izquierdo; se oculta al salir (con un pequeño retardo)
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
                        // al hacer clic la miniatura crece hacia el centro y se desvanece mientras la ventana entra
                        opacity: leaving ? 0 : 1
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                        // entrada escalonada al revelarse la columna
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
                            // perspectiva: gira sobre el eje Y y se encoge hacia el borde, como en macOS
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
            // solo la columna recibe el ratón; el resto del borde deja pasar los clics
            mask: Region { item: win.reveal ? col : edge }
        }
    }
}
