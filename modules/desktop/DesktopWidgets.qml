import QtQuick
import qs.services
import qs.components
import "widgets.js" as Widgets

// Widgets del escritorio (como macOS). Se arrastran (encajan en la rejilla sin solaparse), clic
// derecho abre su menú (editar, tamaño, eliminar) y en modo edición (Shell.widgetEdit) llevan un «−».
Item {
    id: root

    signal menuRequested(string uid, real x, real y)

    readonly property var items: Widgets.load(Settings.desktop.widgets, Settings.desktop.widgetPos)
    readonly property var at: Widgets.layout(items, width, height)
    // Solo cambia al añadir o quitar: así los demás widgets no se vuelven a crear
    property var uids: []
    onItemsChanged: syncUids()
    Component.onCompleted: syncUids()
    function syncUids(): void {
        const next = items.map(o => o.uid);
        if (next.join() !== uids.join()) uids = next;
    }

    function item(uid: string): var { return items.find(o => o.uid === uid) ?? null; }
    function save(next: var): void {
        // el formato antiguo guardaba las posiciones aparte: ya van dentro de cada widget
        if (Object.keys(Settings.desktop.widgetPos ?? {}).length) Settings.set("desktop", "widgetPos", ({}));
        Settings.set("desktop", "widgets", next);
    }
    function add(type: string, size: string): void { save(Widgets.add(items, type, size)); }
    function addAt(type: string, size: string, px: real, py: real): void {
        const next = Widgets.add(items, type, size);
        save(Widgets.moveTo(next, next[next.length - 1].uid, { x: px, y: py }, width, height));
    }
    function remove(uid: string): void { save(Widgets.remove(items, uid)); }
    function configure(uid: string, patch: var): void { save(Widgets.update(items, uid, patch)); }
    function resize(uid: string, size: string): void {
        const here = at[uid];
        // al crecer puede pisar a otro: se mueve al hueco más cercano
        save(Widgets.moveTo(Widgets.update(items, uid, { size: size }), uid, { x: here.x, y: here.y }, width, height));
    }
    function tidy(): void { save(items.map(o => Widgets.update([o], o.uid, { x: undefined, y: undefined })[0])); }

    // sombra del widget que se arrastra desde la galería (coordenadas del escritorio)
    property var ghost: null
    function showGhost(size: string, px: real, py: real): void {
        ghost = { x: px - Widgets.width(size) / 2, y: py - Widgets.height(size) / 2, w: Widgets.width(size), h: Widgets.height(size) };
    }
    Rectangle {
        visible: !!root.ghost
        x: root.ghost?.x ?? 0
        y: root.ghost?.y ?? 0
        width: root.ghost?.w ?? 0
        height: root.ghost?.h ?? 0
        radius: 22
        color: Qt.rgba(1, 1, 1, 0.25)
        border.width: 2
        border.color: Qt.rgba(1, 1, 1, 0.7)
    }

    Repeater {
        model: root.uids
        Item {
            id: slot
            required property string modelData
            readonly property var data_: root.item(modelData)
            readonly property var rect: root.at[modelData] ?? ({ x: 0, y: 0, w: 170, h: 166 })
            width: rect.w
            height: rect.h
            z: drag.active ? 1 : 0
            function place(): void {
                x = Qt.binding(() => rect.x);
                y = Qt.binding(() => rect.y);
            }
            Component.onCompleted: place()

            WidgetView {
                anchors.fill: parent
                type: slot.data_?.type ?? ""
                size: slot.data_?.size ?? "m"
                opts: slot.data_ ?? ({})
            }

            DragHandler {
                id: drag
                onActiveChanged: {
                    if (active) return;
                    const next = Widgets.moveTo(root.items, slot.modelData, { x: slot.x, y: slot.y }, root.width, root.height);
                    slot.place();
                    root.save(next);
                }
            }

            // solo el botón derecho: los demás clics llegan al widget
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.RightButton
                onClicked: e => {
                    const p = mapToItem(root, e.x, e.y);
                    root.menuRequested(slot.modelData, p.x, p.y);
                }
            }

            MouseArea {
                visible: Shell.widgetEdit
                x: -8
                y: -8
                width: 26
                height: 26
                cursorShape: Qt.PointingHandCursor
                onClicked: root.remove(slot.modelData)
                Rectangle { anchors.fill: parent; radius: 13; color: "#e8e8ea"; border.width: 1; border.color: Qt.rgba(0, 0, 0, 0.12) }
                Icon { anchors.centerIn: parent; text: "remove"; size: 18; color: "#1d1d1f" }
            }
        }
    }
}
