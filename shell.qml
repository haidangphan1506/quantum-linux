//@ pragma UseQApplication
// Íconos: QS_ICON_THEME (quantum-shell-start) si existe; si no, el pragma IconTheme (MacTahoe, igual que GTK).
//@ pragma IconTheme MacTahoe
// NO forzar QSG_RENDER_LOOP=threaded: con ese loop QtQuick llama a los image providers
// (QIcon, QSvgHandler, QImageReader/QFactoryLoader) desde el render thread, y esas APIs
// no son thread-safe. Era la causa de los segfault en libQt6Svg/libQt6Gui
// (crash reports 2026-12-01, 2026-12-06, 2026-12-07 19:38 y 20:12).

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
// import "modules/assistant"   // TẠM TẮT trợ lý
import "modules/desktop"
import "modules/windowmenu"

// Quantum Shell: el escritorio de Quantum Linux.
// Primero aparece la pantalla de carga (liviana) y el resto se carga de fondo, sin
// bloquear; cuando está todo listo, la pantalla se desvanece y aparece el escritorio.
ShellRoot {
    // Ajustes del Sistema → Hyprland (mouse, trackpad, teclado, Night Shift, escala…)
    readonly property bool hyprApply: HyprApply.inputParams !== null

    // vigila red, Bluetooth, audio y portapapeles desde que arranca el shell (avisa si se caen)
    Component.onCompleted: {
        Health.init();
        Power.init();
        Backup.init();
        ScreenTime.init();
        Apps.loadPackages();      // crea Apps ya: limpia y repone las apps fijadas en el dock
    }

    Splash {
        desktopReady: desktop.item !== null
        onSessionStarted: {
            Sounds.play("startup");
            // Ajustes → General → Elementos de inicio («Abrir al iniciar sesión» de macOS)
            for (const id of Settings.apps.login ?? [])
                Apps.entry(id)?.execute();
        }
    }

    LazyLoader {
        id: desktop
        activeAsync: true
        Scope {
            Background {}
            // efecto genie curvo al ocultar/mostrar ventanas por el dock (minimize.lua)
            GenieFx {}
            // Barra de menús (estilo macOS) + dock
            Bar {}
            DockHost {}
            Lock {}
            Popups {}
            NotifCenter {}
            Osd {}
            Screenshot {}
            Preview {}
            ClipboardHistory {}
            Spotlight {}
            AppsPopup {}
            ControlCenter {}
            BluetoothPopup {}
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
            HotCorners {}
            // menú del botón verde (como macOS)
            WindowMenu {}
            Desktop {}
            // Trợ lý giọng nói (Super+D)
            // AssistantPanel {}   // TẠM TẮT trợ lý
        }
    }
}
