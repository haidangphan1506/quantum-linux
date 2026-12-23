import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.services
import qs.components

// Personalize (Super + P): changes how the desktop looks and behaves.
// It is a normal window (moves, minimizes and appears in the bar). Changes
// apply instantly; "Undo changes" reverts to how it was when opened.
// Only exists while open, to avoid using memory.
Scope {
    LazyLoader {
        active: Shell.personalizeOpen

        FloatingWindow {
            id: win

            title: I18n.t("System Settings")
            // Size of macOS System Settings: medium window (not 3/4 of the screen)
            readonly property var scr: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
            implicitWidth: Math.min(1060, Math.round((scr?.width ?? 1920) * 0.8))
            implicitHeight: Math.min(740, Math.round((scr?.height ?? 1080) * 0.8))
            width: implicitWidth
            height: implicitHeight
            minimumSize: Qt.size(820, 480)
            color: Theme.surface
            visible: true
            onVisibleChanged: if (!visible) Shell.personalizeOpen = false

            // Order, names and groups like the macOS System Settings sidebar
            // (Tahoe): Wi-Fi/Bluetooth · General…Wallpaper · Notifications/Sound ·
            // Lock Screen · Mouse/Trackpad. "Styles" is specific to Quantum and goes last.
            // g: group (separated by a line); k: icon color; p: "parent" page
            // (not shown in the sidebar, opened from it, e.g. General → About).
            readonly property var pages: [
                { id: "wifi", g: 1, t: "Wi-Fi", h: I18n.t("Wireless networks, passwords and connection details."), i: "wifi", k: "#007AFF", c: wifiPage },
                { id: "bluetooth", g: 1, t: "Bluetooth", h: I18n.t("Pair headphones, keyboards and other devices."), i: "bluetooth", k: "#007AFF", c: bluetoothPage },
                { id: "bandwidth", g: 1, t: I18n.t("Bandwidth"), h: I18n.t("Network speed, priority and limit for each app."), i: "speed", k: "#34C759", c: bandwidthPage },
                { id: "notifications", g: 2, t: I18n.t("Notifications"), h: I18n.t("Previews, Do Not Disturb and per-app notifications."), i: "notifications", k: "#FF3B30", c: notificationsPage },
                { id: "sounds", g: 2, t: I18n.t("Sound"), h: I18n.t("Sound effects, output and input."), i: "volume_up", k: "#FF2D55", c: soundsPage },
                { id: "general", g: 3, t: I18n.t("General"), ht: I18n.t("Appearance"), h: I18n.t("Appearance, accent color and scroll bars."), i: "settings", k: "#8E8E93", c: generalPage },
                { id: "system", g: 3, t: I18n.t("System"), h: I18n.t("About, updates, storage, language, date and time."), i: "computer", k: "#8E8E93", c: systemPage },
                { id: "appearance", g: 3, t: I18n.t("Appearance"), h: I18n.t("Light or dark mode, accent color, glass, icons and text."), i: "contrast", k: "#3A3A3C", c: appearancePage },
                { id: "desktop", g: 4, t: I18n.t("Desktop & Dock"), h: I18n.t("Dock, taskbar, default browser and windows."), i: "dock_to_bottom", k: "#3A3A3C", c: desktopPage },
                { id: "display", g: 4, t: I18n.t("Displays"), h: I18n.t("Text size, brightness, Night Shift and color."), i: "light_mode", k: "#007AFF", c: displayPage },
                { id: "wallpaper", g: 4, t: I18n.t("Wallpaper"), h: I18n.t("Quantum wallpapers, the live wallpaper and your photos."), i: "wallpaper", k: "#32ADE6", c: wallpaperPage },
                { id: "pet", g: 4, t: I18n.t("Desktop pet"), h: I18n.t("A pet that wanders around your desktop."), i: "pets", k: "#FF9500", c: petPage },
                { id: "lock", g: 4, t: I18n.t("Lock Screen"), h: I18n.t("Screen saver, locking and lock screen cards."), i: "lock", k: "#3A3A3C", c: lockPage },
                { id: "battery", g: 4, t: I18n.t("Battery"), h: I18n.t("Level, Low Power Mode and battery health."), i: "battery_full", k: "#34C759", c: batteryPage },
                { id: "keyboard", g: 5, t: I18n.t("Keyboard"), h: I18n.t("Key repeat, keyboard backlight, shortcuts and layout."), i: "keyboard", k: "#8E8E93", c: keyboardPage },
                { id: "mouse", g: 5, t: I18n.t("Mouse"), h: I18n.t("Speed, scrolling, secondary click and pointer."), i: "mouse", k: "#8E8E93", c: mousePage },
                { id: "trackpad", g: 5, t: I18n.t("Trackpad"), h: I18n.t("Tap to click, secondary click, scrolling and gestures."), i: "touchpad_mouse", k: "#8E8E93", c: trackpadPage },
                // inside General
                { id: "about", g: 9, p: "system", t: I18n.t("About"), h: I18n.t("Computer, processor, memory, displays and storage."), i: "info", k: "#8E8E93", c: aboutPage },
                { id: "update", g: 9, p: "system", t: I18n.t("Software Update"), h: I18n.t("Check for and install updates."), i: "system_update_alt", k: "#8E8E93", c: updatePage },
                { id: "storage", g: 9, p: "system", t: I18n.t("Storage"), h: I18n.t("What uses your disk and how to free up space."), i: "hard_drive", k: "#8E8E93", c: storagePage },
                { id: "login", g: 9, p: "system", t: I18n.t("Login Items"), h: I18n.t("Apps that open when you log in."), i: "list", k: "#8E8E93", c: loginPage },
                { id: "language", g: 9, p: "system", t: I18n.t("Language & Region"), h: I18n.t("Quantum's language and date and time formats."), i: "language", k: "#007AFF", c: languagePage },
                { id: "datetime", g: 9, p: "system", t: I18n.t("Date & Time"), h: I18n.t("Automatic time, time zone and 24-hour format."), i: "schedule", k: "#007AFF", c: dateTimePage },
                { id: "apps", g: 9, p: "system", t: I18n.t("Applications"), h: I18n.t("Show or hide apps in the menu and see which package they come from."), i: "apps", k: "#FF9500", c: appsPage },
            ]
            // Ids from before reordering like macOS (shortcuts and saved settings)
            function resolve(id: string): string {
                return ({ colors: "appearance", bar: "desktop", windows: "desktop", input: "mouse" })[id] ?? id;
            }
            property string query: ""
            property string current: pages.some(p => p.id === resolve(Settings.ui.page)) ? resolve(Settings.ui.page) : "general"
            readonly property var page: pages.find(p => p.id === current)
            property bool confirmReset: false
            readonly property bool scrolled: flick.contentY > 4

            // History for the toolbar back / forward arrows (like macOS)
            property var history: [current]
            property int histPos: 0
            readonly property bool canBack: histPos > 0 || !!page.p
            function go(id: string): void {
                id = resolve(id);
                if (id === current || !pages.some(p => p.id === id)) return;
                history = history.slice(0, histPos + 1).concat([id]);
                histPos = history.length - 1;
                current = id;
                Settings.setUi("page", id);
            }
            // without history, "back" on a subpage returns to its page (About → General)
            function back(): void {
                if (histPos > 0) { histPos--; current = history[histPos]; }
                else if (page.p) go(page.p);
            }
            function forward(): void { if (histPos < history.length - 1) { histPos++; current = history[histPos]; } }

            Component.onCompleted: { Settings.snapshot(); Updates.check(); }

            Component { id: generalPage; GeneralPage { host: win } }
            Component { id: systemPage; SystemPage { host: win } }
            Component { id: aboutPage; AboutPage {} }
            Component { id: updatePage; SoftwareUpdatePage {} }
            Component { id: storagePage; StoragePage {} }
            Component { id: loginPage; LoginItemsPage {} }
            Component { id: languagePage; LanguagePage {} }
            Component { id: dateTimePage; DateTimePage {} }
            Component { id: appsPage; AppsPage {} }
            Component { id: wifiPage; WifiPage {} }
            Component { id: bluetoothPage; BluetoothPage {} }
            Component { id: bandwidthPage; BandwidthPage {} }
            Component { id: batteryPage; BatteryPage {} }
            Component { id: appearancePage; AppearancePage {} }
            Component { id: desktopPage; DesktopDockPage {} }
            Component { id: displayPage; DisplayPage {} }
            Component { id: wallpaperPage; WallpaperPage {} }
            Component { id: notificationsPage; NotificationsPage {} }
            Component { id: soundsPage; SoundsPage {} }
            Component { id: lockPage; LockPage {} }
            Component { id: petPage; PetPage {} }
            Component { id: keyboardPage; KeyboardPage {} }
            Component { id: mousePage; MousePage {} }
            Component { id: trackpadPage; TrackpadPage {} }

            // pages link to each other (e.g. About → Storage)
            Connections {
                target: Shell
                function onSettingsGo(page: string): void { win.go(page); }
            }

            Shortcut { sequence: "Escape"; onActivated: Shell.personalizeOpen = false }

            // To test without a mouse: qs ipc call personalize page appearance
            IpcHandler {
                target: "personalize"
                function page(id: string): void { win.go(id); }
                function advanced(on: bool): void { Settings.setUi("advanced", on); }
                function scroll(y: real): void { flick.contentY = y; }
            }

            RowLayout {
                anchors.fill: parent
                spacing: 0

                // ---------------------------------------------- sidebar
                PersonalizeSidebar { host: win }

                // --------------------------------------------------- content
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    PersonalizeHeader { host: win }


                    Flickable {
                        id: flick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentHeight: loader.height + 40
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        // centered content with max width, like the macOS right panel
                        Loader {
                            id: loader
                            width: Math.min(flick.width - 48, 1100)
                            x: (flick.width - width) / 2
                            y: 8
                            sourceComponent: win.page.c
                            // soft entrance when changing section
                            opacity: 0
                            onLoaded: { flick.contentY = 0; fade.restart(); }
                            NumberAnimation on opacity { id: fade; from: 0; to: 1; duration: Theme.anim; easing.type: Easing.OutCubic }
                            transform: Translate { y: (1 - loader.opacity) * 14 }
                        }

                        // thin scroll bar
                        Rectangle {
                            visible: flick.contentHeight > flick.height
                            x: flick.width - 8
                            y: flick.contentY + flick.visibleArea.yPosition * flick.height
                            width: 4
                            height: flick.visibleArea.heightRatio * flick.height
                            radius: 2
                            color: Theme.alpha(Theme.fg, 0.25)
                            opacity: Settings.appearance.scrollBars === "always" || flick.moving ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                        }
                    }
                }
            }
        }
    }
}
