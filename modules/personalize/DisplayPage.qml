import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Pantallas como en Ajustes del Sistema de macOS: cada pantalla con «Texto más grande
// … Más espacio» (escala, con «¿Mantener estos ajustes?» y vuelta atrás en 15 s), brillo,
// Night Shift (horario y calidez) y ajustes de color. Lo aplica HyprApply en Hyprland.
ColumnLayout {
    id: page
    spacing: 22

    readonly property var d: Settings.display
    property var monitors: []
    property string sel: ""
    readonly property var mon: monitors.find(m => m.name === sel) ?? monitors[0] ?? null

    function load(): void { mons.running = true; }
    Component.onCompleted: load()
    Process {
        id: mons
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    page.monitors = JSON.parse(text);
                    if (!page.monitors.some(m => m.name === page.sel)) page.sel = page.monitors.find(m => m.focused)?.name ?? page.monitors[0]?.name ?? "";
                } catch (e) {}
            }
        }
    }

    // escalas que dan un tamaño entero (Hyprland no acepta otras)
    readonly property var scales: {
        if (!mon) return [];
        const w = mon.width, h = mon.height;
        return [2, 1.75, 1.6, 1.5, 1.25, 1].filter(s => Number.isInteger(w / s) && Number.isInteger(h / s));
    }

    // ---------------------------------------- confirmar los cambios (como macOS)
    // Escala, resolución o posición: se prueban y se vuelven atrás solos en 15 s.
    property var pending: null        // { name, key: "scale" | "mode" | "place", value, before }
    property int countdown: 0
    function current(key: string): var {
        if (key === "scale") return mon.scale;
        if (key === "mode") return mon.width + "x" + mon.height + "@" + mon.refreshRate.toFixed(2);
        return (d.places ?? {})[mon.name] ?? "";
    }
    function tryChange(key: string, value: var): void {
        if (!mon || pending || value === current(key)) return;
        pending = { name: mon.name, key: key, value: value, before: current(key) };
        HyprApply.applyMonitor(mon.name, { [key]: value });
        countdown = 15;
        tick.restart();
        reloadT.restart();
    }
    function tryScale(s: real): void { tryChange("scale", s); }
    function keep(): void {
        tick.stop();
        countdown = 0;
        const map = { scale: "scales", mode: "modes", place: "places" }[pending.key];
        const saved = Object.assign({}, d[map] ?? {});
        saved[pending.name] = pending.value;
        Settings.set("display", map, saved);
        pending = null;
    }
    function revert(): void {
        tick.stop();
        countdown = 0;
        HyprApply.applyMonitor(pending.name, { [pending.key]: pending.before });
        pending = null;
        reloadT.restart();
    }
    Timer { id: tick; interval: 1000; repeat: true; onTriggered: { page.countdown--; if (page.countdown <= 0) page.revert(); } }
    Timer { id: reloadT; interval: 700; onTriggered: page.load() }

    // "2560x1440@165.00Hz" → { res: "2560x1440", hz: "165.00" }
    readonly property var modeList: (mon?.availableModes ?? []).map(m => {
        const p = m.replace(/Hz$/, "").split("@");
        return { res: p[0], hz: p[1] };
    })
    readonly property string resNow: mon ? mon.width + "x" + mon.height : ""
    readonly property var resOptions: Array.from(new Set(modeList.map(m => m.res))).map(r => ({ v: r, t: r.replace("x", " × ") }))
    readonly property var hzOptions: modeList.filter(m => m.res === resNow).map(m => ({ v: m.res + "@" + m.hz, t: m.hz + " Hz" }))
    readonly property var placeOptions: {
        const other = monitors.find(m => m.name !== mon?.name);
        const out = [{ v: "", t: I18n.t("Automático") }, { v: "left", t: I18n.t("Izquierda") }, { v: "right", t: I18n.t("Derecha") },
                     { v: "up", t: I18n.t("Arriba") }, { v: "down", t: I18n.t("Abajo") }];
        if (other) out.push({ v: "mirror:" + other.name, t: I18n.t("Duplicar") + " " + other.name });
        return out;
    }

    // ----------------------------------------------------------- pantallas
    // Cada pantalla como miniatura con su nombre debajo; la elegida va en negrita (como macOS)
    Row {
        Layout.alignment: Qt.AlignHCenter
        Layout.topMargin: 6
        Layout.bottomMargin: 6
        spacing: 28
        Repeater {
            model: page.monitors
            Column {
                id: mt
                required property var modelData
                readonly property bool on: page.mon && page.mon.name === modelData.name
                readonly property real w: Math.max(90, Math.min(140, Math.round(modelData.width / 14)))
                spacing: 8
                Item {
                    width: mt.w; height: 96
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width: mt.w; height: Math.round(mt.w * mt.modelData.height / mt.modelData.width)
                        radius: 5
                        color: "#1c1c1e"
                        border.width: mt.on ? 2 : 0
                        border.color: Theme.primary
                        Rectangle {
                            anchors.fill: parent; anchors.margins: 3; radius: 3
                            gradient: Gradient {
                                GradientStop { position: 0; color: "#64a8ff" }
                                GradientStop { position: 1; color: "#7b5cff" }
                            }
                        }
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.sel = mt.modelData.name }
                }
                Txt {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: mt.modelData.description ? mt.modelData.description.split(" ").slice(0, 2).join(" ") : mt.modelData.name
                    font.weight: mt.on ? Font.Bold : Font.Normal
                }
            }
        }
    }

    // aviso «¿Mantener estos ajustes?»
    Group {
        visible: page.countdown > 0
        OptionRow {
            title: I18n.t("¿Mantener estos ajustes de pantalla?")
            help: I18n.t("Se vuelve a los ajustes anteriores en") + " " + page.countdown + " s."
            icon: "help"; iconColor: "#FF9500"
            RowLayout {
                spacing: 8
                PillButton { text: I18n.t("Volver"); implicitHeight: 28; onClicked: page.revert() }
                PillButton { text: I18n.t("Mantener"); primary: true; implicitHeight: 28; onClicked: page.keep() }
            }
        }
    }

    // resoluciones (escalas) como lista; la elegida resaltada en gris
    Group {
        visible: page.scales.length > 1
        ColumnLayout {
            Layout.fillWidth: true
            Layout.topMargin: 6
            Layout.bottomMargin: 6
            spacing: 0
            Repeater {
                model: page.scales.slice().reverse()
                Rectangle {
                    id: rs
                    required property real modelData
                    readonly property bool on: page.mon && Math.abs(page.mon.scale - modelData) < 0.01
                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: 6
                    color: on ? Theme.alpha(Theme.fg, 0.1) : "transparent"
                    Txt {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 10
                        text: page.mon ? Math.round(page.mon.width / rs.modelData) + " × " + Math.round(page.mon.height / rs.modelData) + (rs.modelData === 1 ? " (" + I18n.t("Nativa") + ")" : "") : ""
                        font.weight: rs.on ? Font.DemiBold : Font.Normal
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.tryScale(rs.modelData) }
                }
            }
        }
    }

    Group {
        OptionRow {
            visible: Brightness.available
            title: I18n.t("Brillo")
            Slider {
                implicitWidth: 260
                from: 0.05; to: 1; step: 0.01; live: true
                value: Brightness.value
                minIcon: "brightness_low"; maxIcon: "brightness_high"
                onMoved: v => Brightness.set(v)
            }
        }
        OptionRow {
            visible: page.resOptions.length > 1
            title: I18n.t("Resolución")
            Choice {
                options: page.resOptions
                value: page.resNow
                onPicked: v => {
                    const best = page.modeList.filter(m => m.res === v).sort((a, b) => Number(b.hz) - Number(a.hz))[0];
                    page.tryChange("mode", best.res + "@" + best.hz);
                }
            }
        }
        OptionRow {
            title: I18n.t("Frecuencia de actualización")
            Choice {
                options: page.hzOptions
                value: page.mon ? page.current("mode") : ""
                placeholder: page.mon ? Math.round(page.mon.refreshRate) + " Hz" : "—"
                onPicked: v => page.tryChange("mode", v)
            }
        }
        OptionRow {
            visible: page.monitors.length > 1
            title: I18n.t("Posición de esta pantalla")
            Choice {
                options: page.placeOptions
                value: page.mon ? page.current("place") : ""
                onPicked: v => page.tryChange("place", v)
            }
        }
    }

    // ------------------------------------------------------------ Night Shift
    Group {
        title: "Night Shift"
        help: I18n.t("Night Shift pone los colores de la pantalla más cálidos por la noche. Puede ayudarte a dormir mejor.")
        OptionRow {
            title: I18n.t("Programar")
            Choice {
                options: [{ v: "off", t: I18n.t("Desactivado") }, { v: "schedule", t: I18n.t("Personalizado") }]
                value: page.d.nightLight && page.d.nightMode === "schedule" ? "schedule" : "off"
                onPicked: v => Settings.setMany({ display: v === "schedule" ? { nightLight: true, nightMode: "schedule" } : { nightLight: false, nightMode: "manual" } })
            }
        }
        OptionRow {
            visible: page.d.nightLight && page.d.nightMode === "schedule"
            title: I18n.t("Desde")
            RowLayout {
                spacing: 8
                Choice {
                    options: ["18:00", "19:00", "20:00", "21:00", "22:00", "23:00"].map(t => ({ v: t, t: t }))
                    value: page.d.nightFrom
                    onPicked: v => Settings.set("display", "nightFrom", v)
                }
                Txt { text: I18n.t("hasta"); color: Theme.fgMuted }
                Choice {
                    options: ["05:00", "06:00", "07:00", "08:00", "09:00"].map(t => ({ v: t, t: t }))
                    value: page.d.nightTo
                    onPicked: v => Settings.set("display", "nightTo", v)
                }
            }
        }
        OptionRow {
            visible: !(page.d.nightLight && page.d.nightMode === "schedule")
            title: I18n.t("Activar ahora")
            help: I18n.t("Se queda encendido hasta que lo apagues.")
            Toggle { checked: page.d.nightLight; onToggled: c => Settings.setMany({ display: { nightLight: c, nightMode: "manual" } }) }
        }
        OptionRow {
            title: I18n.t("Temperatura del color")
            help: HyprApply.nightNow ? I18n.t("Night Shift está encendido ahora.") : ""
            Slider {
                implicitWidth: 260
                from: 0; to: 1; step: 0.02
                value: (6000 - page.d.temperature) / 3300
                minText: I18n.t("Menos cálido"); maxText: I18n.t("Más cálido")
                onMoved: v => Settings.set("display", "temperature", Math.round(6000 - v * 3300))
            }
        }
    }

    // ------------------------------------------------------------ color
    Group {
        title: I18n.t("Ajustes de color")
        help: I18n.t("Corrigen la imagen por software, útil en monitores sin botones. Se aplican a todas las pantallas.")
        OptionRow {
            title: I18n.t("Atenuar por software")
            Slider { implicitWidth: 240; from: 0.3; to: 1; step: 0.01; value: page.d.brightness; text: Math.round(_shown * 100) + "%"; onMoved: v => Settings.set("display", "brightness", v) }
        }
        OptionRow {
            title: I18n.t("Contraste")
            Slider { implicitWidth: 240; from: 0.5; to: 1.5; step: 0.01; value: page.d.contrast; text: Math.round(_shown * 100) + "%"; onMoved: v => Settings.set("display", "contrast", v) }
        }
        OptionRow {
            title: "Gamma"
            Slider { implicitWidth: 240; from: 0.5; to: 2; step: 0.01; value: page.d.gamma; text: _shown.toFixed(2); onMoved: v => Settings.set("display", "gamma", v) }
        }
        OptionRow {
            title: I18n.t("Saturación")
            Slider { implicitWidth: 240; from: 0; to: 2; step: 0.01; value: page.d.saturation; text: Math.round(_shown * 100) + "%"; onMoved: v => Settings.set("display", "saturation", v) }
        }
        OptionRow {
            visible: !HyprApply.imageNeutral
            title: ""
            PillButton {
                text: I18n.t("Restablecer")
                implicitHeight: 28
                onClicked: Settings.setMany({ display: { brightness: 1, contrast: 1, gamma: 1, saturation: 1 } })
            }
        }
    }
}
