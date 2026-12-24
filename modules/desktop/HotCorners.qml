import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// Esquinas activas (como macOS): llevar el puntero a una esquina ejecuta la acción
// elegida en Escritorio y Dock. Solo existe una ventana por esquina configurada.
Scope {
    id: root

    function run(action: string): void {
        if (action === "overview") Shell.overviewRequest("open");
        else if (action === "launchpad") Shell.launchpadRequest("open");
        else if (action === "notifications") Shell.toggleNotifCenter();
        else if (action === "lock") Shell.lock();
        else if (action === "screensaver") Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "screensaver", "start"]);
        else if (action === "screenoff") offDelay.restart();
    }
    // margen para que el propio movimiento del ratón no vuelva a encender la pantalla
    Timer { id: offDelay; interval: 900; onTriggered: Shell.screenPower(false) }

    readonly property var spots: {
        const out = [];
        for (const scr of Quickshell.screens)
            for (const k of ["topLeft", "topRight", "bottomLeft", "bottomRight"])
                if (Settings.corners[k]) out.push({ screen: scr, corner: k, action: Settings.corners[k] });
        return out;
    }

    Variants {
        model: root.spots

        PanelWindow {
            id: win
            required property var modelData
            screen: modelData.screen
            visible: !Shell.locked && !(Wm.active?.fullscreen ?? false)
            color: "transparent"
            implicitWidth: 3
            implicitHeight: 3
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quantum-corner"
            exclusionMode: ExclusionMode.Ignore
            anchors {
                top: win.modelData.corner.startsWith("top")
                bottom: win.modelData.corner.startsWith("bottom")
                left: win.modelData.corner.endsWith("Left")
                right: win.modelData.corner.endsWith("Right")
            }
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                // una pequeña espera evita dispararla al pasar de largo
                onEntered: dwell.restart()
                onExited: dwell.stop()
                Timer { id: dwell; interval: 180; onTriggered: root.run(win.modelData.action) }
            }
        }
    }
}
