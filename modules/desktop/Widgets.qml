import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services
import "../lock/cards"

// Widgets sobre el escritorio (arriba a la izquierda). Reutiliza las tarjetas de la
// pantalla de bloqueo; se eligen en Ajustes → Escritorio y Dock.
Scope {
    LazyLoader {
        active: (Settings.desktop.widgets ?? []).length > 0

        PanelWindow {
            screen: Quickshell.screens[0]
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.namespace: "quantum-widgets"
            exclusionMode: ExclusionMode.Normal
            anchors { top: true; left: true }
            margins { top: 16; left: 16 }
            implicitWidth: 320
            implicitHeight: Math.max(1, Math.min(col.implicitHeight, (screen?.height ?? 900) - 140))
            color: "transparent"

            Column {
                id: col
                width: parent.width
                spacing: 12
                Repeater {
                    model: Settings.desktop.widgets
                    Loader {
                        required property string modelData
                        width: col.width
                        sourceComponent: ({ calendar: calendarC, weather: weatherC, media: mediaC, stats: statsC })[modelData] ?? null
                    }
                }
            }
            Component { id: calendarC; CalendarCard {} }
            Component { id: weatherC; WeatherCard {} }
            Component { id: mediaC; MediaCard {} }
            Component { id: statsC; StatsCard {} }
        }
    }
}
