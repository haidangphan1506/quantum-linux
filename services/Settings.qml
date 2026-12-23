pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// User settings (~/.config/quantum/settings.json), shared with
// Quantum Center, Personalize and quantum-theme.
Singleton {
    id: root

    readonly property string path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/settings.json"

    property alias appearance: adapter.appearance
    property alias windows: adapter.windows
    property alias keyboard: adapter.keyboard
    property alias notifications: adapter.notifications
    property alias dock: adapter.dock
    property alias layout: adapter.layout
    property alias clock: adapter.clock
    property alias ui: adapter.ui
    property alias lock: adapter.lock
    property alias sounds: adapter.sounds
    property alias display: adapter.display
    property alias mouse: adapter.mouse
    property alias touchpad: adapter.touchpad
    property alias apps: adapter.apps
    property alias screensaver: adapter.screensaver
    property alias power: adapter.power

    // Factory values of everything visual (= "Quantum" style). Styles are
    // applied on top of this, so a style always looks the same.
    readonly property var defaults: ({
        appearance: { mode: "light", dynamicColors: false, accent: "#6A5CFF", panelOpacity: 0.86, blur: true, textScale: 1.0,
                      glass: { bar: true, dock: true, panels: true, windows: false }, windowOpacity: 0.9 },
        layout: { chromeHidden: false, topBar: { floating: false, showApp: true, showSysMon: true, showNetSpeed: true, showClaude: true } },
        dock: { floating: true, align: "center", size: "medium", autohide: false, showSearch: true, showStart: true, showTray: true, showUpdates: true, showDownloads: true },
        clock: { format24h: true, showDate: true, showSeconds: false },
        lock: { left: ["weather", "fetch", "media"], right: ["stats", "notifs"], showNotifContent: false, city: "" },
        windows: { tiling: false, corners: "soft", animations: "normal", openAnimation: "zoom", minimizeAnimation: "zoom", buttonsLeft: false,
                   wobbly: false, titleHeight: 34, borderSize: 1 }
    })
    readonly property var visualSections: ["appearance", "layout", "dock", "clock", "windows", "lock"]

    // The file is written only after it has been read: if something changes a setting right at
    // shell startup or reload (before reading it), factory values would be written
    // over the user's.
    property bool loaded: false
    function save(): void {
        if (loaded)
            file.writeAdapter();
    }

    // ---------------------------------------------------- undo (Personalize)
    property var _snapshot: null
    property bool changed: false

    // Saves how everything was when Personalize was opened.
    function snapshot(): void {
        _snapshot = visualState();
        changed = false;
    }

    function undo(): void {
        if (!_snapshot)
            return;
        setMany(_snapshot);
        changed = false;
    }

    // Copy of the visual sections (without pinned apps).
    function visualState(): var {
        const out = {};
        for (const sec of visualSections)
            out[sec] = _read(adapter[sec], defaults[sec]);
        out.appearance.wallpaper = adapter.appearance.wallpaper;
        out.ui = { style: adapter.ui.style };
        return out;
    }

    // Reads from a JsonObject the same keys that `template` has.
    function _read(node: var, template: var): var {
        const out = {};
        for (const k of Object.keys(template))
            out[k] = Array.isArray(template[k]) ? Array.from(node[k] ?? [])
                   : template[k] !== null && typeof template[k] === "object" ? _read(node[k], template[k]) : node[k];
        return out;
    }

    // ------------------------------------------------------------- writing
    function _merge(target: var, src: var): void {
        for (const k of Object.keys(src)) {
            const v = src[k];
            if (v !== null && typeof v === "object" && !Array.isArray(v) && target[k] !== undefined && typeof target[k] === "object")
                _merge(target[k], v);
            else if (target[k] !== undefined)
                target[k] = v;
        }
    }

    function _deepMerge(a: var, b: var): var {
        const out = JSON.parse(JSON.stringify(a));
        for (const k of Object.keys(b || {})) {
            const v = b[k];
            out[k] = v !== null && typeof v === "object" && !Array.isArray(v) && typeof out[k] === "object"
                ? _deepMerge(out[k], v) : v;
        }
        return out;
    }

    // Asks quantum-theme to regenerate colors and configs.
    function applyTheme(): void {
        applyTimer.restart();
    }

    function set(section: string, key: string, value: var): void {
        if (adapter[section] === undefined)
            return;
        adapter[section][key] = value;
        if (key !== "wallpaper" && key !== "iconTheme" && !["display", "mouse", "touchpad", "sounds", "apps", "notifications", "screensaver", "keyboard", "power"].includes(section))   // not part of styles
            adapter.ui.style = "custom";
        changed = true;
        root.save();
        applyTheme();
    }

    // Changes a nested key: setPath("layout.topBar.floating", false)
    function setPath(dotted: string, value: var): void {
        const parts = dotted.split(".");
        let node = adapter;
        for (let i = 0; i < parts.length - 1; i++)
            node = node[parts[i]];
        node[parts[parts.length - 1]] = value;
        adapter.ui.style = "custom";
        changed = true;
        root.save();
        applyTheme();
    }

    // Merges several settings at once (a single write and a single quantum-theme).
    function setMany(obj: var): void {
        if (!obj || typeof obj !== "object")
            return;
        for (const sec of Object.keys(obj))
            if (adapter[sec] !== undefined && typeof obj[sec] === "object")
                _merge(adapter[sec], obj[sec]);
        if (!obj.ui && Object.keys(obj).some(k => !["display", "mouse", "touchpad", "sounds", "notifications", "screensaver", "keyboard", "apps", "power"].includes(k)))
            adapter.ui.style = "custom";
        changed = true;
        root.save();
        applyTheme();
    }

    // Restores everything visual to how Quantum ships (including wallpaper).
    function resetAll(): void {
        const v = _deepMerge(defaults, { appearance: { wallpaper: "quantum:live" } });
        v.ui = { style: "quantum" };
        setMany(v);
    }

    // State of the Personalize window (does not change the desktop look).
    function setUi(key: string, value: var): void {
        adapter.ui[key] = value;
        root.save();
    }

    function setPinned(list: var): void {
        adapter.dock.pinned = list;
        root.save();
    }

    // Files and folders pinned next to the trash (not part of styles)
    function setStacks(list: var): void {
        adapter.dock.stacks = list;
        root.save();
    }

    // App usage (does not change the style or reapply the theme)
    function setUsage(usage: var): void {
        adapter.apps.usage = usage;
        root.save();
    }

    Timer {
        interval: 60000
        repeat: true
        running: root.appearance.mode === "auto"
        onTriggered: themeProc.running = true
    }

    Timer {
        id: applyTimer
        interval: 250
        onTriggered: themeProc.running = true
    }

    Process {
        id: themeProc
        command: ["sh", "-c", "command -v quantum-theme >/dev/null && exec quantum-theme apply; exit 0"]
    }

    // For those who prefer editing files: ~/.config/quantum/wayfire-user.ini applies on save
    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/wayfire-user.ini"
        watchChanges: true
        printErrors: false
        onFileChanged: root.applyTheme()
    }

    FileView {
        id: file
        path: root.path
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        // On a new system the file does not exist yet and cannot be watched: it is created
        // with factory values so changes from other programs
        // (quantum-theme, Quantum Center) reach the shell.
        onLoadFailed: error => { if (error === FileViewError.FileNotFound) { root.loaded = true; writeAdapter(); } }
        // 1.0 factory taskbar (with Fotón and the Store): if nobody
        // changed it, move to the new, cleaner one. If you customized it, it is left alone.
        onLoaded: {
            root.loaded = true;
            let pins = adapter.dock.pinned ?? [];
            if (pins.join(",") === "org.gnome.Nautilus,firefox,foton,quantum-store,kitty,quantum-center")
                pins = ["org.gnome.Nautilus", "firefox", "kitty", "quantum-center"];
            // Personalize is pinned by its .desktop (quantum-personalize); previously pinned by the
            // window (org.quickshell), which has no .desktop and never appeared in the bar.
            if (pins.includes("org.quickshell") && !pins.includes("quantum-personalize"))
                pins = pins.map(p => p === "org.quickshell" ? "quantum-personalize" : p);
            // Files (quantum-files) replaces Nautilus in the bar, once only
            if (!adapter.ui.filesPinned && pins.includes("org.gnome.Nautilus") && !pins.includes("quantum-files"))
                pins = pins.map(p => p === "org.gnome.Nautilus" ? "quantum-files" : p);
            if (pins.join(",") !== (adapter.dock.pinned ?? []).join(","))
                root.setPinned(pins);
            if (!adapter.ui.filesPinned) root.setUi("filesPinned", true);
        }

        JsonAdapter {
            id: adapter

            property JsonObject appearance: JsonObject {
                property string mode: "light"            // dark | light | auto (by schedule)
                property string lightFrom: "07:00"       // auto mode: light from…
                property string lightTo: "18:00"         // …until
                property bool dynamicColors: false
                property string accent: "#6A5CFF"
                property string wallpaper: "quantum:live"
                property string iconTheme: "papirus"     // papirus | tela | fluent | whitesur | colloid | candy
                property real panelOpacity: 0.86
                property bool liquid: true               // liquid glass across the shell (panels, bar, menus, Dock)
                property bool blur: true
                property real textScale: 1.0
                property bool darkerBars: false          // darker colors in bar and Dock
                property bool wallpaperTint: true        // wallpaper tints windows
                property string scrollBars: "auto"       // auto | always | scrolling
                property bool scrollJump: false          // click on the bar: jump to the next page
                // Glass effect (Personalize): which parts are translucent with blur
                property JsonObject glass: JsonObject {
                    property bool bar: true
                    property bool dock: true
                    property bool panels: true
                    property bool windows: false
                }
                property real windowOpacity: 0.9
            }
            property JsonObject windows: JsonObject {
                property bool tiling: false
                property string corners: "soft"          // sharp | soft | round
                property string animations: "normal"     // none | fast | normal | smooth
                property string openAnimation: "zoom"    // zoom | fade | fire | spin
                property string minimizeAnimation: "zoom" // zoom | squeezimize | none
                property bool buttonsLeft: false
                property bool wobbly: false
                property int titleHeight: 34
                property int borderSize: 1
                property string doubleClick: "fill"      // title bar double click: fill | minimize | none (hyprbars)
            }
            property JsonObject keyboard: JsonObject {
                property string layout: ""
                property string variant: ""
                property string options: "grp:alt_shift_toggle"
                property int repeatRate: 25              // keys per second while held (Hyprland input:repeat_rate)
                property int repeatDelay: 600            // ms before repeating (input:repeat_delay)
            }
            // Display: night light and picture settings (applied by quantum-display)
            property JsonObject display: JsonObject {
                property bool nightLight: false
                property string nightMode: "manual"      // manual | sunset | schedule
                property string nightFrom: "21:00"
                property string nightTo: "07:00"
                property int temperature: 4000           // kelvin (6500 = neutral)
                property real brightness: 1.0            // software brightness (0.3..1)
                property real contrast: 1.0              // 0.5..1.5
                property real gamma: 1.0                 // 0.5..2
                property real saturation: 1.0            // 0..2 (Wayfire filter if not 1)
                property var scales: ({})                // scale chosen per display { "eDP-1": 1.25 } (HyprApply)
            }
            // Mouse and touchpad (go to the [input] section of wayfire.ini)
            property JsonObject mouse: JsonObject {
                property real speed: 0                   // -1..1
                property bool accel: true                // false = flat profile (no acceleration)
                property bool natural: false
                property real scrollSpeed: 1.0
                property bool leftHanded: false
                property int cursorSize: 24
            }
            property JsonObject touchpad: JsonObject {
                property real speed: 0
                property bool tapToClick: true
                property bool natural: true
                property bool disableWhileTyping: true
                property real scrollSpeed: 1.0
                property string clickMethod: "clickfinger"   // clickfinger (two fingers) | button-areas (corner)
            }
            // App menu: ids hidden by hand and ids shown even if the .desktop says NoDisplay=true.
            // Does not touch the system .desktop files.
            property JsonObject apps: JsonObject {
                property var hidden: []
                property var shown: []
                // times each app was opened: { "<id>": { n: count, t: last time (ms) } } → "Most Used"
                property var usage: ({})
                property var login: []                   // apps opened at login (General → Login Items)
                property var order: []                   // app order in launchpad (ids); anything not here goes at the end, A→Z
            }
            property JsonObject notifications: JsonObject {
                property bool dnd: false
                property var apps: []                    // apps that have ever notified (for the Notifications list)
                property var muted: []                   // apps without popups or sound
            }
            property JsonObject dock: JsonObject {
                // apps pinned to the taskbar (.desktop ids)
                property var pinned: ["quantum-files", "firefox", "kitty", "quantum-center", "quantum-personalize"]
                property string position: "bottom"       // bottom | top | left | right
                property string style: "liquid"         // liquid | classic: dock look (liquid = macOS-style liquid glass)
                property string minimizeEffect: "genie"  // genie | scale: how a window minimizes and restores (minimize.lua + GenieFx)
                property bool floating: true
                property string align: "center"          // center | left
                property string size: "medium"           // small | medium | large
                property bool autohide: false
                property bool showSearch: true
                property bool showStart: true
                property bool showTray: true
                property bool showUpdates: true
                property bool showDownloads: true        // Downloads folder next to the trash
                property var stacks: []                  // files and folders pinned next to the trash (paths; dropped from the file manager)
                property bool magnify: true              // magnification on hover (like macOS)
                property real magnifyAmount: 0.55        // how much the icon grows (0.1..1)
                property bool showIndicators: true       // dot under open apps
                property bool animateOpen: true          // icon bounces when opening an app
            }
            property JsonObject layout: JsonObject {
                // ẩn barra superior y dock (aparecen al llevar el mouse al borde); Centro de control
                property bool chromeHidden: false
                property JsonObject topBar: JsonObject {
                    property bool floating: false    // false = macOS menu bar (full strip)
                    property bool showApp: true
                    property bool showSysMon: true   // temperature, CPU and RAM in the bar
                    property bool showNetSpeed: true // network upload/download speed
                    property bool showClaude: true   // Claude Code usage (5 h and 7 days)
                    property bool showSpotlight: true // search button (Spotlight)
                }
            }
            property JsonObject clock: JsonObject {
                property bool format24h: true
                property bool showDate: true
                property bool showSeconds: false
                property bool showWeekday: true          // «T7 31 thg 10» o «31 thg 10»
            }
            // Lock screen: cards on each side (in order) and privacy
            property JsonObject lock: JsonObject {
                property var left: ["weather", "fetch", "media"]
                property var right: ["stats", "notifs"]
                property bool showNotifContent: false
                property string city: ""
            }
            // Màn hình chờ: mưa ký tự kiểu Matrix sau «timeout» giây không dùng máy
            property JsonObject screensaver: JsonObject {
                property bool enabled: true
                property int timeout: 600
            }
            // Battery: "Low Power Mode" as in macOS (applied by HyprApply with power-profiles-daemon)
            property JsonObject power: JsonObject {
                property string lowPower: "never"        // never | always | battery | adapter
            }
            // System sounds
            property JsonObject sounds: JsonObject {
                property string pack: "quantum"          // quantum | cristal | zen | espacial | minimo | burbujas | piano | synthwave
                property bool enabled: true
                property bool startup: true
                property real volume: 0.6
                property bool volumeFeedback: true       // play on volume change
            }
            property JsonObject ui: JsonObject {
                property bool filesPinned: false         // Nautilus has already been swapped for Files in the bar
                property bool advanced: false
                property string style: "quantum"
                property string page: "general"
                property string lang: "vi"               // interface language: vi | en (I18n)
            }
        }
    }
}
