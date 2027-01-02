pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower

// Lleva los Ajustes del Sistema a Hyprland y a las apps (sin quantum-theme):
//  · Mouse, trackpad y teclado → hl.config({ input = … }) (al iniciar y al cambiar).
//  · Night Shift y ajustes de imagen → un screen shader de Hyprland.
//  · Escala de cada pantalla → hl.monitor (se recuerda en display.scales).
//  · Animaciones y borde de ventanas, botones de las apps GTK y modo claro/oscuro
//    (gsettings) → solo cuando el usuario los cambia, para no pisar la config a mano.
// Tras `hyprctl reload` (configreloaded) se vuelve a aplicar lo que es de Quantum.
Singleton {
    id: root

    readonly property var m: Settings.mouse
    readonly property var t: Settings.touchpad
    readonly property var k: Settings.keyboard
    readonly property var d: Settings.display

    // Los cambios «solo cuando el usuario los hace» se ignoran hasta un rato después de
    // leer settings.json (al cargarlo, los valores pasan de los de fábrica a los guardados).
    property bool ready: false
    Timer {
        running: Settings.loaded
        interval: 2500
        onTriggered: {
            root.ready = true;
            root.syncColorScheme();     // Herdr, apps GTK/libadwaita y portales siguen el tema del shell
            if (Settings.windows.doubleClick !== "fill") root.applyDblClick();
            root.applyScales();
        }
    }

    // Todo lo arma y comprueba quantumd (tema «hypr»): aquí solo se mandan valores. Sin daemon no
    // hay ajustes que aplicar; al (re)conectar se vuelve a aplicar todo.
    readonly property bool live: Settings.loaded && Daemon.connected
    onLiveChanged: if (live) reapply.restart()
    function hypr(method: string, params: var): void {
        if (!live) return;
        Daemon.call("hypr", method, params, (data, error) => {
            if (error) console.warn("HyprApply:", method, error.code, error.message);
        });
    }

    // ------------------------------------------------------------------ entrada
    readonly property var inputParams: ({
        mouse: { speed: m.speed, accel: m.accel, natural: m.natural, scrollSpeed: m.scrollSpeed, leftHanded: m.leftHanded },
        touchpad: { speed: t.speed, tapToClick: t.tapToClick, natural: t.natural, disableWhileTyping: t.disableWhileTyping,
                    scrollSpeed: t.scrollSpeed, clickMethod: t.clickMethod },
        keyboard: { layout: k.layout, variant: k.variant, options: k.options, repeatRate: k.repeatRate, repeatDelay: k.repeatDelay }
    })
    function applyInput(): void { hypr("input", inputParams); }
    onInputParamsChanged: inputTimer.restart()
    Timer { id: inputTimer; interval: 200; onTriggered: root.applyInput() }

    // Tamaño del puntero (Mouse → Tamaño del puntero)
    Connections {
        target: Settings.mouse
        function onCursorSizeChanged(): void {
            if (!root.ready) return;
            cursorTheme.running = true;
        }
    }
    Process {
        id: cursorTheme
        command: ["gsettings", "get", "org.gnome.desktop.interface", "cursor-theme"]
        stdout: StdioCollector {
            onStreamFinished: {
                const size = Settings.mouse.cursorSize;
                Hypr.setCursor(text.trim().replace(/^'|'$/g, ""), size);
                Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "cursor-size", String(size)]);
            }
        }
    }

    // ------------------------------------------------- Night Shift e imagen
    // Night Shift activo ahora: manual, o dentro del horario elegido
    property bool nightNow: false
    function inWindow(from: string, to: string): bool {
        const now = new Date();
        const cur = now.getHours() * 60 + now.getMinutes();
        const p = s => { const a = s.split(":"); return parseInt(a[0]) * 60 + parseInt(a[1] || 0); };
        const a = p(from), b = p(to);
        return a <= b ? cur >= a && cur < b : cur >= a || cur < b;
    }
    function updateNight(): void {
        nightNow = d.nightLight && (d.nightMode !== "schedule" || inWindow(d.nightFrom, d.nightTo));
    }
    Timer { interval: 30000; repeat: true; running: true; triggeredOnStart: true; onTriggered: root.updateNight() }
    Connections {
        target: Settings.display
        function onNightLightChanged(): void { root.updateNight(); }
        function onNightModeChanged(): void { root.updateNight(); }
        function onNightFromChanged(): void { root.updateNight(); }
        function onNightToChanged(): void { root.updateNight(); }
    }

    readonly property bool imageNeutral: d.brightness === 1 && d.contrast === 1 && d.gamma === 1 && d.saturation === 1
    readonly property var shaderParams: ({ temperature: nightNow ? d.temperature : null, brightness: d.brightness,
                                           contrast: d.contrast, gamma: d.gamma, saturation: d.saturation })
    property bool shaderSet: false     // el shader actual es nuestro (para no borrar uno ajeno)
    onShaderParamsChanged: shaderTimer.restart()
    Timer { id: shaderTimer; interval: 120; onTriggered: root.applyShader() }
    function applyShader(): void {
        if (!live) return;
        const ours = nightNow || !imageNeutral;
        if (ours || shaderSet) hypr("shader", shaderParams);
        shaderSet = ours;
    }

    // ------------------------------------------------------------- pantallas
    // Lo elegido en Pantallas (resolución, escala, posición): se aplica al iniciar y al
    // reconectar el monitor. `o` sustituye lo guardado (para probar antes de confirmar).
    function applyMonitor(name: string, o: var): void {
        hypr("monitor", { output: name, mode: o?.mode ?? (d.modes ?? {})[name] ?? "preferred",
                          place: o?.place ?? (d.places ?? {})[name] ?? "", scale: o?.scale ?? (d.scales ?? {})[name] ?? 0 });
    }
    function applyScales(): void {
        const names = new Set([].concat(Object.keys(d.scales ?? {}), Object.keys(d.modes ?? {}), Object.keys(d.places ?? {})));
        for (const n of names) applyMonitor(n, null);
    }

    // ---------------------------------------- ventanas y apps (solo al cambiar)
    property bool lookTouched: false
    function applyLook(): void {
        const w = Settings.windows, ap = Settings.appearance;
        hypr("look", { animations: w.animations !== "none", borderSize: w.borderSize,
                       opacity: ap.glass.windows ? ap.windowOpacity : 1, blur: ap.blur });
    }
    function touchLook(): void { if (!ready) return; lookTouched = true; applyLook(); }
    // Doble clic en la barra de título (hyprbars): llenar (3/4 ↔ completa), minimizar o nada
    property bool dblTouched: false
    function applyDblClick(): void {
        hypr("double_click", { action: Settings.windows.doubleClick });
    }
    Connections {
        target: Settings.windows
        function onDoubleClickChanged(): void { if (!root.ready) return; root.dblTouched = true; root.applyDblClick(); }
    }
    Connections {
        target: Settings.appearance
        function onWindowOpacityChanged(): void { root.touchLook(); }
        function onBlurChanged(): void { root.touchLook(); }
        // íconos de las apps (GTK / Qt con gsettings)
        function onIconThemeChanged(): void {
            if (!root.ready) return;
            const names = { papirus: Theme.dark ? "Papirus-Dark" : "Papirus", tela: "Tela", fluent: "Fluent", whitesur: "WhiteSur",
                            colloid: "Colloid", candy: "candy-icons", mactahoe: Theme.dark ? "MacTahoe-dark" : "MacTahoe" };
            const n = names[Settings.appearance.iconTheme];
            if (n) Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "icon-theme", n]);
        }
    }
    Connections {
        target: Settings.appearance.glass
        function onWindowsChanged(): void { root.touchLook(); }
    }
    Connections {
        target: Settings.windows
        function onAnimationsChanged(): void { root.touchLook(); }
        function onBorderSizeChanged(): void { root.touchLook(); }
        // botones de las apps con barra propia (GTK): a la izquierda como macOS o a la derecha
        function onButtonsLeftChanged(): void {
            if (!root.ready) return;
            Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.wm.preferences", "button-layout",
                                     Settings.windows.buttonsLeft ? "close,minimize,maximize:" : ":minimize,maximize,close"]);
        }
    }
    function syncColorScheme(): void {
        Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "color-scheme", Theme.dark ? "prefer-dark" : "prefer-light"]);
    }
    // Modo claro / oscuro también para apps GTK 4 / libadwaita y portales
    Connections {
        target: Theme
        function onDarkChanged(): void {
            if (root.ready)
                Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "color-scheme", Theme.dark ? "prefer-dark" : "prefer-light"]);
        }
    }

    // ------------------------------------- barra de título (hyprbars) según el tema
    // Los colores de titlebar.lua salen de un archivo de esquema fijo; aquí siguen al tema real
    // del shell (claro/oscuro, color de fondo) y cambian al instante.
    function hex(c: color, a: real): string {
        const h = v => ("0" + Math.round(v * 255).toString(16)).slice(-2);
        return "rgba(" + h(c.r) + h(c.g) + h(c.b) + h(a) + ")";
    }
    readonly property var barColors: ({ bar: hex(Theme.surfaceContainer, 0.94), text: hex(Theme.fg, 1),
                                        idle: hex(Theme.fg, Theme.dark ? 0.22 : 0.15) })
    function applyBar(): void { hypr("bar_colors", barColors); }
    onBarColorsChanged: barTimer.restart()
    Timer { id: barTimer; interval: 150; onTriggered: root.applyBar() }

    // ------------------------------------------- Modo de bajo consumo (Batería)
    // Cuando toca, pasa a «ahorro de energía»; al dejar de tocar vuelve al modo de antes.
    readonly property string lowPower: Settings.power.lowPower
    readonly property bool lowActive: lowPower === "always" || (lowPower === "battery" && UPower.onBattery) || (lowPower === "adapter" && !UPower.onBattery)
    property int profileBefore: PowerProfile.Balanced
    onLowActiveChanged: {
        if (lowActive) {
            if (PowerProfiles.profile !== PowerProfile.PowerSaver) profileBefore = PowerProfiles.profile;
            PowerProfiles.profile = PowerProfile.PowerSaver;
        } else if (PowerProfiles.profile === PowerProfile.PowerSaver) {
            PowerProfiles.profile = profileBefore;
        }
    }

    // ------------------------------------------------------- tras recargar
    Connections {
        target: Hyprland
        function onRawEvent(event: HyprlandEvent): void {
            if (event.name === "configreloaded")
                reapply.restart();
            else if (event.name === "monitoradded" || event.name === "monitoraddedv2")
                scaleTimer.restart();
        }
    }
    Timer {
        id: reapply
        interval: 400
        onTriggered: {
            root.applyInput();
            root.applyBar();
            root.shaderSet = false;
            root.applyShader();
            root.applyScales();
            if (root.lookTouched) root.applyLook();
            if (root.dblTouched || Settings.windows.doubleClick !== "fill") root.applyDblClick();
        }
    }
    Timer { id: scaleTimer; interval: 800; onTriggered: root.applyScales() }

    Component.onCompleted: {
        if (lowActive && PowerProfiles.profile !== PowerProfile.PowerSaver) {
            profileBefore = PowerProfiles.profile;
            PowerProfiles.profile = PowerProfile.PowerSaver;
        }
    }
}
