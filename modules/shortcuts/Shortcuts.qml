import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components

// Bảng phím tắt (Super + S hoặc Super + /, menu Trợ giúp → Phím tắt).
// Phím của Hyprland đọc trực tiếp từ `hyprctl binds -j`: mô tả là trường desc trong
// ~/.config/hypr/variable.lua, dạng "Nhóm|Mô tả"; phím không có desc thì không hiện.
// Phím bên trong các panel của shell và cử chỉ trackpad khai báo ở staticRows.
PanelWindow {
    id: win

    readonly property bool open: Shell.shortcutsOpen
    property real progress: 0
    property var binds: []
    property string tab: "all"      // all | hypr | shell
    property real fullHeight: 0     // chiều cao khi chưa lọc: bảng không co giãn lúc gõ tìm

    visible: open || progress > 0.001
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-shortcuts"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: Theme.alpha(Theme.scrim, 0.3 * Math.min(1, progress))

    onOpenChanged: {
        anim.to = open ? 1 : 0;
        anim.duration = open ? Theme.animSlow : Theme.anim;
        anim.easing.type = open ? Easing.OutCubic : Easing.InCubic;
        anim.restart();
        if (!open) return;
        search.text = "";
        tab = "all";
        flick.contentY = 0;
        search.forceActiveFocus();
        reader.running = true;
    }
    NumberAnimation { id: anim; target: win; property: "progress" }

    Process {
        id: reader
        command: ["hyprctl", "binds", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { win.binds = JSON.parse(text).filter(b => b.has_description && b.description); }
                catch (e) { console.warn("shortcuts: hyprctl binds:", e); win.binds = []; }
            }
        }
    }

    // ------------------------------------------------------------ dữ liệu
    // "i:<icon>" = vẽ bằng biểu tượng thay vì chữ
    readonly property var keyNames: ({
        "return": "Enter", "space": "Space", "escape": "Esc", "tab": "Tab", "grave": "~", "slash": "/",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "print": "PrtSc", "super_l": "Super",
        "mouse_down": I18n.t("Rueda"), "mouse_up": I18n.t("Rueda"),
        "mouse:272": I18n.t("Arrastrar (izquierdo)"), "mouse:273": I18n.t("Arrastrar (derecho)"),
        "xf86audioraisevolume": "i:volume_up", "xf86audiolowervolume": "i:volume_down", "xf86audiomute": "i:volume_off",
        "xf86audiomicmute": "i:mic_off", "xf86monbrightnessup": "i:brightness_high", "xf86monbrightnessdown": "i:brightness_low",
        "xf86audionext": "i:skip_next", "xf86audioprev": "i:skip_previous",
        "xf86audiopause": "i:play_pause", "xf86audioplay": "i:play_pause"
    })
    readonly property var groupIcons: ({
        "Aplicaciones": "apps", "Quantum Shell": "dashboard", "Ventanas": "select_window", "Escritorios": "grid_view",
        "Capturas": "screenshot_monitor", "System": "settings", "Trackpad": "gesture",
        "En los paneles": "keyboard", "Editor de capturas": "edit"
    })
    readonly property var shellGroups: ["Quantum Shell", "En los paneles", "Editor de capturas"]
    readonly property var staticRows: [
        { g: "Trackpad", d: "Cambiar de ventana", k: [[I18n.t("3 dedos"), "←", "→"]] },
        { g: "Trackpad", d: "Mission Control", k: [[I18n.t("3 dedos"), "↑"]] },
        { g: "Trackpad", d: "Launchpad", k: [[I18n.t("3 dedos"), "↓"]] },
        { g: "Trackpad", d: "Escritorio siguiente / anterior", k: [[I18n.t("4 dedos"), "←", "→"]] },
        { g: "En los paneles", d: "Elegir un elemento", k: [["←", "→", "↑", "↓"]] },
        { g: "En los paneles", d: "Abrir / confirmar", k: [["Enter"]] },
        { g: "En los paneles", d: "Cerrar el panel", k: [["Esc"]] },
        { g: "En los paneles", d: "Cambiar de página (Launchpad)", k: [["PgUp", "PgDn"]] },
        { g: "En los paneles", d: "Cerrar la vista previa", k: [["Space"]] },
        { g: "Editor de capturas", d: "Deshacer", k: [["Ctrl", "Z"]] },
        { g: "Editor de capturas", d: "Guardar", k: [["Ctrl", "S"]] },
        { g: "Editor de capturas", d: "Copiar", k: [["Ctrl", "C"]] }
    ]

    function keyName(k: string): string {
        return keyNames[k.toLowerCase()] ?? (k.length === 1 ? k.toUpperCase() : k);
    }
    function modNames(mask: int): var {
        return [[64, "Super"], [4, "Ctrl"], [8, "Alt"], [1, "Shift"]].filter(m => mask & m[0]).map(m => m[1]);
    }

    // Phím cùng nhóm + mô tả gộp vào một dòng. Bộ từ 4 phím (mũi tên, ADWS, 1–0) gộp chung một
    // tổ hợp; ít hơn thì tách riêng để không bị đọc nhầm thành bấm cùng lúc.
    readonly property var groups: {
        const out = [];
        const row = (g, d) => {
            let grp = out.find(x => x.id === g);
            if (!grp) out.push(grp = { id: g, rows: [] });
            let r = grp.rows.find(x => x.d === d);
            if (!r) grp.rows.push(r = { d: d, combos: [] });
            return r;
        };
        for (const b of binds) {
            const cut = b.description.indexOf("|");
            const r = row(cut > 0 ? b.description.slice(0, cut) : "Hyprland", b.description.slice(cut + 1));
            const key = keyName(b.key);
            const mods = modNames(b.modmask).filter(m => m !== key);   // chạm Super: chỉ một phím «Super»
            let c = r.combos.find(x => x.mods.join() === mods.join());
            if (!c) r.combos.push(c = { mods: mods, keys: [] });
            if (!c.keys.includes(key)) c.keys.push(key);
        }
        for (const s of staticRows)
            for (const k of s.k) row(s.g, s.d).combos.push({ mods: [], keys: k, fixed: true });
        for (const g of out)
            for (const r of g.rows)
                r.caps = r.combos.map(c => {
                    if (c.keys.length === 10 && c.keys.every(k => /^\d$/.test(k))) return [c.mods.concat("1 – 0")];
                    return c.fixed || c.keys.length >= 4 ? [c.mods.concat(c.keys)] : c.keys.map(k => c.mods.concat(k));
                }).reduce((a, b) => a.concat(b), []);
        return out;
    }

    function norm(s: string): string { return Apps.normalize(s).replace(/đ/g, "d"); }
    readonly property var shown: {
        const words = norm(search.text).split(/[\s+]+/).filter(w => w);
        const res = [];
        for (const g of groups) {
            if (tab !== "all" && (tab === "shell") !== shellGroups.includes(g.id)) continue;
            const rows = g.rows.filter(r => {
                const hay = norm([I18n.t(g.id), I18n.t(r.d)].concat(r.caps.map(c => c.join(" "))).join(" "));
                return words.every(w => hay.includes(w));
            });
            if (rows.length) res.push({ id: g.id, rows: rows });
        }
        return res;
    }
    // chia các nhóm vào cột đang ngắn nhất
    readonly property int columnCount: Math.max(1, Math.min(3, Math.floor(card.width / 370)))
    readonly property var columns: {
        const cols = Array.from({ length: columnCount }, () => ({ h: 0, groups: [] }));
        for (const g of shown) {
            const c = cols.reduce((a, b) => b.h < a.h ? b : a);
            c.groups.push(g);
            c.h += 2 + g.rows.reduce((n, r) => n + r.caps.length, 0);
        }
        return cols.map(c => c.groups);
    }

    component KeyCap: Rectangle {
        id: cap
        property string label: ""
        readonly property bool isIcon: label.startsWith("i:")
        implicitWidth: Math.max(26, (isIcon ? capIcon.implicitWidth : capText.implicitWidth) + 14)
        implicitHeight: 24
        radius: 6
        color: Theme.dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.85)
        border.width: 1
        border.color: Theme.alpha(Theme.fg, 0.16)
        Icon { id: capIcon; anchors.centerIn: parent; visible: cap.isIcon; text: cap.isIcon ? cap.label.slice(2) : ""; size: 16 }
        Txt { id: capText; anchors.centerIn: parent; visible: !cap.isIcon; text: cap.isIcon ? "" : cap.label; font.pixelSize: Theme.textSmall; font.weight: Font.DemiBold }
    }

    MouseArea {
        anchors.fill: parent
        enabled: win.open
        onClicked: Shell.shortcutsOpen = false
    }

    Card {
        id: card
        anchors.centerIn: parent
        width: Math.min(1240, parent.width - 40)
        height: Math.min(parent.height - 100, Math.max(420, win.fullHeight + 150))
        color: Theme.alpha(Theme.surface, 0.88)
        opacity: Math.min(1, win.progress * 1.3)
        scale: 0.96 + 0.04 * win.progress

        MouseArea { anchors.fill: parent }  // bấm trong bảng không đóng

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 22
            spacing: 16

            RowLayout {
                Layout.fillWidth: true
                spacing: 12
                Icon { text: "keyboard"; size: 26; fill: 1; color: Theme.primary }
                Txt { text: I18n.t("Atajos de teclado"); font.pixelSize: Theme.textTitle; font.weight: Font.Bold }
                Item { Layout.fillWidth: true }

                // Tất cả | Hyprland | Quickshell
                Rectangle {
                    implicitWidth: tabs.implicitWidth + 8
                    implicitHeight: 36
                    radius: height / 2
                    color: Theme.glassTile
                    RowLayout {
                        id: tabs
                        anchors.centerIn: parent
                        spacing: 2
                        Repeater {
                            model: [{ v: "all", t: I18n.t("Todos los atajos") }, { v: "hypr", t: "Hyprland" }, { v: "shell", t: "Quickshell" }]
                            Rectangle {
                                id: tabBtn
                                required property var modelData
                                readonly property bool on: win.tab === modelData.v
                                implicitWidth: tabText.implicitWidth + 24
                                implicitHeight: 28
                                radius: height / 2
                                color: on ? Theme.primary : "transparent"
                                Behavior on color { ColorAnimation { duration: Theme.animFast } }
                                Txt {
                                    id: tabText
                                    anchors.centerIn: parent
                                    text: tabBtn.modelData.t
                                    font.pixelSize: Theme.textSmall
                                    font.weight: Font.DemiBold
                                    color: tabBtn.on ? Theme.primaryFg : Theme.fg
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { win.tab = tabBtn.modelData.v; flick.contentY = 0; }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    implicitWidth: 240
                    implicitHeight: 36
                    radius: height / 2
                    color: Theme.glassTile
                    border.width: search.activeFocus ? 2 : 0
                    border.color: Theme.primary
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 14
                        spacing: 8
                        Icon { text: "search"; size: 18; color: Theme.fgMuted }
                        TextInput {
                            id: search
                            Layout.fillWidth: true
                            font.family: Theme.font
                            font.pixelSize: Theme.textNormal
                            color: Theme.fg
                            clip: true
                            Txt {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !search.text
                                text: I18n.t("Buscar")
                                color: Theme.fgMuted
                            }
                            onTextChanged: flick.contentY = 0
                            Keys.onEscapePressed: Shell.shortcutsOpen = false
                            Keys.onPressed: e => {
                                const step = { [Qt.Key_Down]: 60, [Qt.Key_Up]: -60, [Qt.Key_PageDown]: flick.height, [Qt.Key_PageUp]: -flick.height }[e.key];
                                if (step === undefined) return;
                                flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + step));
                                e.accepted = true;
                            }
                        }
                    }
                }
                IconButton { icon: "close"; iconSize: 20; onClicked: Shell.shortcutsOpen = false }
            }

            Flickable {
                id: flick
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentHeight: grid.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                RowLayout {
                    id: grid
                    width: flick.width
                    spacing: 14
                    onImplicitHeightChanged: if (win.tab === "all" && !search.text) win.fullHeight = implicitHeight

                    Repeater {
                        model: win.columns
                        ColumnLayout {
                            id: column
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.alignment: Qt.AlignTop
                            spacing: 14

                            Repeater {
                                model: column.modelData
                                Rectangle {
                                    id: groupCard
                                    required property var modelData
                                    Layout.fillWidth: true
                                    implicitHeight: groupCol.implicitHeight + 24
                                    radius: Theme.radius
                                    color: Theme.popoverCard
                                    border.width: 1
                                    border.color: Theme.popoverCardBorder

                                    ColumnLayout {
                                        id: groupCol
                                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                                        spacing: 6

                                        RowLayout {
                                            Layout.bottomMargin: 2
                                            spacing: 8
                                            Icon { text: win.groupIcons[groupCard.modelData.id] ?? "keyboard"; size: 18; fill: 1; color: Theme.primary }
                                            Txt { text: I18n.t(groupCard.modelData.id); font.weight: Font.Bold }
                                        }

                                        Repeater {
                                            model: groupCard.modelData.rows
                                            RowLayout {
                                                id: line
                                                required property var modelData
                                                Layout.fillWidth: true
                                                spacing: 10
                                                Txt {
                                                    Layout.fillWidth: true
                                                    text: I18n.t(line.modelData.d)
                                                    font.pixelSize: Theme.textSmall + 1
                                                    wrapMode: Text.Wrap
                                                    maximumLineCount: 2
                                                }
                                                ColumnLayout {
                                                    spacing: 4
                                                    Repeater {
                                                        model: line.modelData.caps
                                                        RowLayout {
                                                            id: combo
                                                            required property var modelData
                                                            Layout.alignment: Qt.AlignRight
                                                            spacing: 4
                                                            Repeater {
                                                                model: combo.modelData
                                                                KeyCap { required property string modelData; label: modelData }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Txt {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 60
                    visible: win.shown.length === 0
                    text: I18n.t("Ningún atajo coincide.")
                    color: Theme.fgMuted
                }
            }

            Txt {
                Layout.fillWidth: true
                text: win.binds.length > 0 ? I18n.t("Se cambian en ~/.config/hypr/variable.lua.")
                    : I18n.t("Hyprland no describe sus atajos: copia config/hypr a ~/.config/hypr y recarga.")
                font.pixelSize: Theme.textSmall
                color: Theme.fgMuted
            }
        }
    }
}
