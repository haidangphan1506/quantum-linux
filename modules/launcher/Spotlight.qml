import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components

// Búsqueda estilo Spotlight (icono de búsqueda de la barra): una barra compacta
// en el centro; los resultados aparecen debajo solo cuando se escribe algo.
PanelWindow {
    id: win

    readonly property bool open: Shell.spotlightOpen
    property real enter: 0
    visible: open || enter > 0.001
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-spotlight"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"

    onOpenChanged: {
        anim.to = open ? 1 : 0;
        anim.duration = Math.round((open ? 160 : 100) * Theme.animMult);
        anim.restart();
        if (!open)
            return;
        input.text = "";
        list.currentIndex = 0;
        input.forceActiveFocus();
    }
    NumberAnimation { id: anim; target: win; property: "enter" }

    readonly property string query: input.text.trim()
    property var appHits: []        // apps que encajan con la consulta (quantumd, asíncrono)
    property var calcValue: null    // cálculo o conversión (quantumd, asíncrono)
    // Resultados: cálculo o conversión, apps, archivos de la carpeta personal y la web.
    // Cada uno: { name, sub, app (ícono de app) | symbol, run() }
    readonly property var results: {
        if (query === "") return [];
        const out = [];
        const value = calcValue;
        if (value !== null)
            out.push({ name: value, sub: I18n.t("Intro para copiar"), symbol: "calculate",
                       run: () => Quickshell.execDetached(["wl-copy", "--", value]) });
        for (const app of appHits)
            out.push({ name: app.name, sub: "", app: app.icon, run: () => Apps.launch(app) });
        const home = Quickshell.env("HOME");
        for (const path of files) {
            const dir = path.endsWith("/");
            const clean = dir ? path.slice(0, -1) : path;
            const cut = clean.lastIndexOf("/");
            out.push({ name: clean.slice(cut + 1), sub: clean.slice(0, cut).replace(home, "~"), symbol: dir ? "folder" : "draft",
                       run: () => Quickshell.execDetached(["xdg-open", clean]) });
        }
        out.push({ name: I18n.t("Buscar en la web"), sub: query, symbol: "travel_explore",
                   run: () => Quickshell.execDetached(["xdg-open", "https://duckduckgo.com/?q=" + encodeURIComponent(query)]) });
        return out;
    }

    // Archivos: fd con un pequeño retardo al escribir (el texto va como argumento, sin shell)
    property var files: []
    property string searched: ""
    onQueryChanged: {
        files = [];
        fileDelay.restart();
        calcValue = null;
        Apps.search(query, (r, q) => { if (q === query) appHits = r.slice(0, 5); });
        const asked = query;
        Daemon.call("info", "calc", { q: asked }, (r, err) => { if (asked === query) calcValue = err ? null : r; });
    }
    Timer {
        id: fileDelay
        interval: 180
        onTriggered: {
            fileProc.running = false;
            if (win.query.length < 2 || !win.open) return;
            win.searched = win.query;
            fileProc.command = ["fd", "--ignore-case", "--fixed-strings", "--absolute-path", "--max-results", "5", "--", win.query, Quickshell.env("HOME")];
            fileProc.running = true;
        }
    }
    Process {
        id: fileProc
        stdout: StdioCollector {
            onStreamFinished: if (win.searched === win.query) win.files = text.split("\n").filter(l => l)
        }
    }

    function activate(i: int): void {
        const item = results[i];
        if (!item)
            return;
        item.run();
        Shell.spotlightOpen = false;
    }

    MouseArea {
        anchors.fill: parent
        enabled: win.open
        onClicked: Shell.spotlightOpen = false
    }

    // Botones redondos junto a la búsqueda (como Spotlight de macOS Tahoe)
    readonly property var navButtons: [
        { icon: "apps", label: I18n.t("Aplicaciones"), run: () => Shell.toggleApps() },
        { icon: "folder", label: I18n.t("Archivos"), run: () => Quickshell.execDetached(["xdg-open", Quickshell.env("HOME")]) },
        { icon: "layers", label: I18n.t("Acciones"), run: () => Shell.overviewRequest("open") },
        { icon: "content_paste", label: I18n.t("Portapapeles"), run: () => Shell.toggleClipboard() },
        { icon: "mood", label: "Emoji", run: () => Quickshell.execDetached(["sh", "-c", "for c in gnome-characters smile wofi-emoji rofimoji emote; do command -v $c >/dev/null && exec $c; done"]) }
    ]
    property string hoverLabel: ""
    Timer { id: hoverClear; interval: 350; onTriggered: win.hoverLabel = "" }
    readonly property bool joined: results.length > 0      // con resultados la píldora ocupa todo el ancho y los botones se ocultan

    Item {
        id: card
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.4 - 24)
        width: Math.min(640, parent.width - 40)
        height: 48
        opacity: win.enter
        scale: 0.97 + 0.03 * win.enter
        transformOrigin: Item.Top

        Row {
            id: bar
            spacing: 12

            // píldora de búsqueda
            Card {
                id: pill
                width: win.joined ? card.width : card.width - 5 * 60
                Behavior on width { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                height: 48
                radius: 24

                MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }
                Icon { id: sIcon; x: 16; anchors.verticalCenter: parent.verticalCenter; text: "search"; size: 22; color: Theme.fgMuted }
                TextInput {
                    id: input
                    x: 48
                    width: parent.width - 48 - 18
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: Theme.font
                    font.pixelSize: 17
                    color: Theme.fg
                    selectionColor: Theme.primary
                    selectedTextColor: Theme.primaryFg
                    clip: true
                    onTextChanged: list.currentIndex = 0

                    Txt {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !input.text && input.preeditText === ""
                        text: win.hoverLabel !== "" ? win.hoverLabel : I18n.t("Spotlight")
                        font.pixelSize: 17
                        color: Theme.fgMuted
                    }

                    Keys.onEscapePressed: Shell.spotlightOpen = false
                    Keys.onReturnPressed: win.activate(list.currentIndex)
                    Keys.onEnterPressed: win.activate(list.currentIndex)
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_Down) list.currentIndex = Math.min(win.results.length - 1, list.currentIndex + 1);
                        else if (e.key === Qt.Key_Up) list.currentIndex = Math.max(0, list.currentIndex - 1);
                        else return;
                        e.accepted = true;
                    }
                }
            }

            // cinco botones redondos
            Repeater {
                model: win.navButtons
                Card {
                    id: nb
                    required property var modelData
                    width: 48; height: 48; radius: 24
                    opacity: win.joined ? 0 : 1
                    visible: opacity > 0
                    Behavior on opacity { NumberAnimation { duration: Theme.animFast } }
                    color: nbArea.containsMouse ? Theme.alpha(Theme.fg, 0.14) : Theme.glassPanel
                    scale: nbArea.pressed ? 0.94 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Icon { anchors.centerIn: parent; text: nb.modelData.icon; size: 22 }
                    MouseArea {
                        id: nbArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: { hoverClear.stop(); win.hoverLabel = nb.modelData.label; }
                        onExited: hoverClear.restart()
                        onClicked: { Shell.spotlightOpen = false; nb.modelData.run(); }
                    }
                }
            }
        }

        // resultados: tarjeta aparte debajo de la píldora
        Card {
            id: resCard
            y: 48 + 8
            width: parent.width
            height: list.contentHeight + 20
            radius: 28
            visible: win.results.length > 0
            MouseArea { anchors.fill: parent }

        ListView {
            id: list
            anchors { top: parent.top; left: parent.left; right: parent.right; margins: 10 }
            height: contentHeight
            visible: win.results.length > 0
            interactive: false
            model: win.results
            currentIndex: 0

            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                width: list.width
                height: 48
                radius: Theme.radiusSmall
                color: ListView.isCurrentItem ? Theme.alpha(Theme.primary, 0.9) : "transparent"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 12
                    AppIcon { visible: !!row.modelData.app; size: 30; name: row.modelData.app ?? "" }
                    Icon {
                        visible: !row.modelData.app
                        Layout.preferredWidth: 30
                        text: row.modelData.symbol ?? ""
                        size: 24
                        color: row.ListView.isCurrentItem ? Theme.primaryFg : Theme.fg
                    }
                    Txt {
                        Layout.fillWidth: true
                        text: row.modelData.name
                        color: row.ListView.isCurrentItem ? Theme.primaryFg : Theme.fg
                        elide: Text.ElideRight
                    }
                    Txt {
                        Layout.maximumWidth: row.width * 0.45
                        visible: text !== ""
                        text: row.modelData.sub
                        color: row.ListView.isCurrentItem ? Theme.primaryFg : Theme.fgMuted
                        font.pixelSize: Theme.textSmall
                        elide: Text.ElideMiddle
                    }
                    Txt {
                        visible: row.ListView.isCurrentItem
                        text: "↵"
                        color: Theme.primaryFg
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: list.currentIndex = row.index
                    onClicked: win.activate(row.index)
                }
            }
        }
        }
    }
}
