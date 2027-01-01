pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Estado de la interfaz (qué panel está abierto). Los atajos de teclado los
// define Wayfire (plugin command) y llaman a: qs -c quantum ipc call shell <función>
Singleton {
    id: root

    property bool clipboardOpen: false
    property bool spotlightOpen: false
    property bool appsOpen: false         // ventana «Aplicaciones» (modules/launcher/AppsPopup.qml)
    property bool controlCenterOpen: false
    property bool sessionOpen: false
    property bool wallpapersOpen: false
    property bool personalizeOpen: false
    property bool activityOpen: false
    property bool aboutOpen: false
    property bool gameMode: false
    property bool widgetEdit: false       // galería de widgets del escritorio (modules/desktop)
    property bool notifCenterOpen: false
    property bool away: false             // sin usar el equipo (lo actualiza Screensaver.qml)
    property bool stageManager: false   // lo actualiza StageManager.qml

    // Cử chỉ vuốt 3 ngón dọc (Hyprland -> IPC `shell swipe up|down`):
    //  lên  = đóng Launchpad nếu đang mở, nếu không thì mở Mission Control
    //  xuống = đóng Mission Control nếu đang mở, nếu không thì mở Launchpad
    property bool overviewOpen: false     // lo actualiza Overview.qml
    property bool launchpadOpen: false    // lo actualiza Launchpad.qml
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
    // El centro de control mostrando la lista de redes Wi-Fi
    property bool wifiPage: false
    property bool btPage: false           // menú Bluetooth (modules/controlcenter/BluetoothPopup.qml)
    signal lockRequested
    property bool locked: false           // lo actualiza Lock.qml

    // Vista previa (Quick Look) de imágenes y videos: el dock (carpetas en pila) y el menú la piden aquí.
    // Siempre abre (no alterna), así un doble clic no la abre y la cierra.
    signal previewRequested(string path)
    function canPreview(path: string): bool {
        return /\.(png|jpe?g|webp|gif|bmp|svg|avif|tiff?|mp4|webm|mkv|mov|m4v|avi)$/i.test(path ?? "");
    }
    function preview(path: string): void { previewRequested(path); }

    function closeAll(): void {
        clipboardOpen = false;
        spotlightOpen = false;
        appsOpen = false;
        controlCenterOpen = false;
        notifCenterOpen = false;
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

    function toggleApps(): void {
        const opening = !appsOpen;
        closeAll();
        appsOpen = opening;
    }

    function toggleControlCenter(): void {
        const opening = !controlCenterOpen;
        closeAll();
        controlCenterOpen = opening;
    }

    function toggleNotifCenter(): void {
        const opening = !notifCenterOpen;
        closeAll();
        notifCenterOpen = opening;
    }

    function screenPower(on: bool): void {
        Quickshell.execDetached(["hyprctl", "eval", `hl.dispatch(hl.dsp.dpms({ action = "${on ? "enable" : "disable"}" }))`]);
    }

    // Abre el centro de control en la página de redes Wi-Fi.
    function openWifi(): void {
        closeAll();
        wifiPage = true;
        controlCenterOpen = true;
    }

    // Abre (o cierra) el menú de Bluetooth.
    function openBluetooth(): void {
        const opening = !btPage;
        closeAll();
        btPage = opening;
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

    // Personalizar es una ventana normal: abrirla no cierra ni la cierran los paneles.
    // Ventana de Personalizar en Hyprland (por su título)
    function personalizeToplevel(): var {
        const t = I18n.t("Ajustes del Sistema");
        return Hyprland.toplevels.values.find(h => h.title === t && h.wayland?.appId === "org.quickshell") ?? null;
    }

    function personalize(): void {
        // Como en macOS: si ya está abierta pero tapada por otras ventanas, se trae al frente
        // (hyprlands/minimize.lua → cael_activate) en vez de cerrarla.
        const t = personalizeOpen ? personalizeToplevel() : null;
        if (t && Hyprland.activeToplevel !== t) {
            const a = t.address.startsWith("0x") ? t.address : "0x" + t.address;
            Quickshell.execDetached(["hyprctl", "eval", `cael_activate('${a}')`]);
            return;
        }
        closeAll();
        personalizeOpen = !personalizeOpen;
    }

    // Activity Monitor: ventana normal del shell; si ya está abierta pero tapada, se trae al frente.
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

    // Quantum Store: app aparte (apps/store, su propio proceso de Quickshell). El launcher
    // trae al frente la ventana si ya está abierta. arg: "" | "updates" | "installed" | "search" + q…
    function openStore(arg: string, value: string): void {
        Quickshell.execDetached([Quickshell.shellDir + "/apps/store/quantum-store", arg ?? "", value ?? ""]);
    }

    // Ajustes del Sistema ya abierto: ir a otra página (las páginas lo usan para enlazarse)
    signal settingsGo(string page)

    // Abre Personalizar directo en una página (ej. «display» desde la luz nocturna)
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

    // Modo juego: quita todas las animaciones (shell + Hyprland) y efectos para ganar FPS.
    function setGameMode(on: bool): void {
        gameMode = on;
        Quickshell.execDetached(["sh", "-c", "command -v quantum-theme >/dev/null && exec quantum-theme gamemode " + (on ? "on" : "off") + "; exit 0"]);
        // Hyprland: desactiva (o restaura) todas las animaciones, blur y sombras del compositor
        Quickshell.execDetached(["hyprctl", "eval",
            `hl.config({ animations = { enabled = ${!on} }, decoration = { blur = { enabled = ${!on} }, shadow = { enabled = ${!on} } } })`]);
    }

    IpcHandler {
        target: "shell"

        function swipe(dir: string): void { root.swipe(dir); }
        function swipeState(): string { return `overview=${root.overviewOpen} launchpad=${root.launchpadOpen}`; }
        function spotlight(): void { root.toggleSpotlight(); }
        function apps(): void { root.toggleApps(); }
        function widgets(): void { root.widgetEdit = !root.widgetEdit; }
        function preview(file: string): void { root.preview(file); }
        function clipboard(): void { root.toggleClipboard(); }
        function controlCenter(): void { root.toggleControlCenter(); }
        function notifications(): void { root.toggleNotifCenter(); }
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
        // mostrar / ocultar barra superior o dock (independientes):
        //   qs -c quantum ipc call shell bar   |   qs -c quantum ipc call shell dock
        function bar(): void { Settings.setPath("layout.chromeHidden", !Settings.layout.chromeHidden); }
        function dock(): void { Settings.set("dock", "hidden", !Settings.dock.hidden); }
    }
}
