import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Downloads next to the trash (like macOS): a stack with the downloads folder
// (XDG_DOWNLOAD_DIR; if not configured, ~/Downloads). Click = fan with the latest downloads.
// Removing it (drag out or menu) turns the option off in Personalize.
StackButton {
    id: root

    label: I18n.t("Downloads")
    onRemoveRequested: Settings.set("dock", "showDownloads", false)

    Process {
        running: true
        command: ["xdg-user-dir", "DOWNLOAD"]
        stdout: StdioCollector {
            onStreamFinished: {
                const home = Quickshell.env("HOME");
                const d = text.trim();
                root.path = d && d !== home ? d : home + "/Downloads";
            }
        }
    }
}
