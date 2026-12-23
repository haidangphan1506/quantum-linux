import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Trackpad as in macOS System Settings: tabs "Point & Click",
// "Scroll & Zoom" and "More Gestures". Applied instantly in Hyprland (HyprApply).
ColumnLayout {
    id: page
    spacing: 16

    readonly property var t: Settings.touchpad
    property string tab: "point"
    property bool hasTouchpad: true
    Process {
        running: true
        command: ["sh", "-c", "grep -qiE 'touchpad|trackpad' /proc/bus/input/devices"]
        onExited: code => page.hasTouchpad = code === 0 || !!Quickshell.env("QUANTUM_DEMO_TOUCHPAD")
    }

    Group {
        visible: !page.hasTouchpad
        OptionRow {
            title: I18n.t("No trackpad found.")
            help: I18n.t("If you connect one, its options appear here.")
            icon: "touchpad_mouse"; iconColor: "#8E8E93"
        }
    }

    // header and preview: the trackpad with two dots, and a sample screen
    Txt { visible: page.hasTouchpad; text: I18n.t("Trackpad"); font.weight: Font.Bold; font.pixelSize: Theme.textNormal + 2 }
    RowLayout {
        visible: page.hasTouchpad
        Layout.fillWidth: true
        spacing: 16
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            implicitHeight: 144
            radius: 8
            color: Theme.alpha(Theme.fg, 0.05)
            border.width: 1; border.color: Theme.alpha(Theme.fg, 0.08)
            Rectangle {
                anchors.centerIn: parent
                width: 130; height: 84; radius: 14
                color: "transparent"
                border.width: 2; border.color: Theme.alpha(Theme.fg, 0.25)
                Row {
                    anchors.centerIn: parent
                    spacing: 4
                    Repeater { model: 2; Rectangle { width: 10; height: 10; radius: 5; color: Theme.primary; opacity: 0.8 } }
                }
            }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            implicitHeight: 144
            radius: 8
            gradient: Gradient {
                GradientStop { position: 0; color: "#64a8ff" }
                GradientStop { position: 1; color: "#7b5cff" }
            }
            Rectangle { anchors.centerIn: parent; width: parent.width * 0.62; height: parent.height * 0.62; radius: 6; color: Qt.rgba(1, 1, 1, 0.85) }
        }
    }

    TabBar {
        visible: page.hasTouchpad
        options: [{ v: "point", t: I18n.t("Point & Click") }, { v: "scroll", t: I18n.t("Scroll & Zoom") }, { v: "gestures", t: I18n.t("More Gestures") }]
        value: page.tab
        onPicked: v => page.tab = v
    }

    // ------------------------------------------------- point and click
    Group {
        visible: page.hasTouchpad && page.tab === "point"
        Layout.topMargin: 0
        OptionRow {
            title: I18n.t("Pointer speed")
            Slider {
                implicitWidth: 260
                from: -1; to: 1; step: 0.05; live: true; ticks: 9
                value: page.t.speed
                minText: I18n.t("Slow"); maxText: I18n.t("Fast")
                onMoved: v => Settings.set("touchpad", "speed", v)
            }
        }
        OptionRow {
            title: I18n.t("Secondary click")
            Choice {
                options: [{ v: "clickfinger", t: I18n.t("Click or tap with two fingers") }, { v: "button-areas", t: I18n.t("Click in bottom right corner") }]
                value: page.t.clickMethod
                onPicked: v => Settings.set("touchpad", "clickMethod", v)
            }
        }
        OptionRow {
            title: I18n.t("Tap to click")
            help: I18n.t("Tap with one finger to click.")
            Toggle { checked: page.t.tapToClick; onToggled: c => Settings.set("touchpad", "tapToClick", c) }
        }
        OptionRow {
            title: I18n.t("Disable while typing")
            help: I18n.t("Avoids moving the pointer by accident with your palm.")
            Toggle { checked: page.t.disableWhileTyping; onToggled: c => Settings.set("touchpad", "disableWhileTyping", c) }
        }
    }

    // ------------------------------------------------- scroll and zoom
    Group {
        visible: page.hasTouchpad && page.tab === "scroll"
        Layout.topMargin: 0
        OptionRow {
            title: I18n.t("Natural scrolling")
            help: I18n.t("Content tracks finger movement.")
            Toggle { checked: page.t.natural; onToggled: c => Settings.set("touchpad", "natural", c) }
        }
        OptionRow {
            title: I18n.t("Scrolling speed")
            Slider {
                implicitWidth: 260
                from: 0.25; to: 3; step: 0.05; live: true
                value: page.t.scrollSpeed
                minText: I18n.t("Slow"); maxText: I18n.t("Fast")
                onMoved: v => Settings.set("touchpad", "scrollSpeed", v)
            }
        }
        OptionRow {
            title: I18n.t("Zoom in or out")
            help: I18n.t("Pinch with two fingers (in apps that support it).")
            Txt { text: I18n.t("Always on"); color: Theme.fgMuted }
        }
    }

    // ------------------------------------------------- more gestures
    // Informational only: gestures are defined in Hyprland, shown here as in macOS.
    Group {
        visible: page.hasTouchpad && page.tab === "gestures"
        Layout.topMargin: 0
        help: I18n.t("Gestures are configured in ~/.config/hypr/hyprlands/misc.lua.")
        Repeater {
            model: [
                { t: I18n.t("Mission Control"), v: I18n.t("Swipe up with three fingers") },
                { t: I18n.t("Launchpad"), v: I18n.t("Swipe down with three fingers") },
                { t: I18n.t("Swipe between windows"), v: I18n.t("Swipe left or right with three fingers") },
                { t: I18n.t("Swipe between desktops"), v: I18n.t("Swipe left or right with four fingers") },
            ]
            OptionRow {
                required property var modelData
                title: modelData.t
                Txt { text: modelData.v; color: Theme.fgMuted; font.pixelSize: Theme.textSmall + 1 }
            }
        }
    }
}
