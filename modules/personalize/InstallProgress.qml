import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// Tiến trình cài đặt kiểu «Cập nhật phần mềm»: một thanh cho mỗi gói, thanh tổng ở dưới.
// Dữ liệu: Updates.progress (scripts/install-progress.py ghi). Ẩn khi không đang cài.
Card {
    id: root

    readonly property var prog: Updates.progress
    readonly property int maxRows: 6

    property bool alwaysShow: false     // popup luôn hiện (kể cả lúc vừa xong)
    property bool canHide: false        // botón para esconder el popup (la instalación sigue)
    signal hideRequested
    visible: alwaysShow || Updates.installing
    implicitHeight: col.implicitHeight + 36
    radius: Theme.radius

    function tint(s: string): color {
        return s === "done" ? Theme.macGreen : (s === "installing" || s === "building") ? Theme.primary : Theme.fgMuted;
    }
    function glyph(s: string): string {
        return s === "done" ? "check_circle" : (s === "installing" || s === "building") ? "progress_activity"
             : s === "downloading" ? "downloading" : "schedule";
    }

    // ListModel cập nhật tại chỗ (không dựng lại dòng) để thanh và vòng quay không bị giật
    ListModel { id: rows }
    function sync(): void {
        const pk = root.prog.packages ?? [];
        const n = Math.min(pk.length, root.maxRows);
        for (let i = 0; i < n; i++) {
            const p = { name: pk[i].name, pct: pk[i].pct, state: pk[i].state };
            if (i < rows.count) rows.set(i, p); else rows.append(p);
        }
        while (rows.count > n) rows.remove(rows.count - 1);
    }
    Component.onCompleted: sync()
    Connections { target: Updates; function onProgressChanged(): void { root.sync(); } }

    Column {
        id: col
        x: 18; y: 18
        width: root.width - 36
        spacing: 10

        RowLayout {
            width: parent.width
            spacing: 8
            Icon { text: "deployed_code"; size: 20; color: Theme.primary }
            Txt {
                Layout.fillWidth: true
                text: I18n.t("Actualización de software")
                font.pixelSize: Theme.textLarge; font.weight: Font.DemiBold
                color: Theme.primary
            }
            Txt {
                text: root.prog.done + " / " + root.prog.total + " " + I18n.t("paquetes")
                font.pixelSize: Theme.textSmall; color: Theme.fgMuted
            }
            MouseArea {
                id: hideBtn
                visible: root.canHide
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.hideRequested()
                Rectangle { anchors.fill: parent; radius: 13; color: Theme.alpha(Theme.fg, hideBtn.containsMouse ? 0.2 : 0.08) }
                Icon { anchors.centerIn: parent; text: "remove"; size: 18 }
            }
        }
        Rectangle { width: parent.width; height: 1; color: Theme.alpha(Theme.fg, 0.1) }

        Repeater {
            model: rows
            RowLayout {
                id: line
                required property string name
                required property int pct
                required property string state
                width: col.width
                spacing: 12

                Txt {
                    Layout.preferredWidth: 150
                    text: line.name
                    font.pixelSize: Theme.textNormal
                }
                Rectangle {
                    Layout.fillWidth: true
                    height: 6; radius: 3
                    color: Theme.alpha(Theme.fg, 0.12)
                    Rectangle {
                        width: parent.width * Math.min(100, line.pct) / 100
                        height: parent.height; radius: 3
                        color: root.tint(line.state)
                        Behavior on width { NumberAnimation { duration: Theme.anim } }
                    }
                }
                Txt {
                    Layout.preferredWidth: 44
                    horizontalAlignment: Text.AlignRight
                    text: line.pct + "%"
                    font.pixelSize: Theme.textSmall; color: Theme.fgMuted
                }
                Icon {
                    Layout.preferredWidth: 18
                    text: root.glyph(line.state)
                    size: 18
                    color: root.tint(line.state)
                    RotationAnimation on rotation {
                        running: line.state === "installing" || line.state === "building"
                        from: 0; to: 360; duration: 1200; loops: Animation.Infinite
                    }
                }
            }
        }
        Txt {
            visible: (root.prog.packages ?? []).length > root.maxRows
            width: parent.width
            horizontalAlignment: Text.AlignRight
            text: I18n.t("Y") + " " + ((root.prog.packages ?? []).length - root.maxRows) + " " + I18n.t("más")
            font.pixelSize: Theme.textSmall; color: Theme.fgMuted
        }

        Rectangle { width: parent.width; height: 1; color: Theme.alpha(Theme.fg, 0.1) }
        RowLayout {
            width: parent.width
            Txt {
                Layout.fillWidth: true
                text: I18n.t("Progreso total")
                font.pixelSize: Theme.textSmall; color: Theme.fgMuted
            }
            Txt {
                text: root.prog.percent + "%"
                font.pixelSize: Theme.textLarge; font.weight: Font.DemiBold
                color: Theme.primary
            }
        }
        Rectangle {
            width: parent.width; height: 8; radius: 4
            color: Theme.alpha(Theme.fg, 0.12)
            Rectangle {
                width: parent.width * Math.min(100, root.prog.percent) / 100
                height: parent.height; radius: 4
                color: Theme.primary
                Behavior on width { NumberAnimation { duration: Theme.anim } }
            }
        }
        // Các bước đang chạy (đồng bộ DB, tải, cài, hook...) lấy từ log của install-progress.py
        Rectangle {
            width: parent.width
            height: 190
            radius: 8
            clip: true
            color: Theme.alpha(Theme.fg, 0.06)
            Txt {
                id: logText
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 10 }
                text: (root.prog.log ?? []).join("\n")
                font.family: "monospace"; font.pixelSize: Theme.textSmall
                color: Theme.fgMuted
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }
    }
}
