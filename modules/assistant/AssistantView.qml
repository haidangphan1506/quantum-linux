import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// Nội dung khung trợ lý: trạng thái + sóng âm, phụ đề hội thoại, lỗi kèm cách xử lý, ô gõ chữ.
Card {
    id: root

    property real maxHeight: 540
    // người dùng còn đang dùng khung: đừng tự ẩn
    readonly property bool inUse: hover.hovered || input.text !== "" || input.preeditText !== ""

    implicitHeight: Math.min(maxHeight, body.implicitHeight + 28)
    height: implicitHeight
    color: Theme.popover
    Behavior on implicitHeight { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

    HoverHandler { id: hover }

    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 2
            Txt {
                Layout.fillWidth: true
                Layout.leftMargin: 4
                text: Assistant.label
                font.weight: Font.DemiBold
            }
            Txt {
                text: Settings.assistant.model === "haiku" ? "Haiku" : "Sonnet"
                color: modelArea.containsMouse ? Theme.fg : Theme.fgMuted
                font.pixelSize: Theme.textSmall
                Layout.rightMargin: 6
                MouseArea {
                    id: modelArea
                    anchors.fill: parent
                    anchors.margins: -8
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Assistant.setOption("model", Settings.assistant.model === "haiku" ? "sonnet" : "haiku")
                }
                HoverTip { target: parent; hovered: modelArea.containsMouse; text: I18n.t("Cambiar modelo (empieza una conversación nueva)") }
            }
            IconButton {
                icon: Settings.assistant.wake ? "hearing" : "hearing_disabled"
                iconSize: 18
                iconColor: Settings.assistant.wake ? Theme.macOrange : Theme.fg
                implicitWidth: 32; implicitHeight: 32
                tooltip: Settings.assistant.wake ? I18n.t("Dejar de esperar «Trợ lý ơi»") : I18n.t("Despertar al decir «Trợ lý ơi» (el micrófono queda abierto)")
                onClicked: Assistant.setWake(!Settings.assistant.wake)
            }
            IconButton {
                icon: Settings.assistant.voice ? "volume_up" : "volume_off"
                iconSize: 18
                implicitWidth: 32; implicitHeight: 32
                tooltip: Settings.assistant.voice ? I18n.t("Silenciar la voz") : I18n.t("Leer las respuestas en voz alta")
                onClicked: {
                    if (Assistant.state === "speaking")
                        Assistant.stop();
                    Assistant.setOption("voice", !Settings.assistant.voice);
                }
            }
            IconButton {
                icon: "add_comment"
                iconSize: 18
                implicitWidth: 32; implicitHeight: 32
                tooltip: I18n.t("Conversación nueva")
                onClicked: Assistant.reset()
            }
            IconButton {
                icon: "close"
                iconSize: 18
                implicitWidth: 32; implicitHeight: 32
                tooltip: I18n.t("Cerrar")
                onClicked: Assistant.close()
            }
        }

        // phụ đề hội thoại
        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: Math.min(contentHeight, 340)
            visible: count > 0
            clip: true
            spacing: 8
            boundsBehavior: Flickable.StopAtBounds
            model: Assistant.messages

            // bám đáy khi có chữ mới, trừ khi đang cuộn lên đọc lại
            property bool follow: true
            onMovementEnded: follow = atYEnd
            onContentHeightChanged: if (follow) Qt.callLater(positionViewAtEnd)
            onHeightChanged: if (follow) Qt.callLater(positionViewAtEnd)
            onCountChanged: { follow = true; Qt.callLater(positionViewAtEnd); }

            delegate: Item {
                id: row
                required property bool mine
                required property string body
                readonly property string shown: body.replace(/^```.*\n?/gm, "").trim()    // bỏ hàng rào khối mã
                width: ListView.view.width
                height: bubble.height

                Rectangle {
                    id: bubble
                    anchors.right: row.mine ? parent.right : undefined
                    width: Math.min(measure.implicitWidth + 26, row.width * 0.88)
                    height: txt.implicitHeight + 16
                    radius: 14
                    color: row.mine ? Theme.primary : Theme.popoverCard

                    // bề rộng tự nhiên của chữ, để bong bóng ngắn không chiếm cả hàng
                    Text { id: measure; visible: false; text: row.shown; font: txt.font; textFormat: Text.PlainText }
                    // chữ thường: câu trả lời không bao giờ được hiểu là HTML hay nạp ảnh
                    TextEdit {
                        id: txt
                        x: 13
                        y: 8
                        width: parent.width - 26
                        text: row.shown
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.Wrap
                        readOnly: true
                        selectByMouse: true
                        font.family: Theme.font
                        font.pixelSize: Theme.textNormal
                        color: row.mine ? Theme.primaryFg : Theme.fg
                        selectionColor: Theme.alpha(Theme.fg, 0.35)
                        selectedTextColor: color
                    }
                }
            }
        }

        // việc cần người dùng đồng ý
        Rectangle {
            Layout.fillWidth: true
            visible: Assistant.confirm !== null
            implicitHeight: askCol.implicitHeight + 24
            radius: 12
            color: Theme.alpha(Theme.macOrange, 0.16)
            ColumnLayout {
                id: askCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10
                Txt {
                    Layout.fillWidth: true
                    text: Assistant.confirm?.text ?? ""
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    PillButton { implicitHeight: 34; text: I18n.t("No permitir"); onClicked: Assistant.answer(false) }
                    PillButton { implicitHeight: 34; primary: true; text: I18n.t("Permitir"); onClicked: Assistant.answer(true) }
                }
            }
        }

        // lỗi + việc cần làm
        Rectangle {
            Layout.fillWidth: true
            visible: Assistant.error !== ""
            implicitHeight: errRow.implicitHeight + 16
            radius: 12
            color: Theme.alpha(Theme.error, 0.14)
            RowLayout {
                id: errRow
                anchors.fill: parent
                anchors.margins: 8
                anchors.leftMargin: 12
                spacing: 10
                Txt {
                    Layout.fillWidth: true
                    text: Assistant.errorText(Assistant.error)
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                }
                PillButton {
                    readonly property string code: Assistant.error
                    implicitHeight: 34
                    primary: true
                    text: code === "no-voice" ? I18n.t("Instalar") : code === "mic-muted" ? I18n.t("Activar micrófono") : I18n.t("Reintentar")
                    onClicked: {
                        if (code === "no-voice") {
                            Assistant.install();
                        } else if (code === "mic-muted") {
                            if (Audio.micMuted)
                                Audio.toggleMic();
                            Assistant.listen();
                        } else if (code === "no-mic") {
                            Assistant.listen();
                        } else {
                            Assistant.retry();
                        }
                    }
                }
            }
        }

        // ô gõ + nút micro; đang bận thì hiện sóng âm
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 46
            radius: 23
            color: Theme.glassTile
            border.width: input.activeFocus ? 2 : 0
            border.color: Theme.primary

            TextInput {
                id: input
                anchors.left: parent.left
                anchors.right: mic.left
                anchors.leftMargin: 18
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                visible: !wave.visible
                clip: true
                font.family: Theme.font
                font.pixelSize: Theme.textNormal
                color: Theme.fg
                selectionColor: Theme.primary
                selectedTextColor: Theme.primaryFg
                function submit(): void {
                    if (text.trim() === "")
                        return;
                    Assistant.ask(text);
                    text = "";
                }
                Keys.onReturnPressed: submit()
                Keys.onEnterPressed: submit()
                Keys.onEscapePressed: Assistant.close()
                Txt {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !input.text && input.preeditText === ""
                    text: Assistant.waking && Assistant.micOpen ? I18n.t("Di «Trợ lý ơi» o escribe") : I18n.t("Escribe o pulsa Super+D para hablar")
                    color: Theme.fgMuted
                }
            }

            Row {
                id: wave
                anchors.left: parent.left
                anchors.right: mic.left
                anchors.leftMargin: 20
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                height: 30
                visible: Assistant.busy
                readonly property int bars: 28
                spacing: (width - bars * 4) / (bars - 1)
                // mỗi lần có độ to mới thì đẩy vào bên phải, cả dải trôi sang trái
                property var past: Array(bars).fill(0)
                Connections {
                    target: Assistant
                    enabled: wave.visible
                    function onLevelChanged() { wave.past = wave.past.slice(1).concat([Assistant.level]); }
                    function onStateChanged() { wave.past = Array(wave.bars).fill(0); }
                }
                Repeater {
                    model: wave.bars
                    Rectangle {
                        required property int index
                        anchors.verticalCenter: parent.verticalCenter
                        width: 4
                        radius: 2
                        height: 4 + 26 * Math.min(1, wave.past[index])
                        color: Assistant.listening ? Theme.macOrange : Theme.primary
                        opacity: Assistant.state === "thinking" ? 0.4 : 1
                        Behavior on height { NumberAnimation { duration: Theme.animFast } }
                    }
                }
            }

            IconButton {
                id: mic
                anchors.right: parent.right
                anchors.rightMargin: 5
                anchors.verticalCenter: parent.verticalCenter
                active: true
                icon: input.text.trim() !== "" && !Assistant.busy ? "arrow_upward"
                    : Assistant.listening ? "check" : Assistant.busy ? "stop" : "mic"
                tooltip: Assistant.listening ? I18n.t("Enviar ya") : Assistant.busy ? I18n.t("Detener") : I18n.t("Hablar")
                onClicked: {
                    if (input.text.trim() !== "" && !Assistant.busy)
                        input.submit();
                    else
                        Assistant.toggle();
                }
            }
        }
    }
}
