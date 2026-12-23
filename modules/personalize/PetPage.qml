import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components
import "../buddy/draw.js" as Draw

// Linh vật: bật/tắt, chọn nhân vật hiện trên desktop và cách đi dạo.
// Đọc/ghi qua BuddyState (cùng tệp buddy.json với modules/buddy), đổi là thấy ngay.
ColumnLayout {
    id: page
    spacing: 16

    readonly property int cols: width > 640 ? 3 : 2
    // hành vi riêng của từng nhân vật (khoá theo id trong draw.js)
    readonly property var about: ({
        mochi: I18n.t("A cheerful buddy that waves and plays."),
        may: I18n.t("Tells you the weather and changes with rain or sun."),
        dom: I18n.t("Burns brighter when the CPU is busy."),
        bit: I18n.t("Tells you about battery, notifications and updates."),
        muop: I18n.t("Watches the pointer and walks over to it."),
        nam: I18n.t("Reminds you to drink water and rest your eyes.")
    })

    Group {
        title: I18n.t("Desktop pet")
        OptionRow {
            title: I18n.t("Show the pet on the desktop")
            help: I18n.t("Drag it to move it; right-click for its menu.")
            Toggle { checked: BuddyState.enabled; onToggled: c => BuddyState.setEnabled(c) }
        }
        OptionRow {
            title: I18n.t("Walk around the screen edges")
            help: I18n.t("When off, it only walks side to side.")
            dim: !BuddyState.enabled
            Toggle { checked: BuddyState.roam; onToggled: c => BuddyState.setRoam(c) }
        }
    }

    Group {
        title: I18n.t("Character")
        help: I18n.t("Picking one also shows the pet.")
        boxed: false
        GridLayout {
            Layout.fillWidth: true
            columns: page.cols
            columnSpacing: 10
            rowSpacing: 10

            Repeater {
                model: Draw.characters
                delegate: ChoiceCard {
                    id: card
                    required property var modelData
                    Layout.preferredWidth: 1
                    title: modelData.name
                    help: page.about[modelData.id] ?? ""
                    selected: BuddyState.enabled && BuddyState.character === modelData.id
                    previewHeight: 100
                    onClicked: BuddyState.setCharacter(modelData.id)

                    Canvas {
                        id: art
                        readonly property int unit: 3
                        // chừa lề như trên desktop cho hiệu ứng quanh thân
                        readonly property int padX: 11
                        readonly property int padY: 10
                        property real t: 0
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: parent.height - height + 6
                        width: (18 + 2 * padX) * unit
                        height: (22 + padY) * unit
                        antialiasing: true
                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.reset();
                            ctx.scale(unit, unit);
                            ctx.translate(padX, padY);
                            Draw.paint(ctx, {
                                character: card.modelData.id, mood: "idle", t: t, air: false, step: 0,
                                squash: 0.5 + 0.5 * Math.sin(t * 3), blink: false, look: 0, gazeX: 0, gazeY: 0,
                                rightSide: true, load: 0.3, weather: -1, night: false, battery: -1,
                                charging: false, notifs: 0, updates: 0
                            });
                        }
                        // chỉ «thở» khi rê chuột qua, cho đỡ tốn
                        Timer {
                            interval: 33
                            repeat: true
                            running: card.scale > 1
                            onTriggered: { art.t += 0.033; art.requestPaint(); }
                        }
                    }
                }
            }
        }
    }
}
