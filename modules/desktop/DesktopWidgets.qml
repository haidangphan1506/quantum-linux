import QtQuick
import qs.services
import "../lock/cards"

// Widgets del escritorio (las tarjetas de la pantalla de bloqueo). Se arrastran con
// el ratón y recuerdan su sitio; los que no se han movido se apilan a la izquierda.
Item {
    id: root

    readonly property var list: Settings.desktop.widgets ?? []

    function defaultY(index: int): real {
        let y = 0;
        for (let i = 0; i < index; i++) y += (rep.itemAt(i)?.height ?? 0) + 12;
        return y + 16;
    }

    Repeater {
        id: rep
        model: root.list
        Loader {
            id: slot
            required property string modelData
            required property int index
            readonly property var saved: (Settings.desktop.widgetPos ?? {})[modelData]
            width: 320
            function place(): void {
                x = Qt.binding(() => saved ? Math.max(0, Math.min(saved[0], root.width - width)) : 16);
                y = Qt.binding(() => saved ? Math.max(0, Math.min(saved[1], root.height - height)) : root.defaultY(index));
            }
            Component.onCompleted: place()
            sourceComponent: ({ calendar: calendarC, weather: weatherC, media: mediaC, stats: statsC })[modelData] ?? null

            DragHandler {
                onActiveChanged: {
                    if (active) return;
                    const pos = Object.assign({}, Settings.desktop.widgetPos ?? {});
                    pos[slot.modelData] = [Math.round(slot.x), Math.round(slot.y)];
                    Settings.set("desktop", "widgetPos", pos);
                    slot.place();
                }
            }
        }
    }
    Component { id: calendarC; CalendarCard {} }
    Component { id: weatherC; WeatherCard {} }
    Component { id: mediaC; MediaCard {} }
    Component { id: statsC; StatsCard {} }
}
