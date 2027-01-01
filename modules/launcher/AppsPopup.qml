import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// «Aplicaciones» (como macOS Tahoe): ventana flotante con buscador, filtros por categoría,
// una fila de las más usadas y todas las apps A→Z. Se abre desde el dock, desde Spotlight
// o con `qs ipc call shell apps`. Usa la capa quantum-launcher para heredar su desenfoque.
PanelWindow {
    id: win

    readonly property bool open: Shell.appsOpen
    property real enter: 0
    visible: open || enter > 0.001
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-launcher"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"

    onOpenChanged: {
        anim.to = open ? 1 : 0;
        anim.duration = Math.round((open ? 180 : 110) * Theme.animMult);
        anim.restart();
        if (!open)
            return;
        input.text = "";
        category = "";
        menu = null;
        sel = -1;
        flick.contentY = 0;
        input.forceActiveFocus();
    }
    NumberAnimation { id: anim; target: win; property: "enter"; easing.type: Easing.OutCubic }

    // ---------- datos ----------
    // Categorías del .desktop (freedesktop): gana la primera fila que coincida.
    readonly property var categories: [
        { id: "creative", t: I18n.t("Creatividad"), match: ["Graphics", "Photography", "AudioVideoEditing"] },
        { id: "fun", t: I18n.t("Entretenimiento"), match: ["Game", "AudioVideo", "Audio", "Video"] },
        { id: "work", t: I18n.t("Productividad y finanzas"), match: ["WebBrowser", "Office", "Finance", "Development"] },
        { id: "social", t: I18n.t("Social"), match: ["InstantMessaging", "Chat", "Email", "News", "Network"] },
        { id: "tools", t: I18n.t("Utilidades"), match: ["Utility", "System", "Settings"] }
    ]
    // en el orden en que se ven las pestañas
    readonly property var chips: ["work", "tools", "creative", "fun", "social"]
        .map(id => categories.find(c => c.id === id))
        .concat([{ id: "other", t: I18n.t("Otros") }])

    function categoryOf(app: var): string {
        const raw = app.categories ?? [];
        const own = typeof raw === "string" ? raw.split(";") : Array.from(raw);
        return categories.find(c => c.match.some(m => own.indexOf(m) >= 0))?.id ?? "other";
    }

    property string category: ""     // "" = todas
    readonly property string query: input.text.trim()
    readonly property var sorted: Apps.all.slice().sort((a, b) => a.name.localeCompare(b.name, I18n.lang))
    readonly property var suggestions: query === "" && category === "" ? Apps.frequent(columns) : []
    property var hits: []           // resultados de la búsqueda (quantumd, asíncrono)
    readonly property var apps: query !== "" ? hits
                              : category !== "" ? sorted.filter(a => categoryOf(a) === category)
                              : sorted
    // selección con teclado: índice en sugerencias + apps; -1 = ninguna
    readonly property var items: suggestions.concat(apps)
    property int sel: -1
    readonly property int columns: Math.max(4, Math.min(7, Math.floor((card.width - 24) / 108)))

    onQueryChanged: {
        Apps.search(query, (r, q) => { if (q === query) hits = r; });
        sel = query !== "" ? 0 : -1;
        flick.contentY = 0;
    }
    onCategoryChanged: {
        sel = -1;
        flick.contentY = 0;
    }

    function close(): void { Shell.appsOpen = false; }
    function launch(app: var): void {
        if (!app)
            return;
        close();
        Apps.launch(app);
    }

    // mover la selección respetando las dos cuadrículas (sugerencias arriba, apps debajo)
    function move(dx: int, dy: int): void {
        const n = items.length;
        if (n === 0)
            return;
        if (sel < 0) {
            sel = 0;
        } else if (dx !== 0) {
            sel = Math.max(0, Math.min(n - 1, sel + dx));
        } else {
            const s = suggestions.length;
            const col = sel < s ? sel : (sel - s) % columns;
            if (dy > 0)
                sel = sel < s ? Math.min(n - 1, s + col) : Math.min(n - 1, sel + columns);
            else if (sel >= s)
                sel = sel - s >= columns ? sel - columns : (s > 0 ? Math.min(s - 1, col) : sel);
        }
        Qt.callLater(win.reveal);
    }
    function reveal(): void {
        const s = suggestions.length;
        const cell = sel < s ? topRep.itemAt(sel) : allRep.itemAt(sel - s);
        if (!cell)
            return;
        const y = cell.mapToItem(flick.contentItem, 0, 0).y;
        if (y < flick.contentY)
            flick.contentY = Math.max(0, y - 8);
        else if (y + cell.height > flick.contentY + flick.height)
            flick.contentY = y + cell.height - flick.height + 8;
    }

    // ---------- menús (⋯ y clic derecho) ----------
    property var menu: null          // [{ icon, text, run }]
    property point menuPos: Qt.point(0, 0)
    function openMenu(at: Item, x: real, y: real, entries: var): void {
        menuPos = at.mapToItem(card, x, y);
        menu = entries;
    }
    function appMenu(app: var): var {
        const pinned = Apps.isPinned(app.id);
        const list = (Settings.dock.pinned ?? []).filter(id => id !== app.id);
        return [
            { icon: "open_in_new", text: I18n.t("Abrir"), run: () => win.launch(app) },
            { icon: pinned ? "keep_off" : "keep", text: pinned ? I18n.t("Quitar del Dock") : I18n.t("Añadir al Dock"),
              run: () => Settings.setPinned(pinned ? list : list.concat([app.id])) },
            { icon: "visibility_off", text: I18n.t("Ocultar del menú"), run: () => Apps.setVisible(app, false) }
        ];
    }

    component AppCell: MouseArea {
        id: cell
        required property var modelData
        property int slot: 0
        width: grid.cellW
        height: 96
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: e => {
            if (e.button === Qt.RightButton)
                win.openMenu(cell, e.x, e.y, win.appMenu(cell.modelData));
            else
                win.launch(cell.modelData);
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: 2
            radius: Theme.radius
            color: Theme.alpha(Theme.fg, win.sel === cell.slot ? 0.16 : (cell.containsMouse ? 0.07 : 0))
        }
        AppIcon {
            id: icon
            anchors.horizontalCenter: parent.horizontalCenter
            y: 10
            size: 56
            name: cell.modelData.icon ?? ""
            scale: cell.pressed ? 0.92 : 1
            Behavior on scale { NumberAnimation { duration: Theme.animFast } }
        }
        Txt {
            anchors.top: icon.bottom
            anchors.topMargin: 6
            x: 6
            width: parent.width - 12
            horizontalAlignment: Text.AlignHCenter
            text: cell.modelData.name
            font.pixelSize: Theme.textSmall
        }
    }

    // clic fuera = cerrar
    MouseArea {
        anchors.fill: parent
        enabled: win.open
        onClicked: win.close()
    }

    Card {
        id: card
        width: Math.min(780, parent.width - 40)
        height: Math.min(540, parent.height - 120)
        anchors.centerIn: parent
        radius: 30
        color: Theme.alpha(Theme.surface, Theme.dark ? 0.68 : 0.72)
        opacity: win.enter
        scale: 0.95 + 0.05 * win.enter

        MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }

        // ------------------------------------------------ buscador
        Item {
            id: header
            x: 20
            y: 10
            width: parent.width - 40
            height: 44

            Icon { id: glyph; anchors.verticalCenter: parent.verticalCenter; text: "apps"; size: 26; color: Theme.fgMuted }
            TextInput {
                id: input
                anchors.left: glyph.right
                anchors.right: more.left
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                font.family: Theme.font
                font.pixelSize: 22
                color: Theme.fg
                selectionColor: Theme.primary
                selectedTextColor: Theme.primaryFg
                clip: true

                Txt {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !input.text && input.preeditText === ""
                    text: I18n.t("Aplicaciones")
                    font.pixelSize: 22
                    color: Theme.fgMuted
                }

                Keys.onEscapePressed: {
                    if (win.menu) win.menu = null;
                    else if (input.text !== "") input.text = "";
                    else win.close();
                }
                Keys.onReturnPressed: win.launch(win.items[Math.max(0, win.sel)])
                Keys.onEnterPressed: win.launch(win.items[Math.max(0, win.sel)])
                Keys.onPressed: e => {
                    if (e.key === Qt.Key_Down) win.move(0, 1);
                    else if (e.key === Qt.Key_Up) win.move(0, -1);
                    // ← → mueven la selección solo si ya hay una; si no, el cursor del texto
                    else if (e.key === Qt.Key_Right && win.sel >= 0) win.move(1, 0);
                    else if (e.key === Qt.Key_Left && win.sel >= 0) win.move(-1, 0);
                    else return;
                    e.accepted = true;
                }
            }
            MouseArea {
                id: more
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: win.openMenu(more, -200, height + 4, [
                    { icon: "fullscreen", text: I18n.t("Ver en pantalla completa"), run: () => Shell.launchpadRequest("open") },
                    { icon: "tune", text: I18n.t("Gestionar aplicaciones"), run: () => Shell.personalizePage("apps") }
                ])
                Rectangle { anchors.fill: parent; radius: 15; color: Theme.alpha(Theme.fg, more.containsMouse ? 0.16 : 0.08) }
                Icon { anchors.centerIn: parent; text: "more_horiz"; size: 20 }
            }
        }

        Rectangle { x: 16; y: 60; width: parent.width - 32; height: 1; color: Theme.alpha(Theme.fg, 0.12) }

        // ------------------------------------------------ categorías
        RowLayout {
            id: chipRow
            x: 16
            y: 70
            width: parent.width - 32
            height: 26
            spacing: 6
            Repeater {
                model: win.chips
                MouseArea {
                    id: chip
                    required property var modelData
                    readonly property bool current: win.category === modelData.id
                    Layout.fillWidth: true
                    Layout.preferredWidth: chipText.implicitWidth + 16
                    Layout.fillHeight: true
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        input.text = "";
                        win.category = current ? "" : modelData.id;
                        input.forceActiveFocus();
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                        color: chip.current ? Theme.primary : Theme.alpha(Theme.fg, chip.containsMouse ? 0.16 : 0.08)
                    }
                    Txt {
                        id: chipText
                        anchors.fill: parent
                        anchors.leftMargin: 4
                        anchors.rightMargin: 4
                        horizontalAlignment: Text.AlignHCenter
                        text: chip.modelData.t
                        font.pixelSize: Theme.textSmall
                        color: chip.current ? Theme.primaryFg : Theme.fg
                    }
                }
            }
        }

        // ------------------------------------------------ apps
        Flickable {
            id: flick
            x: 12
            y: 104
            width: parent.width - 24
            height: parent.height - y - 12
            contentWidth: width
            contentHeight: grid.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            onContentYChanged: win.menu = null

            Column {
                id: grid
                readonly property real cellW: flick.width / win.columns
                width: flick.width
                spacing: 6

                Row {
                    visible: win.suggestions.length > 0
                    Repeater {
                        id: topRep
                        model: win.suggestions
                        AppCell { required property int index; slot: index }
                    }
                }
                Rectangle {
                    visible: win.suggestions.length > 0
                    x: 4
                    width: parent.width - 8
                    height: 1
                    color: Theme.alpha(Theme.fg, 0.12)
                }
                Grid {
                    columns: win.columns
                    rowSpacing: 4
                    Repeater {
                        id: allRep
                        model: win.apps
                        AppCell { required property int index; slot: win.suggestions.length + index }
                    }
                }
            }
        }

        // barra de desplazamiento fina
        Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: 5
            visible: flick.contentHeight > flick.height
            y: flick.y + flick.visibleArea.yPosition * flick.height
            width: 4
            height: flick.visibleArea.heightRatio * flick.height
            radius: 2
            color: Theme.alpha(Theme.fg, 0.28)
        }

        Txt {
            anchors.centerIn: flick
            visible: win.apps.length === 0
            text: win.query !== "" ? I18n.t("No encontré nada con «") + input.text + "»" : ""
            color: Theme.fgMuted
        }

        // ------------------------------------------------ menú
        MouseArea {
            anchors.fill: parent
            visible: !!win.menu
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: win.menu = null
        }
        Rectangle {
            visible: !!win.menu
            x: Math.max(8, Math.min(win.menuPos.x, card.width - width - 8))
            y: Math.max(8, Math.min(win.menuPos.y, card.height - height - 8))
            width: 230
            height: menuCol.implicitHeight + 12
            radius: 10
            color: Theme.alpha(Theme.surfaceHigh, 0.97)
            border.width: 1
            border.color: Theme.alpha(Theme.fg, 0.12)
            Column {
                id: menuCol
                x: 6
                y: 6
                width: parent.width - 12
                Repeater {
                    model: win.menu ?? []
                    MouseArea {
                        id: opt
                        required property var modelData
                        width: menuCol.width
                        height: 34
                        hoverEnabled: true
                        onClicked: {
                            const run = opt.modelData.run;
                            win.menu = null;
                            run();
                        }
                        Rectangle { anchors.fill: parent; radius: 6; color: opt.containsMouse ? Theme.alpha(Theme.primary, 0.18) : "transparent" }
                        Row {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10
                            Icon { text: opt.modelData.icon; size: 18 }
                            Txt { text: opt.modelData.text }
                        }
                    }
                }
            }
        }
    }
}
