import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.services

// Linh vật nổi trên desktop: lớp trong suốt phủ màn hình, chỉ thân linh vật (và menu)
// nhận chuột. Kéo để đổi chỗ, click để vuốt ve, chuột phải mở menu (đổi nhân vật).
// Chỉ đọc dữ liệu (CPU, thời tiết, con trỏ) khi nhân vật cần đến nó đang hiện.
// Bật/tắt: qs -c caelestia ipc call buddy toggle
PanelWindow {
    id: win

    property bool loaded: false
    property bool placed: false
    readonly property string who: visible ? state.character : ""
    readonly property var battery: UPower.displayDevice

    function setCharacter(id: string): void {
        if (!["mochi", "may", "dom", "bit", "muop", "nam"].includes(id))
            return;
        state.character = id;
        state.enabled = true;
        file.writeAdapter();
    }

    // Đốm: bật đo CPU
    property bool measuring: false
    function measure(on: bool): void {
        if (on === measuring)
            return;
        measuring = on;
        SysInfo.barUsers += on ? 1 : -1;
    }
    Component.onDestruction: measure(false)

    onWhoChanged: {
        measure(who === "dom");
        if (who === "may")
            Weather.refresh();
    }

    // Mây: Weather tự giới hạn một lần mỗi 30 phút
    Timer {
        interval: 5 * 60 * 1000
        repeat: true
        running: win.who === "may"
        onTriggered: Weather.refresh()
    }

    // Mướp: Wayland không cho biết vị trí con trỏ ngoài cửa sổ mình, phải hỏi Hyprland
    Timer {
        interval: 250
        repeat: true
        running: win.who === "muop"
        onTriggered: cursor.running = true
    }
    Process {
        id: cursor
        command: ["hyprctl", "cursorpos"]
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.split(",").map(Number);
                if (p.length !== 2 || p.some(isNaN))
                    return;
                // gần đúng: bỏ qua phần lề mà bar/dock chiếm, lệch vài chục px không đáng kể
                mochi.cursorX = p[0] - win.screen.x;
                mochi.cursorY = p[1] - win.screen.y - (win.screen.height - mochi.height);
            }
        }
    }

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
        mochi.speak(mochi.hello(), 3);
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
            property string character: "mochi"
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
        function character(id: string): void { win.setCharacter(id); }
    }

    BuddyPet {
        id: mochi
        anchors.fill: parent
        dark: Theme.dark
        character: state.character
        load: SysInfo.cpu
        weather: Weather.ready ? Weather.code : -1
        night: !Weather.day
        battery: win.battery?.isLaptopBattery ? win.battery.percentage : -1
        charging: win.battery?.state === UPowerDeviceState.Charging || win.battery?.state === UPowerDeviceState.FullyCharged
        notifs: Notifs.count
        updates: Updates.count
        onCharacterChosen: id => win.setCharacter(id)
        running: win.visible
        onWidthChanged: win.place()
        onHeightChanged: win.place()
        onDropped: win.remember()
        onHideRequested: win.setEnabled(false)
    }
}
