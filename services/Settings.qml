pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Ajustes del usuario (~/.config/quantum/settings.json), compartidos con el
// Centro Quantum, Personalizar y quantum-theme.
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
    property alias assistant: adapter.assistant
    property alias desktop: adapter.desktop
    property alias corners: adapter.corners
    property alias backup: adapter.backup
    property alias privacy: adapter.privacy

    // Valores de fábrica de todo lo visual (= estilo «Quantum»). Los estilos se
    // aplican encima de esto, así un estilo siempre se ve igual.
    readonly property var defaults: ({
        appearance: { mode: "light", dynamicColors: false, accent: "#6A5CFF", panelOpacity: 0.86, blur: true, textScale: 1.0,
                      glass: { bar: true, dock: true, panels: true, windows: false }, windowOpacity: 0.9 },
        layout: { chromeHidden: false, topBar: { floating: false, showApp: true, showSysMon: true, showNetSpeed: true, showClaude: true } },
        dock: { hidden: false, floating: true, align: "center", size: "medium", autohide: false, showSearch: false, showStart: true, showTray: true, showUpdates: true, showDownloads: true },
        clock: { format24h: true, showDate: true, showSeconds: false },
        lock: { left: ["weather", "fetch", "media"], right: ["stats", "notifs"], showNotifContent: false, city: "" },
        windows: { tiling: false, corners: "soft", animations: "normal", openAnimation: "zoom", minimizeAnimation: "zoom", buttonsLeft: false,
                   wobbly: false, titleHeight: 34, borderSize: 1 }
    })
    readonly property var visualSections: ["appearance", "layout", "dock", "clock", "windows", "lock"]

    // quantumd (tema «settings») es el único que escribe settings.json. Aquí solo se refleja lo que
    // llega del daemon: cada cambio se aplica al instante en local y se manda al daemon, que lo guarda
    // y vuelve a publicar el árbol completo.
    property bool loaded: false

    DaemonTopic {
        topic: "settings"
        onReceived: d => { root.loaded = true; root._mirror(d, adapter, ""); }
    }

    // ---------------------------------------------------- deshacer (Personalizar)
    property var _snapshot: null
    property bool changed: false

    // Guarda cómo estaba todo al abrir Personalizar.
    function snapshot(): void {
        _snapshot = visualState();
        changed = false;
    }

    // true si hay algo visual distinto de como estaba al abrir Personalizar
    readonly property bool canUndo: _snapshot !== null && JSON.stringify(visualState()) !== JSON.stringify(_snapshot)

    function undo(): void {
        if (!_snapshot)
            return;
        setMany(_snapshot);
        changed = false;
    }

    // Copia de las secciones visuales (sin las apps fijadas).
    function visualState(): var {
        const out = {};
        for (const sec of visualSections)
            out[sec] = _read(adapter[sec], defaults[sec]);
        delete out.dock.pinned;
        delete out.dock.stacks;
        out.appearance.wallpaper = adapter.appearance.wallpaper;
        out.ui = { style: adapter.ui.style };
        return out;
    }

    // Lee de un JsonObject las mismas claves que tiene `template`.
    function _read(node: var, template: var): var {
        const out = {};
        for (const k of Object.keys(template))
            out[k] = Array.isArray(template[k]) ? Array.from(node[k] ?? [])
                   : template[k] !== null && typeof template[k] === "object" ? _read(node[k], template[k]) : node[k];
        return out;
    }

    // Propiedades «var» que son mapas con claves libres: se copian enteras, no clave a clave
    // (si no, las claves nuevas como una app recién usada se perderían).
    readonly property var _maps: ["display.scales", "display.modes", "display.places", "apps.usage", "desktop.widgetPos", "desktop.positions"]

    // Copia de `src` sobre `target`: solo claves que ya existen en `target`.
    function _mirror(src: var, target: var, path: string): void {
        for (const k of Object.keys(src)) {
            if (target[k] === undefined)
                continue;
            const v = src[k];
            const p = path ? path + "." + k : k;
            if (v !== null && typeof v === "object" && !Array.isArray(v) && typeof target[k] === "object" && !_maps.includes(p))
                _mirror(v, target[k], p);
            else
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

    // Pide a quantum-theme que regenere colores y configuraciones.
    function applyTheme(): void {
        applyTimer.restart();
    }

    // Cola de órdenes para quantumd: sale una a una (así llegan en orden) y, si el daemon está
    // caído o no puede guardar, se quedan aquí y se reintentan. Se pierden si el shell se reinicia.
    property var _outbox: []
    property bool _sending: false
    property bool _failed: false
    readonly property bool unsaved: _outbox.length > 0 && (!Daemon.connected || _failed)

    function _send(method: string, params: var, theme: bool): void {
        const item = { method: method, params: JSON.parse(JSON.stringify(params)), theme: theme,
                       // dos órdenes seguidas sobre lo mismo: basta la última (setMany nunca se junta)
                       key: method === "setMany" ? "" : method + " " + (params.section ?? "") + " " + (params.key ?? params.path ?? "") };
        const q = _outbox.slice();
        const last = q.length - 1;
        if (item.key && last >= (_sending ? 1 : 0) && q[last].key === item.key) {
            item.theme = item.theme || q[last].theme;
            q[last] = item;
        } else {
            q.push(item);
        }
        _outbox = q;
        _pump();
    }

    function _pump(): void {
        if (_sending || _outbox.length === 0 || !Daemon.connected)
            return;
        _sending = true;
        const item = _outbox[0];
        Daemon.call("settings", item.method, item.params, (res, err) => {
            root._sending = false;
            if (err) {
                console.warn("Settings:", item.method, err.code, err.message);
                // pasajero: se queda en la cola
                if (["disconnected", "busy", "failed", "stopped"].includes(err.code)) {
                    root._failed = err.code !== "disconnected";
                    retryTimer.restart();
                    return;
                }
            }
            root._failed = false;
            root._outbox = root._outbox.slice(1);
            if (!err && item.theme)
                root.applyTheme();
            root._pump();
        });
    }

    Timer { id: retryTimer; interval: 3000; onTriggered: root._pump() }
    Connections {
        target: Daemon
        // callLater: dentro del saludo, Daemon todavía está reenviando sus llamadas
        function onConnectedChanged(): void { if (Daemon.connected) Qt.callLater(root._pump); }
    }

    function set(section: string, key: string, value: var): void {
        if (adapter[section] === undefined)
            return;
        adapter[section][key] = value;
        if (key !== "wallpaper" && key !== "iconTheme" && !["display", "mouse", "touchpad", "sounds", "apps", "notifications", "screensaver", "keyboard", "power", "assistant", "desktop", "corners", "backup", "privacy"].includes(section))   // no son parte de los estilos
            adapter.ui.style = "custom";
        changed = true;
        _send("set", { section: section, key: key, value: value }, true);
    }

    // Cambia una clave anidada: setPath("layout.topBar.floating", false)
    function setPath(dotted: string, value: var): void {
        const parts = dotted.split(".");
        let node = adapter;
        for (let i = 0; i < parts.length - 1; i++)
            node = node[parts[i]];
        node[parts[parts.length - 1]] = value;
        adapter.ui.style = "custom";
        changed = true;
        _send("setPath", { path: dotted, value: value }, true);
    }

    // Mezcla varios ajustes de una vez (un solo mensaje al daemon y un solo quantum-theme).
    function setMany(obj: var): void {
        if (!obj || typeof obj !== "object")
            return;
        _mirror(obj, adapter, "");
        if (!obj.ui && Object.keys(obj).some(k => !["display", "mouse", "touchpad", "sounds", "notifications", "screensaver", "keyboard", "apps", "power", "assistant", "desktop", "corners", "backup", "privacy"].includes(k)))
            adapter.ui.style = "custom";
        changed = true;
        _send("setMany", { obj: obj }, true);
    }

    // Vuelve todo lo visual a como viene Quantum (incluido el fondo).
    function resetAll(): void {
        const v = _deepMerge(defaults, { appearance: { wallpaper: "quantum:live" } });
        v.ui = { style: "quantum" };
        setMany(v);
    }

    // Estado de la ventana Personalizar (no cambia el aspecto del escritorio).
    function setUi(key: string, value: var): void {
        adapter.ui[key] = value;
        _send("setUi", { key: key, value: value }, false);
    }

    function setPinned(list: var): void {
        adapter.dock.pinned = list;
        _send("setPinned", { list: list }, false);
    }

    // Archivos y carpetas fijados al lado de la papelera (no son parte de los estilos)
    function setStacks(list: var): void {
        adapter.dock.stacks = list;
        _send("setStacks", { list: list }, false);
    }

    // Uso de apps (no cambia el estilo ni vuelve a aplicar el tema)
    function setUsage(usage: var): void {
        adapter.apps.usage = usage;
        _send("setUsage", { usage: usage }, false);
    }

    Timer {
        interval: 60000
        repeat: true
        running: root.appearance.mode === "auto" && root._hasTheme
        onTriggered: themeProc.running = true
    }

    Timer {
        id: applyTimer
        interval: 250
        onTriggered: if (root._hasTheme) themeProc.running = true
    }

    Process {
        id: themeProc
        command: ["quantum-theme", "apply"]
    }
    // quantum-theme es opcional: se mira una vez (instalarlo después requiere reiniciar el shell)
    property bool _hasTheme: false
    Process {
        running: true
        command: ["sh", "-c", "command -v quantum-theme >/dev/null"]
        onExited: code => root._hasTheme = code === 0
    }

    // Quien prefiere editar archivos: ~/.config/quantum/wayfire-user.ini se aplica al guardarlo
    FileView {
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/wayfire-user.ini"
        watchChanges: true
        printErrors: false
        onFileChanged: root.applyTheme()
    }

    // Árbol local: espejo de lo que publica quantumd. Sus valores de fábrica son los del
    // estilo «Quantum» (services/Settings.qml = rust/crates/quantum-core/src/settings_defaults.json).
    JsonAdapter {
        id: adapter

        property JsonObject appearance: JsonObject {
            property string mode: "light"            // dark | light | auto (por horario)
            property string lightFrom: "07:00"       // modo auto: claro desde…
            property string lightTo: "18:00"         // …hasta
            property bool dynamicColors: false
            property string accent: "#6A5CFF"
            property string wallpaper: "quantum:live"
            property string iconTheme: "papirus"     // papirus | tela | fluent | whitesur | colloid | candy
            property real panelOpacity: 0.86
            property bool liquid: true               // vidrio líquido en todo el shell (paneles, barra, menús, Dock)
            property bool blur: true
            property real textScale: 1.0
            property bool darkerBars: false          // colores más oscuros en barra y Dock
            property bool wallpaperTint: true        // el fondo tiñe las ventanas
            property string scrollBars: "auto"       // auto | always | scrolling
            property bool scrollJump: false          // clic en la barra: saltar a la página siguiente
            // Efecto vidrio (Personalizar): qué partes son translúcidas con desenfoque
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
            property string doubleClick: "fill"      // doble clic en la barra de título: fill | minimize | none (hyprbars)
        }
        property JsonObject keyboard: JsonObject {
            property string layout: ""
            property string variant: ""
            property string options: "grp:alt_shift_toggle"
            property int repeatRate: 25              // teclas por segundo al mantener pulsado (Hyprland input:repeat_rate)
            property int repeatDelay: 600            // ms antes de repetir (input:repeat_delay)
        }
        // Pantalla: luz nocturna y ajustes de imagen (los aplica quantum-display)
        property JsonObject display: JsonObject {
            property bool nightLight: false
            property string nightMode: "manual"      // manual | sunset | schedule
            property string nightFrom: "21:00"
            property string nightTo: "07:00"
            property int temperature: 4000           // kelvin (6500 = neutro)
            property real brightness: 1.0            // brillo por software (0.3..1)
            property real contrast: 1.0              // 0.5..1.5
            property real gamma: 1.0                 // 0.5..2
            property real saturation: 1.0            // 0..2 (filtro de Wayfire si no es 1)
            property var scales: ({})                // escala elegida por pantalla { "eDP-1": 1.25 } (HyprApply)
            property var modes: ({})                 // resolución y frecuencia { "DP-1": "2560x1440@165.00" }
            property var places: ({})                // { "HDMI-A-1": "left" | "right" | "up" | "down" | "mirror:eDP-1" }
        }
        // Mouse y touchpad (van a la sección [input] de wayfire.ini)
        property JsonObject mouse: JsonObject {
            property real speed: 0                   // -1..1
            property bool accel: true                // false = perfil plano (sin aceleración)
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
            property string clickMethod: "clickfinger"   // clickfinger (dos dedos) | button-areas (esquina)
        }
        // Menu de apps: ids ocultos a mano y ids mostrados aunque el .desktop diga NoDisplay=true.
        // No toca los archivos .desktop del sistema.
        property JsonObject apps: JsonObject {
            property var hidden: []
            property var shown: []
            // veces que se abrió cada app: { "<id>": { n: veces, t: última vez (ms) } } → «Más usadas»
            property var usage: ({})
            property var login: []                   // apps que se abren al iniciar sesión (General → Elementos de inicio)
            property var order: []                   // orden de las apps en el launchpad (ids); lo que no está aquí va al final, A→Z
        }
        property JsonObject notifications: JsonObject {
            property bool dnd: false
            property var apps: []                    // apps que alguna vez avisaron (para la lista de Notificaciones)
            property var muted: []                   // apps sin avisos emergentes ni sonido
        }
        property JsonObject dock: JsonObject {
            // apps fijadas en la barra de tareas (ids de .desktop)
            property var pinned: ["org.gnome.Nautilus", "firefox", "kitty", "quantum-personalize"]
            property string position: "bottom"       // bottom | top | left | right
            property string style: "liquid"         // liquid | classic: aspecto del dock (liquid = vidrio líquido estilo macOS)
            property string minimizeEffect: "genie"  // genie | scale: cómo se minimiza y restaura una ventana (minimize.lua + GenieFx)
            property bool floating: true
            property string align: "center"          // center | left
            property string size: "medium"           // small | medium | large
            property bool hidden: false              // ẩn hẳn dock (độc lập với «tự ẩn» và với thanh trên)
            property bool autohide: false
            property bool showSearch: false
            property bool showStart: true
            property bool showTray: true
            property bool showUpdates: true
            property bool showDownloads: true        // carpeta Descargas junto a la papelera
            property var stacks: []                  // archivos y carpetas fijados junto a la papelera (rutas; se sueltan desde el gestor de archivos)
            property bool magnify: true              // ampliación al pasar el mouse (como macOS)
            property real magnifyAmount: 0.55        // cuánto crece el ícono (0.1..1)
            property bool showIndicators: true       // punto bajo las apps abiertas
            property bool animateOpen: true          // el ícono rebota al abrir una app
        }
        property JsonObject layout: JsonObject {
            // ẩn barra superior (aparece al llevar el mouse lên mép trên); dock có công tắc riêng: dock.hidden
            property bool chromeHidden: false
            property JsonObject topBar: JsonObject {
                property bool floating: false    // false = barra de menús de macOS (franja completa)
                property bool showApp: true
                property bool showSysMon: true   // temperatura, CPU y RAM en la barra
                property bool showNetSpeed: true // velocidad de subida/bajada de la red
                property bool showClaude: true   // uso de Claude Code (5 h y 7 días)
                property bool showSpotlight: true // botón de búsqueda (Spotlight)
            }
        }
        // Trợ lý giọng nói (services/Assistant.qml)
        property JsonObject assistant: JsonObject {
            property string botName: "Alex"          // tên trợ lý
            property string userName: "Hải"          // trợ lý gọi người dùng bằng tên này
            property string model: "sonnet"          // sonnet | haiku (nhanh hơn)
            property bool voice: true                // đọc câu trả lời thành tiếng
            property real speed: 1.0                 // tốc độ đọc (0.5..2)
            property bool wake: false                // chờ gọi «Trợ lý ơi» (micro mở suốt)
            property bool actions: true              // cho điều khiển máy qua danh sách trong actions.py
            property bool barge: true                // nói chen ngang lúc trợ lý đang nói
            property bool follow: true               // trả lời xong thì nghe tiếp câu sau
        }
        property JsonObject clock: JsonObject {
            property bool format24h: true
            property bool showDate: true
            property bool showSeconds: false
            property bool showWeekday: true          // «T7 31 thg 10» o «31 thg 10»
        }
        // Pantalla de bloqueo: tarjetas de cada lado (en orden) y privacidad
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
        // Batería: «Modo de bajo consumo» como en macOS (lo aplica HyprApply con power-profiles-daemon)
        property JsonObject power: JsonObject {
            property string lowPower: "never"        // never | always | battery | adapter
            // inactividad, en segundos (0 = nunca); lo vigila tools/idle
            property int lockAfter: 900
            property int screenOffAfter: 1200
            property int sleepAfter: 0
            property bool lockOnSleep: true          // bloquear antes de suspender (scripts/sleep-lock.sh)
        }
        // Sonidos del sistema
        property JsonObject sounds: JsonObject {
            property string pack: "quantum"          // quantum | cristal | zen | espacial | minimo | burbujas | piano | synthwave
            property bool enabled: true
            property bool startup: true
            property real volume: 0.6
            property bool volumeFeedback: true       // sonar al cambiar el volumen
        }
        // Escritorio: iconos de la carpeta Escritorio y widgets
        property JsonObject desktop: JsonObject {
            property bool icons: true
            property var widgets: []                 // [{ uid, type, size, x, y, … }] (modules/desktop/widgets.js)
            property var widgetPos: ({})             // formato antiguo: ahora x/y van dentro de cada widget
            property var positions: ({})             // { nombre: [columna desde la derecha, fila] }
        }
        // Esquinas activas: "" | overview | launchpad | notifications | lock | screensaver | screenoff
        property JsonObject corners: JsonObject {
            property string topLeft: ""
            property string topRight: ""
            property string bottomLeft: ""
            property string bottomRight: ""
        }
        // Copias de seguridad (quantumd, tema «backup»)
        property JsonObject backup: JsonObject {
            property string dest: ""
            property bool auto: false                // una vez al día
        }
        property JsonObject privacy: JsonObject {
            property bool screenTime: false          // registrar tiempo de uso (services/ScreenTime)
        }
        property JsonObject ui: JsonObject {
            property bool filesPinned: false         // ya se cambió Nautilus por Archivos en la barra
            property bool filesRestored: false       // ya se repuso el gestor de archivos perdido
            property bool advanced: false
            property string style: "quantum"
            property string page: "general"
            property string lang: "vi"               // idioma de la interfaz: vi | en (I18n)
        }
    }
}
