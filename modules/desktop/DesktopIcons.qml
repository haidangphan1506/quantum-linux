import QtQuick
import QtCore as Core
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// Iconos de la carpeta Escritorio (como el Finder): columnas desde arriba a la derecha.
// Clic elige, doble clic abre, clic derecho: abrir / mover a la papelera / abrir la carpeta.
Scope {
    id: root

    LazyLoader {
        active: Settings.desktop.icons

        PanelWindow {
            id: win

            screen: Quickshell.screens[0]
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.namespace: "quantum-desktop"
            exclusionMode: ExclusionMode.Normal
            anchors { top: true; bottom: true; left: true; right: true }
            color: "transparent"
            // solo los iconos (y el menú) reciben el ratón; el resto pasa al fondo
            mask: Region { item: menu.visible ? everything : area }

            readonly property int cellW: 96
            readonly property int cellH: 104
            readonly property int rows: Math.max(1, Math.floor((height - 24) / cellH))
            readonly property int cols: Math.ceil(files.count / rows)
            property string selected: ""

            function open(path: string): void {
                Quickshell.execDetached(path.endsWith(".desktop") ? ["gio", "launch", path] : ["xdg-open", path]);
            }

            FolderListModel {
                id: files
                folder: Core.StandardPaths.writableLocation(Core.StandardPaths.DesktopLocation)
                showDirs: true
                showDirsFirst: true
                showHidden: false
                showDotAndDotDot: false
            }

            Item { id: everything; anchors.fill: parent }
            MouseArea {
                anchors.fill: parent
                enabled: menu.visible
                onClicked: menu.visible = false
            }

            Item {
                id: area
                width: win.cols * win.cellW
                height: Math.min(files.count, win.rows) * win.cellH
                anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 12 }

                Repeater {
                    model: files
                    Item {
                        id: cell
                        required property int index
                        required property string fileName
                        required property string filePath
                        required property bool fileIsDir
                        readonly property bool image: /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(fileName)
                        x: area.width - (Math.floor(index / win.rows) + 1) * win.cellW
                        y: (index % win.rows) * win.cellH
                        width: win.cellW
                        height: win.cellH

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 3
                            radius: 8
                            color: win.selected === cell.filePath ? Qt.rgba(1, 1, 1, 0.18) : "transparent"
                        }
                        Image {
                            visible: cell.image
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 10
                            width: 56; height: 56
                            source: cell.image ? "file://" + encodeURI(cell.filePath).replace(/#/g, "%23").replace(/\?/g, "%3F") : ""
                            sourceSize: Qt.size(112, 112)
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                        }
                        Icon {
                            visible: !cell.image
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 10
                            text: cell.fileIsDir ? "folder" : cell.fileName.endsWith(".desktop") ? "rocket_launch" : "draft"
                            size: 52
                            fill: 1
                            color: cell.fileIsDir ? "#5AC8FA" : "#f5f5f7"
                        }
                        Txt {
                            anchors { left: parent.left; right: parent.right; margins: 4 }
                            y: 70
                            text: cell.fileName.replace(/\.desktop$/, "")
                            font.pixelSize: Theme.textSmall
                            color: "white"
                            style: Text.Raised
                            styleColor: Qt.rgba(0, 0, 0, 0.7)
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: e => {
                                win.selected = cell.filePath;
                                if (e.button !== Qt.RightButton) { menu.visible = false; return; }
                                const p = mapToItem(everything, e.x, e.y);
                                menu.x = Math.min(p.x, everything.width - menu.width - 4);
                                menu.y = Math.min(p.y, everything.height - menu.height - 4);
                                menu.visible = true;
                            }
                            onDoubleClicked: e => { if (e.button === Qt.LeftButton) win.open(cell.filePath); }
                        }
                    }
                }
            }

            Rectangle {
                id: menu
                visible: false
                width: 210
                height: menuCol.implicitHeight + 12
                radius: 10
                color: Theme.glassPanel
                border.width: 1
                border.color: Theme.glassBorder
                Column {
                    id: menuCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
                    Repeater {
                        model: [
                            { t: I18n.t("Abrir"), run: p => win.open(p) },
                            { t: I18n.t("Mover a la papelera"), run: p => Quickshell.execDetached(["gio", "trash", "--", p]) },
                            { t: I18n.t("Abrir la carpeta Escritorio"), run: p => Quickshell.execDetached(["xdg-open", p.slice(0, p.lastIndexOf("/"))]) },
                        ]
                        Rectangle {
                            id: item
                            required property var modelData
                            width: menuCol.width
                            height: 28
                            radius: 6
                            color: over.containsMouse ? Theme.accent : "transparent"
                            Txt { x: 8; anchors.verticalCenter: parent.verticalCenter; text: item.modelData.t; color: over.containsMouse ? "white" : Theme.fg }
                            MouseArea {
                                id: over
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: { menu.visible = false; item.modelData.run(win.selected); }
                            }
                        }
                    }
                }
            }
        }
    }
}
