// Header cửa sổ dùng chung: nút đỏ/vàng/xanh, tiêu đề, và chỗ chèn nội dung riêng của app.
//   AppHeader { title: "Tên app"; onCloseRequested: Qt.quit(); /* nút riêng đặt ở đây */ }
import QtQuick
import QtQuick.Layouts

Rectangle {
    id: header

    property string title
    property color textColor: "#8e8e93"
    default property alias content: slot.data
    signal closeRequested()

    implicitHeight: 40
    color: "transparent"

    WindowDrag { anchors.fill: parent }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 14
        spacing: 14

        WindowButtons { onCloseRequested: header.closeRequested() }

        Text {
            textFormat: Text.PlainText
            visible: header.title !== ""
            text: header.title
            color: header.textColor
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }

        RowLayout {
            id: slot
            Layout.fillWidth: true
            spacing: 8
        }
    }
}
