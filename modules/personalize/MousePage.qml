import QtQuick
import QtQuick.Layouts
import qs.services
import qs.components

// Mouse as in macOS System Settings: pointer speed, natural
// scrolling, secondary click, scroll speed and acceleration; also pointer
// size. Applied instantly in Hyprland (HyprApply).
ColumnLayout {
    id: page
    spacing: 16

    readonly property var m: Settings.mouse

    Group {
        OptionRow {
            title: I18n.t("Pointer speed")
            Slider {
                implicitWidth: 260
                from: -1; to: 1; step: 0.05; live: true; ticks: 9
                value: page.m.speed
                minText: I18n.t("Slow"); maxText: I18n.t("Fast")
                onMoved: v => Settings.set("mouse", "speed", v)
            }
        }
        OptionRow {
            title: I18n.t("Natural scrolling")
            help: I18n.t("Content follows the wheel, like on a phone.")
            Toggle { checked: page.m.natural; onToggled: c => Settings.set("mouse", "natural", c) }
        }
        OptionRow {
            title: I18n.t("Secondary click")
            Choice {
                options: [{ v: false, t: I18n.t("Click Right Side") }, { v: true, t: I18n.t("Click Left Side") }]
                value: page.m.leftHanded
                onPicked: v => Settings.set("mouse", "leftHanded", v)
            }
        }
        OptionRow {
            title: I18n.t("Scrolling speed")
            Slider {
                implicitWidth: 260
                from: 0.25; to: 3; step: 0.05; live: true
                value: page.m.scrollSpeed
                minText: I18n.t("Slow"); maxText: I18n.t("Fast")
                onMoved: v => Settings.set("mouse", "scrollSpeed", v)
            }
        }
    }

    Group {
        OptionRow {
            title: I18n.t("Pointer acceleration")
            help: page.m.accel ? I18n.t("The pointer goes farther if you move the mouse fast.") : I18n.t("The pointer always moves the same. Great for games.")
            Toggle { checked: page.m.accel; onToggled: c => Settings.set("mouse", "accel", c) }
        }
        OptionRow {
            title: I18n.t("Pointer size")
            Segmented {
                options: [{ v: 24, t: I18n.t("Normal") }, { v: 32, t: I18n.t("Large") }, { v: 48, t: I18n.t("Very large") }]
                value: page.m.cursorSize
                onPicked: v => Settings.set("mouse", "cursorSize", v)
            }
        }
    }
}
