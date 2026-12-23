import QtQuick
import Quickshell
import qs.services

// Positioned dock (Personalize). When changing edges at runtime, the dock layout is not
// recalculated properly (it stayed a vertical bar on the bottom edge), so the dock is recreated.
Scope {
    id: host

    property bool live: true
    // any edge change recreates the dock
    readonly property string pos: Settings.dock.position
    onPosChanged: { host.live = false; recreate.restart(); }

    Timer {
        id: recreate
        interval: 30
        onTriggered: host.live = true
    }

    LazyLoader {
        active: host.live
        Dock {}
    }
}
