import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import Quickshell.Wayland
import qs.services

// Linh vật nổi trên desktop: lớp trong suốt phủ màn hình, chỉ thân linh vật (và menu)
// nhận chuột. Kéo để đổi chỗ, click để vuốt ve, chuột phải mở menu (đổi nhân vật).
// Chỉ đọc dữ liệu (CPU, thời tiết, con trỏ) khi nhân vật cần đến nó đang hiện.
// Bật/tắt: qs -c caelestia ipc call buddy toggle · đi dạo quanh viền màn hình: ... ipc call buddy roam
PanelWindow {
    id: win

    readonly property bool loaded: BuddyState.loaded
    property bool placed: false
    readonly property string who: visible ? BuddyState.character : ""
    readonly property var battery: UPower.displayDevice

    function setCharacter(id: string): void { BuddyState.setCharacter(id); }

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
        running: win.who === "muop" && mochi.running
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

    visible: loaded && BuddyState.enabled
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
        mochi.petX = BuddyState.x * (mochi.width - mochi.petW);
        mochi.petY = BuddyState.y * (mochi.height - mochi.petH);
        placed = true;
        mochi.speak(mochi.hello(), 3);
    }

    function remember(): void {
        BuddyState.setPlace(mochi.petX / Math.max(1, mochi.width - mochi.petW),
                            mochi.petY / Math.max(1, mochi.height - mochi.petH));
    }

    function setRoam(on: bool): void {
        BuddyState.setRoam(on);
        mochi.speak(on ? "Đi dạo thôi!" : "Mình ở yên đây nhé", 2);
    }

    function setEnabled(on: bool): void {
        BuddyState.setEnabled(on);
        mochi.menuOpen = false;
    }

    onLoadedChanged: place()

    IpcHandler {
        target: "buddy"
        function toggle(): void { win.setEnabled(!BuddyState.enabled); }
        function show(): void { win.setEnabled(true); }
        function hide(): void { win.setEnabled(false); }
        function wave(): void { mochi.wave(); }
        function feed(): void { mochi.feed(); }
        function sleep(): void { mochi.toggleSleep(); }
        function character(id: string): void { win.setCharacter(id); }
        function roam(): void { win.setRoam(!BuddyState.roam); }
    }

    // trả lời xong mà khung đã đóng và đang tắt tiếng thì linh vật báo một câu
    Connections {
        target: Assistant
        function onAnswered() {
            if (!Assistant.open && !Settings.assistant.voice)
                mochi.speak("Mình trả lời xong rồi", 5);
        }
    }

    BuddyPet {
        id: mochi
        anchors.fill: parent
        dark: Theme.dark
        character: BuddyState.character
        load: SysInfo.cpu
        weather: Weather.ready ? Weather.code : -1
        night: !Weather.day
        battery: win.battery?.isLaptopBattery ? win.battery.percentage : -1
        charging: win.battery?.state === UPowerDeviceState.Charging || win.battery?.state === UPowerDeviceState.FullyCharged
        notifs: Notifs.count
        updates: Updates.count
        assistant: Assistant.state
        voice: Assistant.level
        // onChatRequested: Assistant.toggle()   // TẠM TẮT trợ lý
        onCharacterChosen: id => win.setCharacter(id)
        // không ai nhìn thấy (app toàn màn hình, khoá máy, màn hình chờ) thì không vẽ
        running: win.visible && !Shell.locked && !Shell.away && !(Wm.active?.fullscreen ?? false)
        onWidthChanged: win.place()
        onHeightChanged: win.place()
        roam: BuddyState.roam
        onDropped: win.remember()
        onSettled: win.remember()
        onRoamToggled: win.setRoam(!BuddyState.roam)
        onHideRequested: win.setEnabled(false)
    }
}
