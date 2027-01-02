import QtQuick
import qs.services
import qs.components
import "widgets.js" as Widgets

// «Editar widget» (como macOS): las opciones propias de un widget, junto a él.
Card {
    id: editor

    property var host                    // DesktopWidgets
    property string uid: ""
    signal closed()

    readonly property var item: uid ? host.item(uid) : null
    readonly property var rect: item ? host.at[uid] : null

    visible: !!item
    onUidChanged: city.focus = false
    onItemChanged: if (item?.type === "weather" && !city.activeFocus) city.text = item.city ?? ""

    width: 250
    height: body.implicitHeight + 24
    x: rect ? (rect.x + rect.w + 12 + width <= parent.width ? rect.x + rect.w + 12 : Math.max(0, rect.x - width - 12)) : 0
    y: rect ? Math.max(0, Math.min(rect.y, parent.height - height)) : 0
    radius: 18
    color: Theme.alpha(Theme.surface, 0.97)

    function set(patch: var): void { host.configure(uid, patch); }
    function saveCity(): void {
        if (item?.type === "weather" && city.text.trim() !== (item.city ?? ""))
            set({ city: city.text.trim() || undefined });
    }
    function close(): void { saveCity(); closed(); }

    MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton }

    component Check: MouseArea {
        id: check
        property string label
        property bool on
        width: parent.width
        height: 28
        cursorShape: Qt.PointingHandCursor
        Txt { anchors.verticalCenter: parent.verticalCenter; text: check.label }
        Icon {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: check.on ? "check_circle" : "radio_button_unchecked"
            fill: check.on ? 1 : 0
            size: 20
            color: check.on ? Theme.macBlue : Theme.fgMuted
        }
    }

    Column {
        id: body
        x: 14
        y: 12
        width: parent.width - 28
        spacing: 6

        Txt {
            width: parent.width
            text: I18n.t(Widgets.info(editor.item?.type ?? "")?.t ?? "")
            font.weight: Font.Bold
        }

        Column {
            width: parent.width
            visible: editor.item?.type === "calendar"
            Check {
                label: I18n.t("Fecha lunar")
                on: editor.item?.lunar !== false
                onClicked: editor.set({ lunar: on ? false : undefined })
            }
            Check {
                label: I18n.t("La semana empieza el lunes")
                on: editor.item?.monday !== false
                onClicked: editor.set({ monday: on ? false : undefined })
            }
        }

        Column {
            width: parent.width
            visible: editor.item?.type === "weather"
            spacing: 4
            Txt { text: I18n.t("Ciudad"); font.pixelSize: Theme.textSmall; color: Theme.fgMuted }
            Rectangle {
                width: parent.width
                height: 30
                radius: 8
                color: Theme.alpha(Theme.fg, 0.08)
                border.width: city.activeFocus ? 2 : 0
                border.color: Theme.macBlue
                TextInput {
                    id: city
                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    selectByMouse: true
                    color: Theme.fg
                    font.family: Theme.font
                    font.pixelSize: Theme.textNormal
                    onAccepted: editor.saveCity()
                    Keys.onEscapePressed: editor.closed()
                    Txt { anchors.verticalCenter: parent.verticalCenter; visible: !city.text; text: I18n.t("Automática"); color: Theme.fgMuted }
                }
            }
            Check {
                label: "Fahrenheit (°F)"
                on: editor.item?.unit === "f"
                onClicked: editor.set({ unit: on ? undefined : "f" })
            }
        }

        MouseArea {
            anchors.right: parent.right
            width: done.implicitWidth + 28
            height: 28
            cursorShape: Qt.PointingHandCursor
            onClicked: editor.close()
            Rectangle { anchors.fill: parent; radius: 14; color: Theme.macBlue }
            Txt { id: done; anchors.centerIn: parent; text: I18n.t("Listo"); color: "white"; font.weight: Font.DemiBold }
        }
    }
}
