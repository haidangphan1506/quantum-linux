import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.components

// Menú del botón verde (como macOS): pantalla completa o media pantalla. Cuándo se abre y se cierra
// lo decide config/hypr/hyprlands/zoommenu.lua, que sigue al puntero; aquí solo se dibuja.
Scope {
    id: root

    property string address: ""          // ventana a la que afecta; "" = cerrado
    property string monitor: ""
    property int atX: 0
    property int atY: 0

    IpcHandler {
        target: "windowmenu"
        function open(monitor: string, x: int, y: int, address: string): void {
            if (!/^0x[0-9a-f]+$/.test(address)) return;
            root.monitor = monitor;
            root.atX = x;
            root.atY = y;
            root.address = address;
        }
        function close(): void { root.address = ""; }
    }

    function run(action: string): void {
        Hypr.lua("cael_zoom_action('" + action + "', '" + address + "')");
        address = "";
    }

    LazyLoader {
        active: root.address !== ""

        PanelWindow {
            screen: Quickshell.screens.find(s => s.name === root.monitor) ?? Quickshell.screens[0]
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quantum-windowmenu"
            exclusionMode: ExclusionMode.Ignore
            anchors { top: true; left: true }
            margins { left: root.atX; top: root.atY }
            // mismo tamaño que MENU_W / MENU_H en zoommenu.lua
            implicitWidth: 280
            implicitHeight: 100
            color: "transparent"

            Rectangle {
                anchors.fill: parent
                radius: 10
                color: Theme.alpha(Theme.surface, 0.97)
                border.width: 1
                border.color: Theme.glassBorder

                Column {
                    anchors { fill: parent; margins: 5 }
                    Repeater {
                        model: [
                            { a: "full", t: I18n.t("Entrar en pantalla completa"), x: 0, w: 1 },
                            { a: "left", t: I18n.t("Ventana a la izquierda de la pantalla"), x: 0, w: 0.5 },
                            { a: "right", t: I18n.t("Ventana a la derecha de la pantalla"), x: 0.5, w: 0.5 }
                        ]
                        Rectangle {
                            id: item
                            required property var modelData
                            readonly property color ink: over.containsMouse ? "white" : Theme.fg
                            width: parent.width
                            height: 30
                            radius: 6
                            color: over.containsMouse ? Theme.macBlue : "transparent"
                            // pantalla en miniatura con la parte que ocupará la ventana
                            Rectangle {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: 20
                                height: 14
                                radius: 2
                                color: "transparent"
                                border.width: 1.5
                                border.color: item.ink
                                Rectangle {
                                    x: 3 + item.modelData.x * 14
                                    y: 3
                                    width: item.modelData.w * 14
                                    height: 8
                                    color: item.ink
                                }
                            }
                            Txt {
                                x: 36
                                width: parent.width - 42
                                anchors.verticalCenter: parent.verticalCenter
                                text: item.modelData.t
                                color: item.ink
                            }
                            MouseArea {
                                id: over
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: root.run(item.modelData.a)
                            }
                        }
                    }
                }
            }
        }
    }
}
