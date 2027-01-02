import QtQuick
import "../lock/cards"

// El contenido de un widget según su tipo (lo usan el escritorio y la galería).
Loader {
    id: view
    property string type
    property string size: "m"
    property var opts: ({})
    sourceComponent: ({ calendar: calendarC, weather: weatherC, battery: batteryC, media: mediaC, stats: statsC })[type] ?? null

    Component { id: calendarC; CalendarWidget { size: view.size; opts: view.opts } }
    Component { id: weatherC; WeatherWidget { size: view.size; opts: view.opts } }
    Component { id: batteryC; BatteryCard { size: view.size } }
    Component { id: mediaC; MediaCard {} }
    Component { id: statsC; StatsCard {} }
}
