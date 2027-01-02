import QtQuick
import qs.services
import qs.components
import "widgets.js" as Widgets

// Galería «Editar widgets» (como macOS): buscar, elegir tamaño viendo cómo queda y añadir con un
// clic o arrastrando al escritorio. Mientras está abierta, cada widget muestra su «−».
Card {
    id: gallery

    property var host                   // DesktopWidgets
    property string category: ""        // "" = todos
    signal closed()

    readonly property var matches: {
        const q = search.text.trim().toLowerCase();
        return Widgets.all.filter(w => !q || I18n.t(w.t).toLowerCase().includes(q));
    }
    // con una categoría: todos sus tamaños; sin ella: uno de cada
    readonly property var previews: {
        const out = [];
        for (const w of matches) {
            if (category && !search.text && w.id !== category) continue;
            for (const s of (category && !search.text ? w.sizes : [w.size]))
                out.push({ type: w.id, size: s, t: w.t });
        }
        return out;
    }

    onVisibleChanged: if (!visible) { search.text = ""; category = ""; }

    width: 760
    height: 400
    radius: 28
    color: Theme.alpha(Theme.surface, Theme.frosted ? 0.62 : 0.97)

    MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton }

    Column {
        id: sidebar
        x: 14
        y: 14
        width: 190
        spacing: 2
        Rectangle {
            width: parent.width
            height: 30
            radius: 8
            color: Theme.alpha(Theme.fg, 0.08)
            Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; text: "search"; size: 16; color: Theme.fgMuted }
            TextInput {
                id: search
                anchors { fill: parent; leftMargin: 30; rightMargin: 8 }
                verticalAlignment: TextInput.AlignVCenter
                clip: true
                selectByMouse: true
                color: Theme.fg
                font.family: Theme.font
                font.pixelSize: Theme.textNormal
                Keys.onEscapePressed: gallery.closed()
                Txt { anchors.verticalCenter: parent.verticalCenter; visible: !search.text; text: I18n.t("Buscar widgets"); color: Theme.fgMuted }
            }
        }
        Item { width: 1; height: 6 }
        Repeater {
            model: [{ id: "", icon: "widgets", t: "Todos los widgets" }].concat(gallery.matches)
            MouseArea {
                id: row
                required property var modelData
                readonly property bool on: !search.text && gallery.category === modelData.id
                width: sidebar.width
                height: 32
                cursorShape: Qt.PointingHandCursor
                onClicked: { search.text = ""; gallery.category = modelData.id; }
                Rectangle { anchors.fill: parent; radius: 8; color: row.on ? Theme.macBlue : "transparent" }
                Icon { x: 8; anchors.verticalCenter: parent.verticalCenter; text: row.modelData.icon; size: 18; color: row.on ? "white" : Theme.fg }
                Txt {
                    x: 34
                    width: parent.width - 40
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t(row.modelData.t)
                    color: row.on ? "white" : Theme.fg
                }
            }
        }
    }

    Flickable {
        anchors { left: sidebar.right; right: parent.right; top: parent.top; bottom: footer.top; leftMargin: 14; rightMargin: 14; topMargin: 14; bottomMargin: 8 }
        clip: true
        contentHeight: flow.implicitHeight
        // el arrastre es para llevar un widget al escritorio, no para desplazar
        interactive: false
        id: scroller
        WheelHandler {
            onWheel: e => scroller.contentY = Math.max(0, Math.min(scroller.contentHeight - scroller.height, scroller.contentY - e.angleDelta.y / 2))
        }
        Flow {
            id: flow
            width: parent.width
            spacing: 14
            Repeater {
                model: gallery.visible ? gallery.previews : []
                onModelChanged: scroller.contentY = 0
                Column {
                    id: preview
                    required property var modelData
                    readonly property real zoom: 0.72
                    width: Widgets.width(modelData.size) * zoom
                    spacing: 4
                    Item {
                        width: parent.width
                        height: Widgets.height(preview.modelData.size) * preview.zoom
                        WidgetView {
                            type: preview.modelData.type
                            size: preview.modelData.size
                            width: Widgets.width(size)
                            height: Widgets.height(size)
                            scale: preview.zoom
                            transformOrigin: Item.TopLeft
                        }
                        // tapa el widget: en la galería sus botones no hacen nada
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            preventStealing: true
                            cursorShape: Qt.PointingHandCursor
                            property point start
                            property bool dragged: false
                            onPressed: e => { start = Qt.point(e.x, e.y); dragged = false; }
                            onPositionChanged: e => {
                                if (!pressed) return;
                                if (!dragged && Math.abs(e.x - start.x) < 8 && Math.abs(e.y - start.y) < 8) return;
                                dragged = true;
                                const p = mapToItem(gallery.host, e.x, e.y);
                                gallery.host.showGhost(preview.modelData.size, p.x, p.y);
                            }
                            onReleased: e => {
                                const type = preview.modelData.type, size = preview.modelData.size;
                                if (!dragged) { gallery.host.add(type, size); return; }
                                const ghost = gallery.host.ghost;
                                gallery.host.ghost = null;
                                // soltado otra vez sobre la galería: cancelar
                                if (!gallery.contains(mapToItem(gallery, e.x, e.y)))
                                    gallery.host.addAt(type, size, ghost.x, ghost.y);
                            }
                            onCanceled: gallery.host.ghost = null
                        }
                        Rectangle {
                            x: -4
                            y: -4
                            width: 22
                            height: 22
                            radius: 11
                            color: Theme.macGreen
                            Icon { anchors.centerIn: parent; text: "add"; size: 16; color: "white" }
                        }
                    }
                    Txt {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: I18n.t(preview.modelData.t) + " · " + I18n.t(Widgets.sizeNames[preview.modelData.size])
                        font.pixelSize: Theme.textSmall
                    }
                }
            }
        }
        Txt { visible: gallery.previews.length === 0; text: I18n.t("Sin resultados"); color: Theme.fgMuted }
    }

    Item {
        id: footer
        anchors { left: sidebar.right; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 12 }
        height: 30
        Txt {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 100
            text: I18n.t("Haz clic o arrastra un widget al escritorio")
            font.pixelSize: Theme.textSmall
            color: Theme.fgMuted
        }
        MouseArea {
            anchors.right: parent.right
            width: done.implicitWidth + 28
            height: 30
            cursorShape: Qt.PointingHandCursor
            onClicked: gallery.closed()
            Rectangle { anchors.fill: parent; radius: 15; color: Theme.macBlue }
            Txt { id: done; anchors.centerIn: parent; text: I18n.t("Listo"); color: "white"; font.weight: Font.DemiBold }
        }
    }
}
