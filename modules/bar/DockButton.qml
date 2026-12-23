import QtQuick
import qs.services

// Square taskbar button (Start, Search and apps).
Rectangle {
    id: root

    property string tip: ""
    property bool active: false
    readonly property bool hovered: area.containsMouse
    readonly property alias pressed: area.pressed
    default property alias content: holder.data
    signal clicked
    signal rightClicked
    signal middleClicked
    // Drag to reorder or remove (only if draggable): dragMoved(dx, dy) while moving, dropped() on release
    property bool draggable: false
    property bool dragging: false
    // holding for this time (ms) lifts the icon without having to move it first
    property int holdDelay: 300
    signal dragMoved(real dx, real dy)
    signal dropped

    // flat: no background on hover or when active (the macOS dock only uses a dot)
    property bool flat: false
    // busy: the app is opening; the mouse pointer shows waiting
    property bool busy: false

    implicitWidth: Math.round(50 * Theme.dockScale)
    implicitHeight: Math.round(50 * Theme.dockScale)
    radius: Math.max(6, Theme.radiusSmall + 2)
    color: flat ? "transparent" : active ? Theme.alpha(Theme.fg, 0.12) : area.containsMouse ? Theme.alpha(Theme.fg, 0.07) : "transparent"
    Behavior on color { ColorAnimation { duration: Theme.animFast } }

    Item {
        id: holder
        anchors.fill: parent
        // al levantarlo (nhấn giữ / arrastrar) el icono vuelve a su tamaño: se ve que «se despegó»
        scale: root.dragging ? 1 : area.pressed ? 0.86 : 1
        Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutBack } }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: root.busy ? Qt.BusyCursor : Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        // Measured in window (scene) coordinates, not local: the dragged button moves
        // with a Translate, and in local coordinates the displacement "cancels" itself
        // (the icon jittered back and forth while being dragged).
        property real startX: 0
        property real startY: 0
        // there was a drag during this press: the click arriving after release does not count
        property bool moved: false
        preventStealing: true
        onPressed: e => {
            const p = area.mapToItem(null, e.x, e.y);
            startX = p.x; startY = p.y;
            moved = false;
            if (root.draggable && e.button === Qt.LeftButton) holdTimer.restart();
        }
        // nhấn giữ: el icono se levanta y ya sigue al mouse (para reordenar o sacarlo del dock)
        Timer {
            id: holdTimer
            interval: root.holdDelay
            onTriggered: if (area.pressed && !root.dragging) {
                root.dragging = true;
                area.moved = true;
                root.dragMoved(0, 0);
            }
        }
        onPositionChanged: e => {
            if (!root.draggable || !(e.buttons & Qt.LeftButton)) return;
            const p = area.mapToItem(null, e.x, e.y);
            const dx = p.x - startX;
            const dy = p.y - startY;
            if (!root.dragging && (Math.abs(dx) > 8 || Math.abs(dy) > 8)) { holdTimer.stop(); root.dragging = true; moved = true; }
            if (root.dragging) root.dragMoved(dx, dy);
        }
        onReleased: e => {
            holdTimer.stop();
            if (root.dragging) { root.dragging = false; root.dropped(); }
        }
        onCanceled: {
            holdTimer.stop();
            if (root.dragging) { root.dragging = false; root.dropped(); }
        }
        onClicked: e => {
            if (root.dragging || moved) return;
            if (e.button === Qt.RightButton) root.rightClicked();
            else if (e.button === Qt.MiddleButton) root.middleClicked();
            else root.clicked();
        }
    }
}
