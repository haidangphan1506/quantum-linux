pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Trạng thái linh vật desktop (lưu ở ~/.config/quantum/buddy.json): dùng chung cho
// modules/buddy (linh vật) và trang Linh vật trong Ajustes del Sistema.
Singleton {
    id: root

    readonly property var characters: ["mochi", "may", "dom", "bit", "muop", "nam"]
    property bool loaded: false
    readonly property bool enabled: state.enabled
    readonly property string character: state.character
    readonly property bool roam: state.roam
    readonly property real x: state.x
    readonly property real y: state.y

    function setCharacter(id: string): void {
        if (!characters.includes(id))
            return;
        state.character = id;
        state.enabled = true;
        file.writeAdapter();
    }

    function setEnabled(on: bool): void {
        state.enabled = on;
        file.writeAdapter();
    }

    function setRoam(on: bool): void {
        state.roam = on;
        file.writeAdapter();
    }

    // vị trí theo tỉ lệ màn hình (0..1)
    function setPlace(x: real, y: real): void {
        state.x = x;
        state.y = y;
        file.writeAdapter();
    }

    FileView {
        id: file
        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/quantum/buddy.json"
        printErrors: false
        onLoaded: root.loaded = true
        onLoadFailed: error => { if (error === FileViewError.FileNotFound) root.loaded = true; }

        JsonAdapter {
            id: state
            property bool enabled: true
            property real x: 0.9
            property real y: 1.0
            property string character: "mochi"
            property bool roam: true
        }
    }
}
