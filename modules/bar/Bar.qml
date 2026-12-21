import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// Barra superior: app activa | bandeja, estado, hora y apagado. Flotante (secciones
// sueltas) o pegada (franja completa), según Personalizar. Con el modo «una sola
// barra» no se muestra: todo va en la barra de tareas (Dock.qml).
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: bar

        required property ShellScreen modelData

        readonly property bool floating: Settings.layout.topBar.floating

        // «Ocultar barra y dock»: la ventana no se muestra (sin franja ni hover)
        visible: !Settings.layout.chromeHidden

        screen: modelData
        // en «una sola barra» el dock trae la bandeja y la hora; si el dock se mueve a otro borde, esta barra vuelve
        WlrLayershell.namespace: "quantum-bar"
        anchors { top: true; left: true; right: true }
        // pegada = barra de menús estilo macOS (MacBar.qml), fina
        implicitHeight: floating ? 54 : 30
        // ẩn → không giữ chỗ nữa; đổi giá trị thì cael_refit co/giãn cửa sổ (xem bên dưới)
        exclusiveZone: Settings.layout.chromeHidden ? 0 : implicitHeight
        color: "transparent"

        // Vùng làm việc đổi (ẩn/hiện, đổi kiểu bar): các cửa sổ đang full theo vùng cũ được co/giãn lại.
        // Chỉ màn hình chính gọi, như Dock.qml.
        property int lastZone: exclusiveZone
        onExclusiveZoneChanged: {
            if (modelData !== Quickshell.screens[0]) { lastZone = exclusiveZone; return; }
            refitTimer.delta = exclusiveZone - lastZone;
            lastZone = exclusiveZone;
            if (refitTimer.delta !== 0) refitTimer.restart();
        }
        Timer {
            id: refitTimer
            property int delta: 0
            interval: 350
            onTriggered: Quickshell.execDetached(["hyprctl", "eval", "cael_refit('top', " + delta + ")"])
        }

        // franja completa (modo pegada)
        Rectangle {
            anchors.fill: parent
            visible: !bar.floating
            // translúcida: Hyprland desenfoca lo de detrás (layer_rule blur en decorators.lua)
            color: Theme.alpha(Theme.surface, 0.85)
        }

        MacBar {
            anchors.fill: parent
            visible: !bar.floating
            window: bar
            compact: bar.width < 1300
        }

        component Section: Card {
            radius: height / 2
            color: bar.floating ? Theme.glassPanel : "transparent"
            glass: bar.floating
            border.width: bar.floating ? 1 : 0
            implicitHeight: 42
            implicitWidth: row.implicitWidth + 12
            default property alias content: row.data
            RowLayout {
                id: row
                anchors.centerIn: parent
                spacing: 4
            }
        }

        // Izquierda: la app activa (o el logo si no hay ninguna)
        Section {
            id: activeApp
            readonly property var win: Wm.active && !Wm.isMinimized(Wm.active) ? Wm.active : null
            visible: bar.floating && Settings.layout.topBar.showApp
            anchors.left: parent.left
            anchors.leftMargin: bar.floating ? 10 : 6
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: bar.floating ? 3 : 0
            // Franja completa = estilo barra de menús de macOS: el logo siempre en la esquina
            // (como la manzana) y a su lado el nombre de la app activa en negrita, sin icono.
            Item {
                implicitWidth: bar.floating ? 26 : 20
                implicitHeight: implicitWidth
                Layout.leftMargin: bar.floating ? 0 : 8
                Layout.rightMargin: bar.floating ? 0 : 8
                Image {
                    anchors.fill: parent
                    visible: !activeApp.win || !bar.floating
                    source: Quickshell.shellDir + "/assets/quantum-mark.svg"
                    sourceSize: Qt.size(52, 52)
                }
                AppIcon {
                    anchors.fill: parent
                    visible: !!activeApp.win && bar.floating
                    size: 22
                    name: activeApp.win ? Wm.iconFor(activeApp.win.appId, activeApp.win.title) : ""
                }
            }
            Txt {
                Layout.leftMargin: 4
                Layout.rightMargin: 6
                Layout.maximumWidth: bar.width * 0.3 - 40
                text: activeApp.win ? Wm.nameFor(activeApp.win.appId, activeApp.win.title) : "Quantum"
                font.weight: Font.Bold
                elide: Text.ElideRight
            }
        }

        // Derecha: bandeja, estado, hora, notificaciones y apagado
        Section {
            visible: bar.floating
            anchors.right: parent.right
            anchors.rightMargin: bar.floating ? 10 : 6
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: bar.floating ? 3 : 0
            SystemArea { window: bar; compact: bar.width < 1300 }
        }
    }
}
