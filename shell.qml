//@ pragma UseQApplication
// Icons: QS_ICON_THEME (quantum-shell-start) if present; otherwise the IconTheme pragma (MacTahoe, same as GTK).
//@ pragma IconTheme MacTahoe
// DO NOT force QSG_RENDER_LOOP=threaded: with that loop QtQuick calls the image providers
// (QIcon, QSvgHandler, QImageReader/QFactoryLoader) from the render thread, and those APIs
// are not thread-safe. It was the cause of segfaults in libQt6Svg/libQt6Gui
// (crash reports 2026-12-01, 2026-12-06, 2026-12-07 19:38 and 20:12).

import QtQuick
import Quickshell
import qs.services
import "modules"
import "modules/bar"
import "modules/launcher"
import "modules/activitymonitor"
import "modules/controlcenter"
import "modules/wallpapers"
import "modules/notifications"
import "modules/personalize"
import "modules/osd"
import "modules/screenshot"
import "modules/session"
import "modules/lock"
import "modules/updates"
import "modules/screensaver"
import "modules/overview"
import "modules/switcher"
import "modules/launchpad"
import "modules/about"
import "modules/effects"
import "modules/preview"
import "modules/stage"
import "modules/buddy"

// Quantum Shell: the Quantum Linux desktop.
// First the (lightweight) loading screen appears and the rest loads underneath, without
// blocking; when everything is ready, the screen fades and the desktop appears.
ShellRoot {
    // System Settings → Hyprland (mouse, trackpad, keyboard, Night Shift, scale…)
    readonly property bool hyprApply: HyprApply.inputLua !== ""

    // watches network, Bluetooth, audio and clipboard from shell startup (notifies if they go down)
    Component.onCompleted: Health.check();

    Splash {
        desktopReady: desktop.item !== null
        onSessionStarted: {
            Sounds.play("startup");
            // Settings → General → Login Items (macOS "Open at Login")
            for (const id of Settings.apps.login ?? [])
                Apps.entry(id)?.execute();
        }
    }

    LazyLoader {
        id: desktop
        activeAsync: true
        Scope {
            Background {}
            // curved genie effect when hiding/showing windows via the dock (minimize.lua)
            GenieFx {}
            // Menu bar (macOS style) + dock
            Bar {}
            DockHost {}
            Lock {}
            Popups {}
            Osd {}
            Screenshot {}
            Preview {}
            ClipboardHistory {}
            Spotlight {}
            ControlCenter {}
            WallpaperPicker {}
            Personalize {}
            ActivityMonitor {}
            About {}
            SessionMenu {}
            RebootPrompt {}
            InstallPopup {}
            Screensaver {}
            Overview {}
            Switcher {}
            Launchpad {}
            StageManager {}
            // Mochi, linh vật nổi trên desktop
            Buddy {}
        }
    }
}
