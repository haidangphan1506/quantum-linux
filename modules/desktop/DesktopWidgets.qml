import QtQuick
import qs.services
import qs.components
import "../lock/cards"

// Widgets del escritorio (calendario, clima y batería como macOS; música y sistema, las de bloqueo). Se arrastran
// con el ratón y recuerdan su sitio; los que no se han movido se apilan a la izquierda.
// En modo edición (Shell.widgetEdit) cada uno lleva un «−» para quitarlo.
Item {
    id: root

    readonly property var list: Settings.desktop.widgets ?? []

    function setEnabled(id: string, on: bool): void {
        const next = Array.from(Settings.desktop.widgets ?? []).filter(x => x !== id);
        if (on) {
            next.push(id);
        } else {
            const pos = Object.assign({}, Settings.desktop.widgetPos ?? {});
            delete pos[id];
            Settings.set("desktop", "widgetPos", pos);
        }
        Settings.set("desktop", "widgets", next);
    }

    // tamaños como macOS: el clima es pequeño (cuadrado), los demás medianos
    function widthOf(id: string): int { return id === "weather" ? 170 : 352; }

    // sitio de un widget sin mover: en filas de una mediana + una pequeña
    function defaultPos(index: int): point {
        let x = 16, y = 16, rowH = 0;
        for (let i = 0; i <= index; i++) {
            const w = widthOf(root.list[i]), h = rep.itemAt(i)?.height ?? 0;
            if (x > 16 && x + w > 16 + 534) { x = 16; y += rowH + 12; rowH = 0; }
            if (i < index) { x += w + 12; rowH = Math.max(rowH, h); }
        }
        return Qt.point(x, y);
    }

    Repeater {
        id: rep
        model: root.list
        Loader {
            id: slot
            required property string modelData
            required property int index
            readonly property var saved: (Settings.desktop.widgetPos ?? {})[modelData]
            width: root.widthOf(modelData)
            function place(): void {
                x = Qt.binding(() => Math.max(0, Math.min(saved ? saved[0] : root.defaultPos(index).x, root.width - width)));
                y = Qt.binding(() => Math.max(0, Math.min(saved ? saved[1] : root.defaultPos(index).y, root.height - height)));
            }
            Component.onCompleted: place()
            sourceComponent: ({ calendar: calendarC, weather: weatherC, battery: batteryC, media: mediaC, stats: statsC })[modelData] ?? null

            DragHandler {
                onActiveChanged: {
                    if (active) return;
                    const pos = Object.assign({}, Settings.desktop.widgetPos ?? {});
                    pos[slot.modelData] = [Math.round(slot.x), Math.round(slot.y)];
                    Settings.set("desktop", "widgetPos", pos);
                    slot.place();
                }
            }

            MouseArea {
                visible: Shell.widgetEdit
                z: 10
                x: -8
                y: -8
                width: 26
                height: 26
                cursorShape: Qt.PointingHandCursor
                onClicked: root.setEnabled(slot.modelData, false)
                Rectangle { anchors.fill: parent; radius: 13; color: "#e8e8ea"; border.width: 1; border.color: Qt.rgba(0, 0, 0, 0.12) }
                Icon { anchors.centerIn: parent; text: "remove"; size: 18; color: "#1d1d1f" }
            }
        }
    }
    Component { id: calendarC; CalendarWidget {} }
    Component { id: weatherC; WeatherWidget {} }
    Component { id: batteryC; BatteryCard {} }
    Component { id: mediaC; MediaCard {} }
    Component { id: statsC; StatsCard {} }
}
