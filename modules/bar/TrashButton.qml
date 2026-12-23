import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// macOS-style trash: full icon if there is something in the trash. Click: open it.
DockButton {
    id: root

    tip: I18n.t("Trash")
    // ~/.local/share/Trash/files (or XDG_DATA_HOME); checked every 5 s (just an ls | head -1)
    property bool full: false

    onClicked: Quickshell.execDetached(["gio", "open", "trash:///"])

    Process {
        id: check
        running: true
        command: ["sh", "-c", "ls -A \"${XDG_DATA_HOME:-$HOME/.local/share}/Trash/files\" 2>/dev/null | head -1"]
        stdout: StdioCollector {
            onStreamFinished: root.full = text.trim() !== ""
        }
    }
    Timer {
        interval: 5000
        running: true
        repeat: true
        onTriggered: check.running = true
    }

    AppIcon {
        anchors.centerIn: parent
        name: root.full ? "user-trash-full" : "user-trash"
        fallback: "user-trash"
        glyph: "delete"
        size: Math.round(38 * Theme.dockScale)
    }
}
