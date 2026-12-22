import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services

// Mochi nổi trên desktop: lớp trong suốt phủ màn hình, chỉ thân Mochi (và menu)
// nhận chuột. Kéo để đổi chỗ, click để vuốt ve, chuột phải mở menu.
// Bật/tắt: qs -c caelestia ipc call buddy toggle
PanelWindow {
    id: win

    property bool loaded: false
    property bool placed: false

    visible: loaded && state.enabled
    screen: Quickshell.screens[0]
    WlrLayershell.layer: WlrLayer.Top    // app toàn màn hình che được
    WlrLayershell.namespace: "quantum-buddy"
    exclusionMode: ExclusionMode.Normal  // không đè lên bar và dock
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    mask: Region {
        item: mochi.hitArea
        Region { item: mochi.menuOpen ? mochi.menuArea : null }
    }

    // lần đầu có kích thước: đặt Mochi về chỗ cũ (lưu theo tỉ lệ màn hình)
    function place(): void {
        if (placed || !loaded || mochi.width <= 0 || mochi.height <= 0)
            return;
        mochi.petX = state.x * (mochi.width - mochi.petW);
        mochi.petY = state.y * (mochi.height - mochi.petH);
        placed = true;
        mochi.speak("Xin chào! Mình là Mochi", 3);
    }

    function remember(): void {
        state.x = mochi.petX / Math.max(1, mochi.width - mochi.petW);
        state.y = mochi.petY / Math.max(1, mochi.height - mochi.petH);
        file.writeAdapter();
    }

    function setEnabled(on: bool): void {
        state.enabled = on;
        mochi.menuOpen = false;
        file.writeAdapter();
    }

    onLoadedChanged: place()

    FileView {
        id: file
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/buddy.json"
        printErrors: false
        onLoaded: win.loaded = true
        onLoadFailed: error => { if (error === FileViewError.FileNotFound) win.loaded = true; }

        JsonAdapter {
            id: state
            property bool enabled: true
            property real x: 0.9
            property real y: 1.0
        }
    }

    IpcHandler {
        target: "buddy"
        function toggle(): void { win.setEnabled(!state.enabled); }
        function show(): void { win.setEnabled(true); }
        function hide(): void { win.setEnabled(false); }
        function wave(): void { mochi.wave(); }
        function feed(): void { mochi.feed(); }
        function sleep(): void { mochi.toggleSleep(); }
    }

    BuddyPet {
        id: mochi
        anchors.fill: parent
        dark: Theme.dark
        running: win.visible
        onWidthChanged: win.place()
        onHeightChanged: win.place()
        onDropped: win.remember()
        onHideRequested: win.setEnabled(false)
    }
}
