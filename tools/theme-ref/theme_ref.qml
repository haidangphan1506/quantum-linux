// Referencia para rust/crates/quantum-core/src/theme.rs: las mismas expresiones de color que
// services/Theme.qml, con las mismas entradas (colors.json y ajustes). Imprime un JSON por escenario.
//   QT_FORCE_STDERR_LOGGING=1 QT_QPA_PLATFORM=offscreen qml tools/theme-ref/theme_ref.qml > fixture.txt
import QtQuick

Item {
    id: root

    property var c: ({})
    property var settingsMode: "light"
    property var settingsAccent: "#6A5CFF"
    property var settingsLiquid: true
    property var settingsBlur: true
    property int step: 0

    readonly property bool dark: (c.mode ?? (settingsMode ?? "dark")) !== "light"

    function col(name: string, darkFallback: string, lightFallback: string): color {
        return c[name] ?? (dark ? darkFallback : lightFallback);
    }

    readonly property color surface: col("surface", "#1c1c1e", "#f5f5f7")
    readonly property color surfaceLow: col("surface_container_low", "#232325", "#f0f0f2")
    readonly property color surfaceContainer: col("surface_container", "#2c2c2e", "#ebebed")
    readonly property color surfaceHigh: col("surface_container_high", "#3a3a3c", "#e5e5e7")
    readonly property color surfaceHighest: col("surface_container_highest", "#48484a", "#dcdcde")
    readonly property color fg: col("on_surface", "#f5f5f7", "#1d1d1f")
    readonly property color fgMuted: col("on_surface_variant", "#a1a1a6", "#6e6e73")
    readonly property color outline: col("outline", "#8e8e93", "#8e8e93")
    readonly property color outlineVariant: col("outline_variant", "#3a3a3c", "#d1d1d6")
    readonly property color scrim: col("scrim", "#000000", "#000000")

    readonly property color accent: settingsAccent || "#007aff"
    readonly property color primary: c.primary ?? (dark ? Qt.lighter(accent, 1.18) : accent)
    readonly property color primaryFg: c.on_primary ?? "#ffffff"
    readonly property color primaryContainer: c.primary_container ?? accent
    readonly property color primaryContainerFg: c.on_primary_container ?? "#ffffff"
    readonly property color secondaryContainer: c.secondary_container ?? Qt.tint(surface, alpha(accent, 0.22))
    readonly property color secondaryContainerFg: c.on_secondary_container ?? fg
    readonly property color tertiary: col("tertiary", "#ffb340", "#c76a00")
    readonly property color error: col("error", "#ff6961", "#d70015")
    readonly property color success: col("success", "#30d158", "#248a3d")
    readonly property color macGreen: dark ? "#30d158" : "#34c759"
    readonly property color macOrange: dark ? "#ff9f0a" : "#ff9500"
    readonly property color macRed: dark ? "#ff453a" : "#ff3b30"
    readonly property color macBlue: dark ? "#0a84ff" : "#007aff"
    readonly property bool liquid: settingsLiquid ?? true
    readonly property bool frosted: liquid && (settingsBlur ?? true)
    readonly property color popover: liquid ? (dark ? Qt.rgba(0.17, 0.17, 0.18, 0.62) : Qt.rgba(0.97, 0.97, 0.98, 0.58)) : (dark ? Qt.rgba(0.17, 0.17, 0.18, 0.92) : Qt.rgba(0.96, 0.96, 0.97, 0.92))
    readonly property color popoverBorder: liquid ? (dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.6)) : (dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.12))
    readonly property color popoverCard: dark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.7)
    readonly property color popoverCardBorder: dark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.06)
    readonly property color errorFg: col("on_error", "#ffffff", "#ffffff")
    readonly property color glassPanel: alpha(surface, frosted ? (dark ? 0.42 : 0.38) : (dark ? 0.82 : 0.85))
    readonly property color barTint: alpha(surface, frosted ? (dark ? 0.34 : 0.48) : (dark ? 0.85 : 0.88))
    readonly property color dockTint: frosted ? (dark ? Qt.rgba(0.14, 0.14, 0.17, 0.26) : Qt.rgba(1, 1, 1, 0.22))
                                              : alpha(surface, dark ? 0.8 : 0.82)
    readonly property color glassTile: dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(1, 1, 1, 0.5)
    readonly property color glassTileHover: dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.68)
    readonly property color glassBorder: dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.55)

    function alpha(base: color, a: real): color {
        return Qt.rgba(base.r, base.g, base.b, a);
    }

    readonly property var names: ["surface", "surfaceLow", "surfaceContainer", "surfaceHigh", "surfaceHighest",
        "fg", "fgMuted", "outline", "outlineVariant", "scrim", "accent", "primary", "primaryFg", "primaryContainer",
        "primaryContainerFg", "secondaryContainer", "secondaryContainerFg", "tertiary", "error", "success",
        "macGreen", "macOrange", "macRed", "macBlue", "popover", "popoverBorder", "popoverCard", "popoverCardBorder",
        "errorFg", "glassPanel", "barTint", "dockTint", "glassTile", "glassTileHover", "glassBorder"]

    function dump(): var {
        const out = { dark: dark, colors: {} };
        for (const n of names)
            out.colors[n] = root[n].toString();
        return out;
    }

    // Escenarios: lo que trae colors.json (o nada) y los ajustes. Cada uno se imprime en una línea.
    readonly property var scenarios: [
        { name: "sin-colors-claro", c: {}, mode: "light", accent: "#6A5CFF", liquid: true, blur: true },
        { name: "sin-colors-oscuro", c: {}, mode: "dark", accent: "#6A5CFF", liquid: true, blur: true },
        { name: "sin-colors-sin-vidrio", c: {}, mode: "light", accent: "#007aff", liquid: false, blur: false },
        { name: "sin-colors-oscuro-sin-blur", c: {}, mode: "dark", accent: "#ff2d55", liquid: true, blur: false },
        { name: "colors-oscuro", c: { mode: "dark", surface: "#101418", on_surface: "#e6eaf0", primary: "#8ab4ff",
                               on_primary: "#001a3d", primary_container: "#1d3b6b", error: "#ffb4ab", scrim: "#050505" },
          mode: "light", accent: "#6A5CFF", liquid: true, blur: true },
        { name: "colors-claro-parcial", c: { mode: "light", surface_container: "#eeeeee", secondary_container: "#d0e2ff",
                                  outline: "#777777", tertiary: "#a04000" }, mode: "dark", accent: "#34c759", liquid: true, blur: true }
    ]

    Timer {
        id: ticker
        interval: 20
        repeat: true
        running: true
        onTriggered: {
            if (root.step >= root.scenarios.length) {
                running = false;
                Qt.exit(0);
                return;
            }
            const s = root.scenarios[root.step];
            root.c = s.c;
            root.settingsMode = s.mode;
            root.settingsAccent = s.accent;
            root.settingsLiquid = s.liquid;
            root.settingsBlur = s.blur;
            const out = Object.assign({ name: s.name, input: { c: s.c, mode: s.mode, accent: s.accent, liquid: s.liquid, blur: s.blur } }, root.dump());
            console.log("THEME " + JSON.stringify(out));
            root.step++;
        }
    }
}
