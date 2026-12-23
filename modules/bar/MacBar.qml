import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import qs.services
import qs.components

// Top bar in "attached" mode with the macOS menu bar style:
//  logo · App (bold) · File · Edit · View · Window · Help    ...   status · search · control center · date and time
// Wayland apps do not export their menus, so File/Edit/View send the standard
// keyboard shortcut to the active window (hl.dsp.send_shortcut); in terminals, with Ctrl+Shift.
// Window actions use the functions in ~/.config/hypr/hyprlands/minimize.lua.
Item {
    id: root

    required property var window
    property bool compact: false

    // When switching workspace the active window is "none" for an instant: unfiltered,
    // the menus and app name flicker. The value is applied only once it settles.
    readonly property var rawWin: Wm.active && !Wm.isMinimized(Wm.active) ? Wm.active : null
    property var win: null
    onRawWinChanged: settle.restart()
    Component.onCompleted: win = rawWin
    Timer {
        id: settle
        interval: 150
        onTriggered: root.win = root.rawWin
    }
    readonly property string appId: win ? (win.appId ?? "") : ""
    readonly property string appName: win ? Wm.nameFor(appId, win.title ?? "") : "Quantum"
    readonly property bool isTerminal: ["kitty", "foot", "Alacritty", "alacritty", "org.wezfurlong.wezterm", "com.mitchellh.ghostty", "ghostty", "konsole", "org.gnome.Console", "xterm"].includes(appId)

    // Hyprland address of the active window (saved when opening a menu)
    property string addr: ""
    property MacMenu openMenu: null

    function grabAddr(): void {
        const a = Hyprland.activeToplevel?.address ?? "";
        root.addr = a === "" ? "" : (a.startsWith("0x") ? a : "0x" + a);
    }
    function sel(): string { return root.addr ? `address:${root.addr}` : "activewindow"; }
    function hyprEval(code: string): void { Quickshell.execDetached(["hyprctl", "eval", code]); }
    function hyprDispatch(code: string): void { Quickshell.execDetached(["hyprctl", "dispatch", code]); }
    function closeMenus(): void { if (root.openMenu) root.openMenu.close(); }

    // Keyboard shortcut → active window. term: different shortcut for terminals (or null = same)
    function keys(mods: string, key: string): void {
        hyprDispatch(`hl.dsp.send_shortcut({ mods = "${mods}", key = "${key}", window = "${root.sel()}" })`);
    }
    function label(mods: string, key: string): string {
        const k = { equal: "+", minus: "−", comma: ",", Delete: "Del" }[key] ?? (key.length === 1 ? key.toUpperCase() : key);
        return (mods ? mods.split(" ").map(m => m === "CTRL" ? "Ctrl" : m === "SHIFT" ? "Shift" : m === "ALT" ? "Alt" : m).join("+") + "+" : "") + k;
    }
    // Menu entry that sends a shortcut; in terminals Shift is added if termShift
    function shortcut(text: string, mods: string, key: string, termShift: bool): var {
        const m = termShift && root.isTerminal ? mods + " SHIFT" : mods;
        return { text: text, shortcut: root.label(m, key), enabled: !!root.win, action: () => root.keys(m, key) };
    }

    // Menu bar button: text or logo, rounded highlight on hover / open
    component MenuButton: MouseArea {
        id: btn
        property string text: ""
        property bool bold: false
        property bool logo: false
        property MacMenu menu: null
        implicitWidth: (logo ? 18 : label.implicitWidth) + 20
        implicitHeight: 24
        hoverEnabled: true
        onClicked: {
            root.grabAddr();
            if (root.openMenu && root.openMenu !== menu) root.openMenu.close();
            menu.toggle();
        }
        // as in macOS: with a menu open, hovering another opens it
        onContainsMouseChanged: {
            if (containsMouse && root.openMenu && root.openMenu.visible && root.openMenu !== menu) {
                root.openMenu.close();
                menu.open();
            }
        }
        Rectangle {
            anchors.fill: parent
            radius: 5
            color: btn.menu && btn.menu.visible ? Theme.alpha(Theme.fg, 0.22)
                 : btn.containsMouse ? Theme.alpha(Theme.fg, 0.12) : "transparent"
        }
        Image {
            visible: btn.logo
            anchors.centerIn: parent
            width: 17
            height: 17
            source: Quickshell.shellDir + "/assets/quantum-mark.svg"
            sourceSize: Qt.size(40, 40)
        }
        Txt {
            id: label
            visible: !btn.logo
            anchors.centerIn: parent
            text: btn.text
            font.pixelSize: 13
            font.weight: btn.bold ? Font.Bold : Font.Normal
        }
    }

    component BarMenu: MacMenu {
        id: bm
        barWindow: root.window
        onOpened: root.openMenu = bm
        onVisibleChanged: if (!visible && root.openMenu === bm) root.openMenu = null
    }

    // ---------- left ----------
    RowLayout {
        anchors.left: parent.left
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 0

        MenuButton { id: logoBtn; logo: true; menu: sysMenu }
        MenuButton { id: appBtn; text: root.appName; bold: true; menu: appMenu; Layout.maximumWidth: root.width * 0.25 }
        MenuButton { id: fileBtn; text: I18n.t("File"); menu: fileMenu; visible: !!root.win && !root.compact }
        MenuButton { id: editBtn; text: I18n.t("Edit"); menu: editMenu; visible: !!root.win }
        MenuButton { id: viewBtn; text: I18n.t("View"); menu: viewMenu; visible: !!root.win && !root.compact }
        MenuButton { id: winBtn; text: I18n.t("Window"); menu: winMenu; visible: !!root.win }
        MenuButton { id: helpBtn; text: I18n.t("Help"); menu: helpMenu }
    }

    // System menu (the "apple")
    BarMenu {
        id: sysMenu
        anchorItem: logoBtn
        items: [
            { text: I18n.t("About This Computer"), action: () => Shell.openAbout() },
            { separator: true },
            { text: I18n.t("System Settings") + "…", action: () => Shell.personalize() },
            { text: I18n.t("Wallpapers") + "…", action: () => Shell.toggleWallpapers() },
            { separator: true },
            { text: I18n.t("Force Quit ") + root.appName, enabled: !!root.win, action: () => root.hyprDispatch(`hl.dsp.window.kill({ window = "${root.sel()}" })`) },
            { separator: true },
            { text: I18n.t("Sleep"), action: () => Quickshell.execDetached(["systemctl", "suspend"]) },
            { text: I18n.t("Restart") + "…", action: () => Shell.toggleSession() },
            { text: I18n.t("Shut Down") + "…", action: () => Shell.toggleSession() },
            { separator: true },
            { text: I18n.t("Lock the Screen"), action: () => Shell.lock() },
            { text: I18n.t("Log out") + "…", action: () => Shell.toggleSession() }
        ]
    }

    // Active app menu
    BarMenu {
        id: appMenu
        anchorItem: appBtn
        items: [
            { text: I18n.t("Hide ") + root.appName, enabled: !!root.win, action: () => root.hyprEval(`cael_minimize('${root.addr}')`) },
            { text: I18n.t("Hide Others"), enabled: !!root.win, action: () => root.hyprEval(`cael_hide_others('${root.addr}')`) },
            { text: I18n.t("Show All"), action: () => root.hyprEval("cael_show_all()") },
            { separator: true },
            { text: I18n.t("Quit ") + root.appName, enabled: !!root.win, shortcut: "Super+X", action: () => root.hyprEval(`cael_close('${root.addr}')`) }
        ]
    }

    BarMenu {
        id: fileMenu
        anchorItem: fileBtn
        items: [
            root.shortcut(I18n.t("New window"), "CTRL", "n", true),
            root.shortcut(I18n.t("New Tab"), "CTRL", "t", true),
            root.shortcut(I18n.t("Open") + "…", "CTRL", "o", false),
            { separator: true },
            root.shortcut(I18n.t("Save"), "CTRL", "s", false),
            root.shortcut(I18n.t("Save As") + "…", "CTRL SHIFT", "s", false),
            root.shortcut(I18n.t("Print") + "…", "CTRL", "p", false),
            { separator: true },
            root.shortcut(I18n.t("Close Tab"), "CTRL", "w", true)
        ]
    }

    BarMenu {
        id: editMenu
        anchorItem: editBtn
        items: [
            root.shortcut(I18n.t("Undo"), "CTRL", "z", false),
            root.shortcut(I18n.t("Redo"), "CTRL SHIFT", "z", false),
            { separator: true },
            root.shortcut(I18n.t("Cut"), "CTRL", "x", false),
            root.shortcut(I18n.t("Copy"), "CTRL", "c", true),
            root.shortcut(I18n.t("Paste"), "CTRL", "v", true),
            root.shortcut(I18n.t("Select All"), "CTRL", "a", false),
            { separator: true },
            root.shortcut(I18n.t("Search") + "…", "CTRL", "f", true),
            { separator: true },
            { text: I18n.t("Clipboard History"), action: () => Shell.toggleClipboard() }
        ]
    }

    BarMenu {
        id: viewMenu
        anchorItem: viewBtn
        items: [
            root.shortcut(I18n.t("Zoom In"), "CTRL", "equal", true),
            root.shortcut(I18n.t("Zoom Out"), "CTRL", "minus", true),
            root.shortcut(I18n.t("Actual Size"), "CTRL", "0", false),
            { separator: true },
            root.shortcut(I18n.t("Reload"), "CTRL", "r", false),
            { separator: true },
            { text: I18n.t("Full Screen"), enabled: !!root.win, action: () => root.hyprDispatch(`hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle", window = "${root.sel()}" })`) }
        ]
    }

    BarMenu {
        id: winMenu
        anchorItem: winBtn
        items: [
            { text: I18n.t("Minimize"), action: () => root.hyprEval(`cael_minimize('${root.addr}')`) },
            { text: I18n.t("Resize (3/4 ↔ full)"), action: () => root.hyprEval(`cael_toggle_size('${root.addr}')`) },
            { text: I18n.t("Center"), action: () => root.hyprDispatch(`hl.dsp.window.center({ window = "${root.sel()}" })`) },
            { text: I18n.t("Pin on All Desktops"), action: () => root.hyprDispatch(`hl.dsp.window.pin({ window = "${root.sel()}" })`) },
            { separator: true },
            { text: I18n.t("Show All"), action: () => root.hyprEval("cael_show_all()") },
            { separator: true },
            { text: I18n.t("Close window"), shortcut: "Super+X", action: () => root.hyprEval(`cael_close('${root.addr}')`) }
        ]
    }

    BarMenu {
        id: helpMenu
        anchorItem: helpBtn
        items: [
            { text: I18n.t("Search Apps") + "…", action: () => Shell.toggleSpotlight() },
            { text: I18n.t("Quantum Assistant"), action: () => Shell.toggleAi() },
            { separator: true },
            { text: I18n.t("Keyboard Shortcuts"), action: () => Quickshell.execDetached(["kitty", "--title", I18n.t("Keyboard Shortcuts"), "--hold", Quickshell.shellDir + "/scripts/keybinds.sh"]) }
        ]
    }

    // ---------- right ----------

    component BarIcon: MouseArea {
        id: ib
        property string icon: ""
        property bool active: false
        implicitWidth: 30
        implicitHeight: 24
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        Rectangle {
            anchors.fill: parent
            radius: 5
            color: ib.containsMouse || ib.active ? Theme.alpha(Theme.fg, 0.12) : "transparent"
        }
        Icon { anchors.centerIn: parent; text: ib.icon; size: 17 }
    }

    RowLayout {
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        // Chấm đỏ mientras se graba la pantalla (clic: detener)
        RecordIndicator {}
        Tray { window: root.window; visible: Settings.dock.showTray && items.length > 0 }
        // Claude Code usage: chat context and what is left of the 5 h and weekly limits (click: details)
        ClaudeMeter { window: root.window; visible: Settings.layout.topBar.showClaude }

        // Network speed ↑/↓ (click: Settings → Bandwidth)
        Loader {
            active: Settings.layout.topBar.showNetSpeed
            visible: active
            sourceComponent: NetSpeed {}
        }
        // Temperature, CPU and RAM in real time (click: detail panel)
        Loader {
            active: Settings.layout.topBar.showSysMon
            visible: active
            sourceComponent: SysMonitor { barWindow: root.window; compact: root.compact }
        }
        Status { implicitHeight: 24; radius: 5 }
        // Date and time on one line, normal weight: "T7 31 thg 10  16:15"
        // Informational only: clicking does not open the panel (dashboard)
        Item {
            id: clockBtn
            MouseArea { id: clockHover; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
            HoverTip {
                target: clockBtn
                hovered: clockHover.containsMouse
                text: I18n.date(clock.date, I18n.lang === "en" ? "dddd, MMMM d, yyyy" : "dddd, d MMMM yyyy")
            }
            implicitWidth: clockTxt.implicitWidth + 16
            implicitHeight: 24
            SystemClock {
                id: clock
                precision: Settings.clock.showSeconds ? SystemClock.Seconds : SystemClock.Minutes
            }
            Txt {
                id: clockTxt
                anchors.centerIn: parent
                font.pixelSize: 13
                text: (root.compact || !Settings.clock.showDate ? "" : clock.date.toLocaleDateString(I18n.locale, Settings.clock.showWeekday ? "ddd d MMM" : "d MMM") + "   ")
                    + Qt.formatDateTime(clock.date, (Settings.clock.format24h ? "HH:mm" : "h:mm") + (Settings.clock.showSeconds ? ":ss" : "")
                        + (Settings.clock.format24h ? "" : " AP"))
            }
        }
    }
}
