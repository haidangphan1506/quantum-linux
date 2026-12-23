import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Wallpaper as in macOS System Settings: current wallpaper on top with its
// name, and below the collections (Quantum, your photos) in a grid and "Add Photo…".
ColumnLayout {
    id: page
    spacing: 16

    property var walls: []
    readonly property string current: Settings.appearance.wallpaper
    readonly property bool live: current === "quantum:live"
    readonly property var quantum: walls.filter(w => w.startsWith("/usr/share/backgrounds/"))
    readonly property var mine: walls.filter(w => !w.startsWith("/usr/share/backgrounds/"))

    Component.onCompleted: lister.running = true
    Process {
        id: lister
        command: ["sh", "-c", "for d in /usr/share/backgrounds/quantum \"$HOME/Imágenes/Fondos\" \"$HOME/Pictures/Wallpapers\" \"$HOME/Pictures\" \"$(dirname \"$1\")\"; do " +
                  "[ -d \"$d\" ] && find \"$d\" -maxdepth 1 -type f \\( " + Wallpaper.findExpr + " \\); done | sort -u",
                  "sh", Settings.appearance.wallpaper]
        stdout: StdioCollector { onStreamFinished: { page.walls = text.trim().split("\n").filter(s => s.length); Wallpaper.prepare(page.walls); } }
    }

    function thumb(path: string): string {
        const dir = path.substring(0, path.lastIndexOf("/"));
        const name = path.substring(path.lastIndexOf("/") + 1).replace(/\.[^.]+$/, "");
        return "file://" + dir + "/thumbs/" + name + ".jpg";
    }
    function nameOf(path: string): string {
        if (path === "quantum:live") return I18n.t("Quantum live wallpaper");
        return path.substring(path.lastIndexOf("/") + 1).replace(/\.[^.]+$/, "").replace(/[-_]+/g, " ");
    }
    // fixed grid (even with few photos, as in macOS)
    readonly property int cols: Math.max(3, Math.floor(page.width / 170))
    readonly property real tileW: (page.width - (cols - 1) * 10) / cols
    function setWallpaper(path: string): void { Settings.set("appearance", "wallpaper", path); }

    // --------------------------------------------------------- current wallpaper
    Group {
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 12
            Layout.bottomMargin: 12
            spacing: 16
            Rectangle {
                implicitWidth: 200; implicitHeight: 125
                radius: 8
                clip: true
                color: "#0B0820"
                LiveWallpaper { anchors.fill: parent; visible: page.live; running: page.live }
                Image {
                    anchors.fill: parent
                    visible: !page.live
                    source: page.live ? "" : (Wallpaper.isVideo(page.current) ? page.thumb(page.current) : "file://" + page.current)
                    sourceSize: Qt.size(400, 250)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                Txt { Layout.fillWidth: true; text: page.nameOf(page.current); font.weight: Font.Bold; font.pixelSize: Theme.textNormal + 2; elide: Text.ElideRight }
                Txt {
                    Layout.fillWidth: true
                    text: page.live ? I18n.t("Animated") : Wallpaper.isVideo(page.current) ? I18n.t("Video") : I18n.t("Picture")
                    color: Theme.fgMuted; font.pixelSize: Theme.textSmall
                }
                Txt {
                    Layout.fillWidth: true
                    text: Settings.appearance.dynamicColors ? I18n.t("The accent color comes from this wallpaper.") : ""
                    color: Theme.fgMuted; font.pixelSize: Theme.textSmall
                    visible: text !== ""
                }
                RowLayout {
                    Layout.topMargin: 6
                    spacing: 8
                    PillButton { text: I18n.t("Add Photo…"); icon: "add_photo_alternate"; implicitHeight: 28; onClicked: wallDialog.open() }
                    PillButton { text: I18n.t("Use its colors"); implicitHeight: 28; enabled_: !Settings.appearance.dynamicColors; onClicked: Settings.set("appearance", "dynamicColors", true) }
                }
            }
        }
    }

    FileDialog {
        id: wallDialog
        title: I18n.t("Choose wallpaper")
        nameFilters: [I18n.t("Images and videos (*.png *.jpg *.jpeg *.webp *.mp4 *.webm *.mkv *.mov)")]
        onAccepted: {
            page.setWallpaper(decodeURIComponent(selectedFile.toString().replace(/^file:\/\//, "")));
            lister.running = true;
        }
    }

    // Thumbnail of a wallpaper
    component Tile: Rectangle {
        id: tile
        required property string modelData
        readonly property bool on: modelData === page.current
        Layout.preferredWidth: page.tileW
        Layout.preferredHeight: width * 10 / 16
        radius: 7
        color: Theme.alpha(Theme.fg, 0.06)
        border.width: on ? 3 : 0
        border.color: Theme.primary
        clip: true
        Image {
            id: thImg
            anchors.fill: parent
            anchors.margins: tile.on ? 3 : 0
            source: page.thumb(tile.modelData)
            sourceSize: Qt.size(320, 200)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            onStatusChanged: if (status === Image.Error && !Wallpaper.isVideo(tile.modelData)) source = "file://" + tile.modelData
            Connections {
                target: Wallpaper
                function onThumbsReady(): void { thImg.source = ""; thImg.source = page.thumb(tile.modelData); }
            }
        }
        Rectangle {
            visible: Wallpaper.isVideo(tile.modelData)
            anchors.left: parent.left; anchors.bottom: parent.bottom; anchors.margins: 6
            width: 22; height: 22; radius: 11
            color: Qt.rgba(0, 0, 0, 0.55)
            Icon { anchors.centerIn: parent; text: "play_arrow"; size: 16; fill: 1; color: "white" }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: page.setWallpaper(tile.modelData)
        }
    }

    // --------------------------------------------------------- collections
    Group {
        title: "Quantum"
        boxed: false
        GridLayout {
            Layout.fillWidth: true
            columns: page.cols
            columnSpacing: 10
            rowSpacing: 10
            // Live background: the animated Quantum atom
            Rectangle {
                id: liveTile
                Layout.preferredWidth: page.tileW
                Layout.preferredHeight: width * 10 / 16
                radius: 7
                color: "#0B0820"
                border.width: page.live ? 3 : 0
                border.color: Theme.primary
                clip: true
                LiveWallpaper {
                    anchors.fill: parent
                    anchors.margins: page.live ? 3 : 0
                    running: liveArea.containsMouse
                }
                Rectangle {
                    anchors.left: parent.left; anchors.bottom: parent.bottom; anchors.margins: 6
                    width: liveT.implicitWidth + 12; height: 20; radius: 10
                    color: Qt.rgba(0, 0, 0, 0.55)
                    Txt { id: liveT; anchors.centerIn: parent; text: I18n.t("Animated"); font.pixelSize: Theme.textSmall - 1; color: "white" }
                }
                MouseArea { id: liveArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: page.setWallpaper("quantum:live") }
            }
            Repeater { model: page.quantum; delegate: Tile {} }
        }
    }

    Group {
        visible: page.mine.length > 0
        title: I18n.t("Your Photos")
        help: I18n.t("From Pictures and Pictures/Wallpapers. You can also use Super + W.")
        boxed: false
        GridLayout {
            Layout.fillWidth: true
            columns: page.cols
            columnSpacing: 10
            rowSpacing: 10
            Repeater { model: page.mine; delegate: Tile {} }
        }
    }
}
