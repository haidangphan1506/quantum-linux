import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services

// Curved "genie" effect when hiding / showing a window via the dock (like the dock_effects video).
// Hyprland does not deform windows: here the window is captured (cropped screen ScreencopyView)
// and drawn in horizontal strips that bend toward the dock; the bottom one arrives first.
// Called by minimize.lua with: qs -c caelestia ipc call genie play <addr> <x> <y> <w> <h> <dx> <dy> <mode> <ms>
//   mode: open (new app: comes out of its icon) | restore (returns from the end of the dock)
//         | min (goes to the end of the dock) | close (goes to its icon and closes)
//   prefixed by style, as in macOS (Settings → Dock → "Minimize windows using"):
//         "genie:min" = genie (bending strips) | "scale:min" = scale (shrinks whole, without deforming)
//   no style = genie
// As in the video: the destination is the app icon in the dock (DockTargets); if none, the dock center.
// Logical pixel coordinates of the main screen.
PanelWindow {
    id: fx

    screen: Quickshell.screens[0]
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "quantum-genie"
    WlrLayershell.layer: WlrLayer.Overlay
    // the whole screen from (0,0): without this the overlay sits below the top bar
    // and the effect comes out shifted down relative to the window
    exclusionMode: ExclusionMode.Ignore
    // no input region: the mouse passes through the overlay
    mask: Region {}
    // always visible: if the overlay hides, screen capture stops arriving
    visible: true

    property bool running: false
    property bool pending: false
    property real p: 0          // 0 = window, 1 = dock
    property real x0: 0; property real y0: 0; property real w0: 100; property real h0: 100
    property real xd: 0; property real yd: 0; property real wd: 44
    property real ydc: 0        // vertical center of the destination (side dock)
    property bool opening: false
    property string addr: ""
    property string mode: "min"
    property string style: "genie"   // genie | scale
    property int dur: 340

    // true: captures the window itself (toplevel) even if hidden (opacity 0): the app is never
    // seen at full size before the effect. Only for "open"; the rest capture the screen.
    property bool fromWin: false
    property var winSource: null     // Wayland toplevel of the window (Hyprland.toplevels)

    // Capture: the window (toplevel) or the screen; the region is cropped with sourceRect
    ScreencopyView {
        id: cap
        x: -30000; y: 0
        width: fx.fromWin ? fx.w0 : fx.screen.width
        height: fx.fromWin ? fx.h0 : fx.screen.height
        captureSource: fx.fromWin ? fx.winSource : fx.screen
        live: fx.pending
        onHasContentChanged: if (fx.pending && hasContent) fx.begin()
    }

    // macOS "Scale": the whole window shrinks (keeping its shape) toward the dock and fades at the end
    ShaderEffectSource {
        visible: fx.running && fx.style === "scale"
        readonly property real q: fx.p
        // ease-in-out: starts and arrives gently
        readonly property real e: q < 0.5 ? 2 * q * q : 1 - Math.pow(-2 * q + 2, 2) / 2
        readonly property real wEnd: fx.wd
        readonly property real hEnd: fx.h0 * fx.wd / Math.max(1, fx.w0)
        readonly property real cx: (fx.x0 + fx.w0 / 2) + ((fx.xd + fx.wd / 2) - (fx.x0 + fx.w0 / 2)) * e
        readonly property real cy: (fx.y0 + fx.h0 / 2) + ((fx.yd - hEnd / 2) - (fx.y0 + fx.h0 / 2)) * e
        width: fx.w0 + (wEnd - fx.w0) * e
        height: fx.h0 + (hEnd - fx.h0) * e
        x: cx - width / 2
        y: cy - height / 2
        opacity: 1 - Math.pow(q, 4)
        sourceItem: visible ? cap : null
        sourceRect: fx.fromWin ? Qt.rect(0, 0, fx.w0, fx.h0) : Qt.rect(fx.x0, fx.y0, fx.w0, fx.h0)
        smooth: true
        live: true
    }

    // macOS "Genie": the window bends into a funnel toward the icon and drains into it.
    // Deformed mesh in shaders/genie.vert (S-curve sides, content that enters bottom first).
    //   p 0 → 0.45: the funnel forms (curve) with the window still
    //   p 0.2 → 1: the content slides down the funnel (slide) and vanishes into the dock
    readonly property bool sideDock: DockTargets.dock?.vertical ?? false
    ShaderEffect {
        id: genie
        visible: fx.running && fx.style !== "scale"
        x: 0; y: 0
        width: fx.width; height: fx.height
        mesh: GridMesh { resolution: fx.sideDock ? Qt.size(96, 2) : Qt.size(2, 96) }
        vertexShader: Quickshell.shellDir + "/shaders/genie.vert.qsb"
        fragmentShader: Quickshell.shellDir + "/shaders/genie.frag.qsb"

        property var source: ShaderEffectSource {
            sourceItem: genie.visible ? cap : null
            sourceRect: fx.fromWin ? Qt.rect(0, 0, fx.w0, fx.h0) : Qt.rect(fx.x0, fx.y0, fx.w0, fx.h0)
            live: true
            smooth: true
            // when squeezed into the funnel the content shrinks a lot: without mipmaps it "sparkles"
            mipmap: true
        }

        function ease(t: real): real { const c = Math.max(0, Math.min(1, t)); return c * c * (3 - 2 * c); }
        property real axis: fx.sideDock ? 1 : 0
        // along the axis (y with a bottom/top dock, x with a side dock)
        property real a0: fx.sideDock ? fx.x0 : fx.y0
        property real a1: fx.sideDock ? fx.x0 + fx.w0 : fx.y0 + fx.h0
        property real dockA: fx.sideDock ? fx.xd + fx.wd / 2 : fx.yd
        property real farA: Math.abs(dockA - a0) > Math.abs(dockA - a1) ? a0 : a1
        // transverse: from the window edges to the icon width
        property real l0: fx.sideDock ? fx.y0 : fx.x0
        property real r0: fx.sideDock ? fx.y0 + fx.h0 : fx.x0 + fx.w0
        property real ld: fx.sideDock ? fx.ydc - fx.wd / 2 : fx.xd
        property real rd: fx.sideDock ? fx.ydc + fx.wd / 2 : fx.xd + fx.wd
        property real curve: ease(fx.p / 0.45)
        property real slide: ease((fx.p - 0.2) / 0.8)
        // at the end, what remains in the funnel mouth fades out
        opacity: fx.p > 0.92 ? (1 - fx.p) / 0.08 : 1
    }

    NumberAnimation {
        id: anim
        target: fx; property: "p"
        from: fx.opening ? 1 : 0
        to: fx.opening ? 0 : 1
        duration: fx.dur
        easing.type: Easing.Linear
        onFinished: fx.finish()
    }

    // Hide / show the real window with hyprctl (the capture already has the content)
    function winSet(value: string): void {
        Quickshell.execDetached(["hyprctl", "dispatch",
            `hl.dsp.window.set_prop({ prop = "opacity", value = "${value}", window = "address:${fx.addr}" })`]);
    }

    function begin(): void {
        if (!fx.pending) return;
        fx.pending = false;
        fx.winSet("0.00");          // the real window hides; the overlay shows it
        fx.running = true;
        anim.start();
    }

    function finish(): void {
        fx.running = false;
        fx.p = 0;
        if (fx.mode === "open" || fx.mode === "restore") {
            fx.winSet("1.0");
        } else if (fx.mode === "close") {
            Quickshell.execDetached(["hyprctl", "dispatch", `hl.dsp.window.close({ window = "address:${fx.addr}" })`]);
        }
        // "min": minimize.lua moves the window to the hidden workspace when done
    }

    // Starts shortly after requesting the capture (if the content was already ready, no change notifies it)
    Timer {
        id: beginT
        interval: 90
        onTriggered: fx.begin()
    }

    // If the capture does not arrive, nothing is hidden: the window stays visible as before
    Timer {
        id: failT
        interval: 800
        onTriggered: if (fx.pending) {
            // without capture: the window cannot stay hidden
            fx.pending = false;
            if (fx.fromWin) fx.winSet("1.0");
            console.log("GENIE without capture; effect skipped");
        }
    }

    // Hyprland toplevel of a window (by address)
    function toplevelOf(addr: string): var {
        const key = addr.replace(/^0x/, "");
        return Hyprland.toplevels.values.find(t => (t.address ?? "").replace(/^0x/, "") === key) ?? null;
    }

    // Dock group id (the .desktop id) of a Hyprland window
    function groupOf(addr: string): string {
        const wl = fx.toplevelOf(addr)?.wayland;
        const appId = wl?.appId ?? "";
        return appId ? (Wm.entryFor(appId, wl?.title ?? "")?.id ?? appId) : "";
    }

    // min / restore: end of the dock (where minimized ones are); open / close: the app icon
    function dockTarget(addr: string, mode: string): var {
        if (mode === "min" || mode === "restore")
            return DockTargets.endPoint() ?? DockTargets.appPoint(fx.groupOf(addr));
        return DockTargets.appPoint(fx.groupOf(addr)) ?? DockTargets.endPoint();
    }

    function play(addr: string, x: real, y: real, w: real, h: real, dx: real, dy: real, mode: string, ms: int): void {
        if (fx.running || fx.pending) return;
        fx.addr = addr.replace(/^address:/, "");
        // "style:mode" (scale:min) or just "mode" (genie)
        const k = mode.indexOf(":");
        fx.style = k >= 0 && mode.slice(0, k) === "scale" ? "scale" : "genie";
        if (k >= 0) mode = mode.slice(k + 1);
        fx.mode = mode;
        fx.opening = mode === "open" || mode === "restore";
        fx.x0 = x; fx.y0 = y; fx.w0 = w; fx.h0 = h;
        // destination: the app icon or the end of the dock (DockTargets); otherwise, whatever minimize.lua sends
        const t = fx.dockTarget(fx.addr, mode);
        if (t) { dx = t.x; dy = t.y; }
        fx.wd = Math.min(44, w);
        fx.xd = dx - fx.wd / 2;
        fx.yd = dy;
        fx.ydc = dy;
        fx.dur = ms > 0 ? ms : 340;
        fx.p = fx.opening ? 1 : 0;
        // "open" and "restore": capture of the window itself (it is hidden: not visible on screen);
        // if its toplevel is not found, the screen is used
        const top = mode === "open" || mode === "restore" ? fx.toplevelOf(fx.addr) : null;
        fx.winSource = top?.wayland ?? null;
        fx.fromWin = !!fx.winSource;
        fx.pending = true;
        cap.captureFrame();
        beginT.restart();
        failT.restart();
    }

    IpcHandler {
        target: "genie"
        function play(addr: string, x: real, y: real, w: real, h: real, dx: real, dy: real, mode: string, ms: int): void {
            fx.play(addr, x, y, w, h, dx, dy, mode, ms);
        }
    }
}
