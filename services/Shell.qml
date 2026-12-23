pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Interface state (which panel is open). Keyboard shortcuts are
// defined by Wayfire (command plugin) and call: qs -c quantum ipc call shell <function>
Singleton {
    id: root

    property bool clipboardOpen: false
    property bool spotlightOpen: false
    property bool controlCenterOpen: false
    property bool sessionOpen: false
    property bool wallpapersOpen: false
    property bool personalizeOpen: false
    property bool activityOpen: false
    property bool aboutOpen: false
    property bool gameMode: false
    property bool stageManager: false   // updated by StageManager.qml

    // Cử chỉ vuốt 3 ngón dọc (Hyprland -> IPC `shell swipe up|down`):
    //  lên  = đóng Launchpad nếu đang mở, nếu không thì mở Mission Control
    //  xuống = đóng Mission Control nếu đang mở, nếu không thì mở Launchpad
    property bool overviewOpen: false     // updated by Overview.qml
    property bool launchpadOpen: false    // updated by Launchpad.qml
    signal overviewRequest(string fn)
    signal launchpadRequest(string fn)
    function swipe(dir: string): void {
        if (dir === "up") {
            if (launchpadOpen) launchpadRequest("close");
            else overviewRequest("open");
        } else if (dir === "down") {
            if (overviewOpen) overviewRequest("close");
            else launchpadRequest("open");
        }
    }
    // The control center showing the Wi-Fi network list
    property bool wifiPage: false
    property bool btPage: false
    signal lockRequested

    // Image and video preview (Quick Look): the dock (stack folders) and the menu request it here.
    // Always opens (does not toggle), so a double click does not open and close it.
    signal previewRequested(string path)
    function canPreview(path: string): bool {
        return /\.(png|jpe?g|webp|gif|bmp|svg|avif|tiff?|mp4|webm|mkv|mov|m4v|avi)$/i.test(path ?? "");
    }
    function preview(path: string): void { previewRequested(path); }

    function closeAll(): void {
        clipboardOpen = false;
        spotlightOpen = false;
        controlCenterOpen = false;
        sessionOpen = false;
        wallpapersOpen = false;
        wifiPage = false;
        btPage = false;
    }

    function toggleClipboard(): void {
        const opening = !clipboardOpen;
        closeAll();
        clipboardOpen = opening;
    }

    function toggleSpotlight(): void {
        const opening = !spotlightOpen;
        closeAll();
        spotlightOpen = opening;
    }

    function toggleControlCenter(): void {
        const opening = !controlCenterOpen;
        closeAll();
        controlCenterOpen = opening;
    }

    // Opens the control center on the Wi-Fi networks page.
    function openWifi(): void {
        closeAll();
        wifiPage = true;
        controlCenterOpen = true;
    }

    // Opens the control center on the Bluetooth devices page.
    function openBluetooth(): void {
        closeAll();
        btPage = true;
        controlCenterOpen = true;
    }

    function toggleWallpapers(): void {
        const opening = !wallpapersOpen;
        closeAll();
        wallpapersOpen = opening;
    }

    function toggleSession(): void {
        const opening = !sessionOpen;
        closeAll();
        sessionOpen = opening;
    }

    function lock(): void {
        closeAll();
        lockRequested();
    }

    // Personalize is a normal window: opening it does not close panels, nor do they close it.
    // Personalize window in Hyprland (by its title)
    function personalizeToplevel(): var {
        const t = I18n.t("System Settings");
        return Hyprland.toplevels.values.find(h => h.title === t && h.wayland?.appId === "org.quickshell") ?? null;
    }

    function personalize(): void {
        // As in macOS: if already open but covered by other windows, bring it to front
        // (hyprlands/minimize.lua → cael_activate) instead of closing it.
        const t = personalizeOpen ? personalizeToplevel() : null;
        if (t && Hyprland.activeToplevel !== t) {
            const a = t.address.startsWith("0x") ? t.address : "0x" + t.address;
            Quickshell.execDetached(["hyprctl", "eval", `cael_activate('${a}')`]);
            return;
        }
        closeAll();
        personalizeOpen = !personalizeOpen;
    }

    // Activity Monitor: normal shell window; if already open but covered, bring it to front.
    function activityToplevel(): var {
        return Hyprland.toplevels.values.find(h => h.title === "Activity Monitor" && h.wayland?.appId === "org.quickshell") ?? null;
    }
    function toggleActivity(): void {
        const t = activityOpen ? activityToplevel() : null;
        if (t && Hyprland.activeToplevel !== t) {
            const a = t.address.startsWith("0x") ? t.address : "0x" + t.address;
            Quickshell.execDetached(["hyprctl", "eval", `cael_activate('${a}')`]);
            return;
        }
        activityOpen = !activityOpen;
    }

    // Quantum Store: separate app (apps/store, its own Quickshell process). The launcher
    // brings the window to front if already open. arg: "" | "updates" | "installed" | "search" + q…
    function openStore(arg: string, value: string): void {
        Quickshell.execDetached([Quickshell.shellDir + "/apps/store/quantum-store", arg ?? "", value ?? ""]);
    }

    // System Settings already open: go to another page (pages use this to link to each other)
    signal settingsGo(string page)

    // Opens Personalize straight on a page (e.g. "display" from night light)
    function personalizePage(page: string): void {
        closeAll();
        Settings.setUi("page", page);
        personalizeOpen = true;
    }

    function openAbout(): void {
        closeAll();
        aboutOpen = true;
    }

    function toggleNightLight(): void {
        Settings.set("display", "nightLight", !Settings.display.nightLight);
    }

    // Game mode: removes all animations (shell + Hyprland) and effects to gain FPS.
    function setGameMode(on: bool): void {
        gameMode = on;
        Quickshell.execDetached(["sh", "-c", "command -v quantum-theme >/dev/null && exec quantum-theme gamemode " + (on ? "on" : "off") + "; exit 0"]);
        // Hyprland: disables (or restores) all compositor animations, blur and shadows
        Quickshell.execDetached(["hyprctl", "eval",
            `hl.config({ animations = { enabled = ${!on} }, decoration = { blur = { enabled = ${!on} }, shadow = { enabled = ${!on} } } })`]);
    }

    IpcHandler {
        target: "shell"

        function swipe(dir: string): void { root.swipe(dir); }
        function swipeState(): string { return `overview=${root.overviewOpen} launchpad=${root.launchpadOpen}`; }
        function spotlight(): void { root.toggleSpotlight(); }
        function preview(file: string): void { root.preview(file); }
        function clipboard(): void { root.toggleClipboard(); }
        function controlCenter(): void { root.toggleControlCenter(); }
        function wifi(): void { root.openWifi(); }
        function bluetooth(): void { root.openBluetooth(); }
        function session(): void { root.toggleSession(); }
        function wallpapers(): void { root.toggleWallpapers(); }
        function personalize(): void { root.personalize(); }
        function activityMonitor(): void { root.toggleActivity(); }
        function store(): void { root.openStore("", ""); }
        function about(): void { root.openAbout(); }
        function nightLight(): void { root.toggleNightLight(); }
        function sound(name: string): void { Sounds.play(name); }
        function lock(): void { root.lock(); }
        function gameMode(): void { root.setGameMode(!root.gameMode); }
        function brightnessUp(): void { Brightness.step(0.05); }
        function brightnessDown(): void { Brightness.step(-0.05); }
        // show / hide bar and dock: qs -c quantum ipc call shell chrome
        function chrome(): void { Settings.setPath("layout.chromeHidden", !Settings.layout.chromeHidden); }
    }
}
