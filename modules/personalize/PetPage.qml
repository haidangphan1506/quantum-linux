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
        mochi: I18n.t("Un compañero alegre que saluda y juega."),
        may: I18n.t("Te cuenta el tiempo y cambia con la lluvia o el sol."),
        dom: I18n.t("Arde más cuando la CPU está ocupada."),
        bit: I18n.t("Avisa de la batería, notificaciones y actualizaciones."),
        muop: I18n.t("Sigue al puntero con la mirada y se acerca."),
        nam: I18n.t("Te recuerda beber agua y descansar la vista.")
    })

    Group {
        title: I18n.t("Mascota")
        OptionRow {
            title: I18n.t("Mostrar la mascota en el escritorio")
            help: I18n.t("Arrástrala para moverla; clic derecho para su menú.")
            Toggle { checked: BuddyState.enabled; onToggled: c => BuddyState.setEnabled(c) }
        }
        OptionRow {
            title: I18n.t("Pasear por los bordes de la pantalla")
            help: I18n.t("Si está apagado, solo camina de lado a lado.")
            dim: !BuddyState.enabled
            Toggle { checked: BuddyState.roam; onToggled: c => BuddyState.setRoam(c) }
        }
    }

    Group {
        title: I18n.t("Personaje")
        help: I18n.t("Al elegir uno se muestra la mascota.")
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
