import QtQuick
import QtCore as Core
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components
import "layout.js" as Layout
import "widgets.js" as Widgets

// El escritorio (como el Finder): los archivos de la carpeta Escritorio y los widgets.
// Clic elige (Ctrl+clic o arrastrar un recuadro: varios), doble clic abre, arrastrar
// recoloca o mete en una carpeta, clic derecho abre el menú. Teclado: Intro renombra,
// Supr a la papelera, espacio vista previa, Ctrl+C/X/V, Ctrl+A, Ctrl+Mayús+N, Ctrl+O.
PanelWindow {
    id: win

    screen: Quickshell.screens[0]
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quantum-desktop"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Normal
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"

    readonly property string dirUrl: Core.StandardPaths.writableLocation(Core.StandardPaths.DesktopLocation)
    readonly property string dir: decodeURIComponent(dirUrl.replace(/^file:\/\//, ""))
    readonly property var filesCmd: ["sh", Quickshell.shellDir + "/scripts/rust-run.sh", "quantum-helper", "files"]
    readonly property int cellW: 96
    readonly property int cellH: 104
    readonly property int rows: Math.max(1, Math.floor((height - 24) / cellH))
    readonly property int cols: Math.max(1, Math.floor((width - 24) / cellW))

    property var names: []
    property var selected: []
    property var cut: []              // rutas cortadas (se mueven al pegar)
    property string renaming: ""
    property string pendingRename: "" // recién creada: renombrar en cuanto aparezca
    property point dragOffset: Qt.point(0, 0)
    property string dragging: ""

    readonly property var cells: Layout.arrange(names, Settings.desktop.positions ?? {}, cols, rows)

    // Cada icono se queda donde está: se guarda el sitio de todos, así un archivo
    // nuevo ocupa un hueco libre en vez de empujar a los demás.
    onCellsChanged: remember.restart()
    Timer {
        id: remember
        interval: 500
        onTriggered: {
            if (!win.names.length || win.width < 200 || win.height < 200 || !Settings.loaded) return;
            const saved = Settings.desktop.positions ?? {};
            if (win.names.every(n => saved[n] && saved[n][0] === win.cells[n][0] && saved[n][1] === win.cells[n][1])) return;
            Settings.set("desktop", "positions", Object.assign({}, win.cells));
        }
    }

    function path(name: string): string { return dir + "/" + name; }
    function fileUrl(p: string): string { return "file://" + p.split("/").map(encodeURIComponent).join("/"); }
    function isDir(name: string): bool {
        const i = names.indexOf(name);
        return i >= 0 && files.get(i, "fileIsDir");
    }
    function open(name: string): void {
        const p = path(name);
        Quickshell.execDetached(name.endsWith(".desktop") ? filesCmd.concat(["launch", p, I18n.t("No se abrió: es un lanzador sin permiso de ejecución. Si confías en él, márcalo como ejecutable.")]) : ["xdg-open", p]);
    }
    function preview(): void {
        const p = selected.length === 1 ? path(selected[0]) : "";
        if (p && Shell.canPreview(p)) Shell.preview(p);
    }
    function trash(): void {
        if (!selected.length) return;
        Quickshell.execDetached(["gio", "trash", "--"].concat(selected.map(path)));
        selected = [];
    }
    function files_(args: var): void {
        op.command = filesCmd.concat(args);
        op.running = true;
    }
    function newFolder(): void {
        if (!op.running) {
            op.creating = true;
            files_(["newfolder", dir, I18n.t("Carpeta sin título")]);
        }
    }
    function copy(isCut: bool): void {
        if (!selected.length) return;
        const paths = selected.map(path);
        cut = isCut ? paths : [];
        Quickshell.execDetached(["wl-copy", "--type", "text/uri-list", "--", paths.map(fileUrl).join("\r\n")]);
    }
    function paste(): void { clip.running = true; }
    function uriPaths(list: var): var {
        return list.map(u => String(u).trim()).filter(u => u.startsWith("file://"))
                   .map(u => decodeURIComponent(u.replace(/^file:\/\/[^\/]*/, "")));
    }
    function startRename(): void {
        if (selected.length === 1) renaming = selected[0];
    }
    function finishRename(name: string, text: string): void {
        renaming = "";
        keys.forceActiveFocus();
        const next = text.trim();
        if (!next || next === name || next.includes("/")) return;
        // conservar el sitio con el nombre nuevo
        const pos = Object.assign({}, cells);
        pos[next] = pos[name];
        delete pos[name];
        Settings.set("desktop", "positions", pos);
        selected = [next];
        files_(["rename", path(name), next]);
    }
    function moveSelection(name: string, dx: real, dy: real): void {
        const moving = selected.includes(name) ? selected : [name];
        // soltado encima de una carpeta: meter dentro
        const from = cells[name];
        const dc = -Math.round(dx / cellW), dr = Math.round(dy / cellH);
        const target = names.find(n => !moving.includes(n) && isDir(n) && cells[n][0] === from[0] + dc && cells[n][1] === from[1] + dr);
        if (target) {
            files_(["move", path(target)].concat(moving.map(path)));
            selected = [];
        } else if (dc || dr) {
            Settings.set("desktop", "positions", Layout.move(cells, moving, dc, dr, cols, rows));
        }
    }
    function select(name: string, add: bool): void {
        if (add) selected = selected.includes(name) ? selected.filter(n => n !== name) : selected.concat([name]);
        else if (!selected.includes(name)) selected = [name];
    }

    // FolderListModel enseña otra carpeta si la pedida no existe: crearla antes
    Process {
        running: true
        command: ["mkdir", "-p", "--", win.dir]
        onExited: files.folder = win.dirUrl
    }
    FolderListModel {
        id: files
        showDirs: true
        showDirsFirst: true
        showHidden: false
        showDotAndDotDot: false
        onCountChanged: refresh.restart()
        onStatusChanged: refresh.restart()
    }
    // un renombrado no cambia la cuenta: también al cambiar las filas
    Connections {
        target: files
        function onRowsInserted(): void { refresh.restart(); }
        function onRowsRemoved(): void { refresh.restart(); }
        function onDataChanged(): void { refresh.restart(); }
        function onLayoutChanged(): void { refresh.restart(); }
        function onModelReset(): void { refresh.restart(); }
    }
    Timer {
        id: refresh
        interval: 60
        onTriggered: {
            const out = [];
            if (String(files.folder) === win.dirUrl)
                for (let i = 0; i < files.count; i++) out.push(files.get(i, "fileName"));
            win.names = out;
            win.selected = win.selected.filter(n => out.includes(n));
            if (win.pendingRename && out.includes(win.pendingRename)) {
                win.selected = [win.pendingRename];
                win.renaming = win.pendingRename;
                win.pendingRename = "";
            }
        }
    }
    Process {
        id: op
        property bool creating: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (!op.creating) return;
                op.creating = false;
                win.pendingRename = text.trim().split("/").pop();
                refresh.restart();
            }
        }
        stderr: StdioCollector {
            onStreamFinished: if (text.trim()) Quickshell.execDetached(["notify-send", "-a", "Quantum", I18n.t("Archivos"), text.trim()])
        }
    }
    Process {
        id: clip
        command: ["wl-paste", "--no-newline", "--type", "text/uri-list"]
        stdout: StdioCollector {
            onStreamFinished: {
                const paths = win.uriPaths(text.split("\n"));
                if (!paths.length) return;
                const moving = paths.every(p => win.cut.includes(p));
                win.files_([moving ? "move" : "copy", win.dir].concat(paths));
                if (moving) win.cut = [];
            }
        }
    }

    // archivos soltados desde otra app (se copian)
    DropArea {
        anchors.fill: parent
        onDropped: drop => {
            const paths = win.uriPaths(drop.urls).filter(p => p.slice(0, p.lastIndexOf("/")) !== win.dir);
            if (paths.length) win.files_(["copy", win.dir].concat(paths));
            drop.accept();
        }
    }

    // fondo: quitar selección, recuadro de selección y menú
    MouseArea {
        id: background
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property point start
        property bool band: false
        onPressed: e => {
            keys.forceActiveFocus();
            win.renaming = "";
            menu.visible = false;
            if (e.button === Qt.RightButton) { menu.show(e.x, e.y, false); return; }
            start = Qt.point(e.x, e.y);
            band = Settings.desktop.icons;
            if (!(e.modifiers & Qt.ControlModifier)) win.selected = [];
        }
        onPositionChanged: e => {
            if (!band || !pressed) return;
            rubber.x = Math.min(start.x, e.x);
            rubber.y = Math.min(start.y, e.y);
            rubber.width = Math.abs(e.x - start.x);
            rubber.height = Math.abs(e.y - start.y);
            win.selected = win.names.filter(n => {
                const x = grid.x + grid.width - (win.cells[n][0] + 1) * win.cellW, y = grid.y + win.cells[n][1] * win.cellH;
                return x + 16 < rubber.x + rubber.width && x + win.cellW - 16 > rubber.x
                    && y + 16 < rubber.y + rubber.height && y + win.cellH - 16 > rubber.y;
            });
        }
        onReleased: { band = false; rubber.width = 0; rubber.height = 0; }
    }

    DesktopWidgets {
        id: widgets
        anchors.fill: parent
        onMenuRequested: (uid, x, y) => {
            keys.forceActiveFocus();
            win.renaming = "";
            menu.show(x, y, false);
            menu.widget = uid;
        }
    }

    function closeWidgetPanels(): void {
        editor.uid = "";
        Shell.widgetEdit = false;
        keys.forceActiveFocus();
    }
    // la galería se puede cerrar desde fuera (IPC `shell widgets`)
    Connections {
        target: Shell
        function onWidgetEditChanged(): void {
            widgets.ghost = null;
            if (!Shell.widgetEdit) keys.forceActiveFocus();
        }
    }

    Item {
        id: grid
        visible: Settings.desktop.icons
        anchors { fill: parent; margins: 12 }

        Repeater {
            model: Settings.desktop.icons ? win.names : []
            Item {
                id: cell
                required property string modelData
                readonly property var at: win.cells[modelData] ?? [0, 0]
                readonly property bool on: win.selected.includes(modelData)
                readonly property bool folder: win.isDir(modelData)
                readonly property bool image: /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(modelData)
                // mientras se arrastra, todo lo elegido sigue al puntero
                readonly property bool follows: win.dragging !== "" && (win.dragging === modelData || (on && win.selected.includes(win.dragging)))
                x: grid.width - (at[0] + 1) * win.cellW + (follows ? win.dragOffset.x : 0)
                y: at[1] * win.cellH + (follows ? win.dragOffset.y : 0)
                z: follows ? 2 : 0
                width: win.cellW
                height: win.cellH
                opacity: win.cut.includes(win.path(modelData)) ? 0.5 : 1

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 3
                    radius: 8
                    color: cell.on ? Qt.rgba(1, 1, 1, 0.18) : "transparent"
                }
                Image {
                    visible: cell.image
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 10
                    width: 56; height: 56
                    source: cell.image ? win.fileUrl(win.path(cell.modelData)) : ""
                    sourceSize: Qt.size(112, 112)
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                }
                Icon {
                    visible: !cell.image
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 10
                    text: cell.folder ? "folder" : cell.modelData.endsWith(".desktop") ? "rocket_launch" : "draft"
                    size: 52
                    fill: 1
                    color: cell.folder ? "#5AC8FA" : "#f5f5f7"
                }
                Txt {
                    visible: win.renaming !== cell.modelData
                    anchors { left: parent.left; right: parent.right; margins: 4 }
                    y: 70
                    text: cell.modelData.replace(/\.desktop$/, "")
                    font.pixelSize: Theme.textSmall
                    color: "white"
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.7)
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    preventStealing: true
                    property point press
                    onPressed: e => {
                        keys.forceActiveFocus();
                        win.renaming = "";
                        menu.visible = false;
                        const add = (e.modifiers & Qt.ControlModifier) !== 0;
                        win.select(cell.modelData, add);
                        press = mapToItem(grid, e.x, e.y);
                        if (e.button === Qt.RightButton) {
                            const p = mapToItem(background, e.x, e.y);
                            menu.show(p.x, p.y, true);
                        }
                    }
                    onPositionChanged: e => {
                        if (!(pressedButtons & Qt.LeftButton)) return;
                        const now = mapToItem(grid, e.x, e.y);
                        const dx = now.x - press.x, dy = now.y - press.y;
                        if (win.dragging === "" && Math.abs(dx) < 8 && Math.abs(dy) < 8) return;
                        win.dragging = cell.modelData;
                        win.dragOffset = Qt.point(dx, dy);
                    }
                    onReleased: e => {
                        if (win.dragging !== "") {
                            // copiar los números: una `point` leída de la propiedad sigue atada a ella
                            const dx = win.dragOffset.x, dy = win.dragOffset.y;
                            win.dragging = "";
                            win.dragOffset = Qt.point(0, 0);
                            win.moveSelection(cell.modelData, dx, dy);
                        } else if (e.button === Qt.LeftButton && !(e.modifiers & Qt.ControlModifier)) {
                            win.selected = [cell.modelData];
                        }
                    }
                    onDoubleClicked: e => { if (e.button === Qt.LeftButton) win.open(cell.modelData); }
                }
                Loader {
                    active: win.renaming === cell.modelData
                    y: 70
                    anchors.horizontalCenter: parent.horizontalCenter
                    sourceComponent: Rectangle {
                        width: win.cellW - 4
                        height: edit.implicitHeight + 4
                        radius: 4
                        color: "white"
                        TextInput {
                            id: edit
                            anchors { left: parent.left; right: parent.right; margins: 4; verticalCenter: parent.verticalCenter }
                            horizontalAlignment: implicitWidth > width ? TextInput.AlignLeft : TextInput.AlignHCenter
                            clip: true
                            text: cell.modelData
                            font.family: Theme.font
                            font.pixelSize: Theme.textSmall
                            color: "#1d1d1f"
                            selectByMouse: true
                            Component.onCompleted: {
                                forceActiveFocus();
                                // preseleccionar el nombre sin la extensión, como el Finder
                                const dot = cell.folder ? -1 : text.lastIndexOf(".");
                                select(0, dot > 0 ? dot : text.length);
                            }
                            onAccepted: win.finishRename(cell.modelData, text)
                            Keys.onEscapePressed: { win.renaming = ""; keys.forceActiveFocus(); }
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        id: rubber
        visible: width > 2 && height > 2
        color: Theme.alpha(Theme.accent, 0.18)
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.7)
    }

    Item {
        id: keys
        focus: true
        Keys.onPressed: e => {
            const ctrl = (e.modifiers & Qt.ControlModifier) !== 0;
            if (!Settings.desktop.icons && e.key !== Qt.Key_Escape) return;
            if (ctrl && e.key === Qt.Key_A) win.selected = win.names.slice();
            else if (ctrl && e.key === Qt.Key_C) win.copy(false);
            else if (ctrl && e.key === Qt.Key_X) win.copy(true);
            else if (ctrl && e.key === Qt.Key_V) win.paste();
            else if (ctrl && (e.modifiers & Qt.ShiftModifier) && e.key === Qt.Key_N) win.newFolder();
            else if (ctrl && e.key === Qt.Key_O) win.selected.forEach(win.open);
            else if (e.key === Qt.Key_Delete) win.trash();
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_F2) win.startRename();
            else if (e.key === Qt.Key_Space) win.preview();
            else if (e.key === Qt.Key_Escape) { win.selected = []; menu.visible = false; win.closeWidgetPanels(); }
            else return;
            e.accepted = true;
        }
    }

    WidgetGallery {
        host: widgets
        visible: Shell.widgetEdit
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        onClosed: win.closeWidgetPanels()
    }

    WidgetEditor {
        id: editor
        host: widgets
        onClosed: { uid = ""; keys.forceActiveFocus(); }
    }

    Rectangle {
        id: menu
        property bool onFile: false
        property string widget: ""       // uid: menú de un widget
        onHeightChanged: if (visible) y = Math.max(0, Math.min(y, win.height - height - 4))
        readonly property var widgetEntries: {
            const uid = widget, item = uid ? widgets.item(uid) : null;
            if (!item) return [];
            const info = Widgets.info(item.type);
            return [
                { t: I18n.t("Editar «%1»").arg(I18n.t(info.t)), when: !!info.editable, run: () => editor.uid = uid },
            ].concat(info.sizes.length > 1 ? info.sizes.map(s => (
                { t: (s === item.size ? "✓ " : "    ") + I18n.t(Widgets.sizeNames[s]), run: () => widgets.resize(uid, s) }
            )) : []).concat([
                { t: I18n.t("Eliminar widget"), run: () => { if (editor.uid === uid) editor.uid = ""; widgets.remove(uid); } },
                { t: I18n.t("Editar widgets") + "…", run: () => Shell.widgetEdit = true },
            ]);
        }
        function show(px: real, py: real, file: bool): void {
            onFile = file;
            widget = "";
            visible = true;
            x = Math.min(px, win.width - width - 4);
            y = Math.min(py, win.height - height - 4);
        }
        readonly property var entries: widget ? widgetEntries : onFile ? [
            { t: I18n.t("Abrir"), run: () => win.selected.forEach(win.open) },
            { t: I18n.t("Vista previa"), when: win.selected.length === 1 && Shell.canPreview(win.selected[0]), run: () => win.preview() },
            { t: I18n.t("Renombrar"), when: win.selected.length === 1, run: () => win.startRename() },
            { t: I18n.t("Copiar"), run: () => win.copy(false) },
            { t: I18n.t("Cortar"), run: () => win.copy(true) },
            { t: I18n.t("Mover a la papelera"), run: () => win.trash() },
        ] : [
            { t: I18n.t("Nueva carpeta"), when: Settings.desktop.icons, run: () => win.newFolder() },
            { t: I18n.t("Pegar"), when: Settings.desktop.icons, run: () => win.paste() },
            { t: I18n.t("Ordenar iconos"), when: Settings.desktop.icons, run: () => Settings.set("desktop", "positions", ({})) },
            { t: I18n.t("Editar widgets") + "…", run: () => { Shell.widgetEdit = true; keys.forceActiveFocus(); } },
            { t: I18n.t("Recolocar widgets"), when: widgets.items.some(o => o.x !== undefined), run: () => widgets.tidy() },
            { t: I18n.t("Cambiar el fondo de pantalla…"), run: () => Shell.toggleWallpapers() },
            { t: I18n.t("Opciones del escritorio…"), run: () => Shell.personalizePage("desktop") },
            { t: I18n.t("Abrir la carpeta Escritorio"), run: () => Quickshell.execDetached(["xdg-open", win.dir]) },
        ]
        visible: false
        width: 240
        height: menuCol.implicitHeight + 12
        radius: 10
        color: Theme.alpha(Theme.surface, 0.97)   // opaco: encima hay iconos
        border.width: 1
        border.color: Theme.glassBorder
        Column {
            id: menuCol
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
            Repeater {
                model: menu.entries.filter(x => x.when !== false)
                Rectangle {
                    id: item
                    required property var modelData
                    width: menuCol.width
                    height: 28
                    radius: 6
                    color: over.containsMouse ? Theme.accent : "transparent"
                    Txt { x: 8; anchors.verticalCenter: parent.verticalCenter; text: item.modelData.t; color: over.containsMouse ? "white" : Theme.fg }
                    MouseArea {
                        id: over
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: { const run = item.modelData.run; menu.visible = false; run(); }
                    }
                }
            }
        }
    }
}
