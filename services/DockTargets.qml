pragma Singleton

import QtQuick
import Quickshell

// Where each dock icon is on screen, for the genie effect (modules/effects/GenieFx.qml):
// as in macOS, the window flies to its icon (open/close) or to the end of the dock (minimize/restore).
// Only the main screen's dock registers.
Singleton {
    id: root

    property var dock: null           // dock PanelWindow (Dock.qml)
    property var taskbar: null        // app row (Taskbar.qml)
    property var buttons: ({})        // group id (.desktop id) -> DockButton

    function register(id: string, item: var): void {
        if (id) root.buttons[id] = item;
    }
    function unregister(id: string, item: var): void {
        if (id && root.buttons[id] === item) delete root.buttons[id];
    }

    // Center of the app icon in screen coordinates, or null if not in the dock
    function appPoint(id: string): var {
        const b = root.buttons[id];
        if (!b || !root.dock) return null;
        return root.dock.screenPoint(b, b.width / 2, b.height / 2);
    }

    // Right after the last icon: minimized windows appear there
    function endPoint(): var {
        const t = root.taskbar;
        if (!t || !root.dock) return null;
        return root.dock.vertical ? root.dock.screenPoint(t, t.width / 2, t.height + 25)
                                  : root.dock.screenPoint(t, t.width + 25, t.height / 2);
    }
}
