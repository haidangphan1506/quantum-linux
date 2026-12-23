import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Desktop & Dock as in macOS System Settings: Dock (size, magnification,
// position, title bar double click, hide, animate,
// indicators), the Quantum taskbar, the default browser and Windows.
ColumnLayout {
    id: page
    spacing: 16

    readonly property var sizes: ["small", "medium", "large"]

    // ------------------------------------------------------------- Dock
    Group {
        title: I18n.t("Dock")
        // Size and Magnification side by side, with the title above (like macOS)
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10
            Layout.bottomMargin: 10
            spacing: 28
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                spacing: 2
                Txt { text: I18n.t("Size") }
                Slider {
                    Layout.fillWidth: true
                    from: 0; to: 2; step: 1; ticks: 3
                    value: Math.max(0, page.sizes.indexOf(Settings.dock.size))
                    minText: I18n.t("Small"); maxText: I18n.t("Large")
                    onMoved: v => Settings.set("dock", "size", page.sizes[Math.round(v)])
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                spacing: 2
                Txt { text: I18n.t("Magnification") }
                Slider {
                    Layout.fillWidth: true
                    from: 0; to: 1; step: 0.05; live: true
                    value: Settings.dock.magnify ? Settings.dock.magnifyAmount : 0
                    minText: I18n.t("Off"); maxText: I18n.t("Large")
                    onMoved: v => {
                        if (v < 0.05) Settings.set("dock", "magnify", false);
                        else Settings.setMany({ dock: { magnify: true, magnifyAmount: Math.max(0.15, v) } });
                    }
                }
            }
        }
        OptionRow {
            title: I18n.t("Position on screen")
            Choice {
                options: [{ v: "left", t: I18n.t("Left") }, { v: "bottom", t: I18n.t("Bottom") }, { v: "right", t: I18n.t("Right") }, { v: "top", t: I18n.t("Top") }]
                value: Settings.dock.position
                onPicked: v => Settings.set("dock", "position", v)
            }
        }
        OptionRow {
            title: I18n.t("Style")
            help: I18n.t("Liquid glass: glass with a light edge, like macOS Tahoe.")
            Segmented {
                options: [{ v: "liquid", t: I18n.t("Liquid glass") }, { v: "classic", t: I18n.t("Classic") }]
                value: Settings.dock.style === "classic" ? "classic" : "liquid"
                onPicked: v => Settings.set("dock", "style", v)
            }
        }
        // like macOS: "Minimize windows using" Genie effect / Scale effect.
        // Applied by hyprlands/minimize.lua (reads settings.json on each minimize) with modules/effects/GenieFx.qml
        OptionRow {
            title: I18n.t("Minimize windows using")
            Choice {
                options: [{ v: "genie", t: I18n.t("Genie effect") }, { v: "scale", t: I18n.t("Scale effect") }]
                value: Settings.dock.minimizeEffect === "scale" ? "scale" : "genie"
                onPicked: v => Settings.set("dock", "minimizeEffect", v)
            }
        }
        OptionRow {
            title: I18n.t("Double-click a window's title bar to")
            Choice {
                options: [{ v: "fill", t: I18n.t("Fill") }, { v: "minimize", t: I18n.t("Minimize") }, { v: "none", t: I18n.t("Do Nothing") }]
                value: Settings.windows.doubleClick
                onPicked: v => Settings.set("windows", "doubleClick", v)
            }
        }
        OptionRow {
            title: I18n.t("Automatically hide and show the Dock")
            Toggle { checked: Settings.dock.autohide; onToggled: c => Settings.set("dock", "autohide", c) }
        }
        OptionRow {
            title: I18n.t("Hide menu bar and dock")
            help: I18n.t("They reveal when the mouse reaches the screen edge.")
            Toggle { checked: Settings.layout.chromeHidden; onToggled: c => Settings.setPath("layout.chromeHidden", c) }
        }
        OptionRow {
            title: I18n.t("Animate opening applications")
            Toggle { checked: Settings.dock.animateOpen; onToggled: c => Settings.set("dock", "animateOpen", c) }
        }
        OptionRow {
            title: I18n.t("Show indicators for open applications")
            Toggle { checked: Settings.dock.showIndicators; onToggled: c => Settings.set("dock", "showIndicators", c) }
        }
    }

    // ------------------------------------------------- taskbar (Quantum)
    Group {
        title: I18n.t("Taskbar")
        OptionRow {
            title: I18n.t("Shape")
            Segmented {
                options: [{ v: true, t: I18n.t("Floating") }, { v: false, t: I18n.t("Attached to edge") }]
                value: Settings.dock.floating
                onPicked: v => Settings.set("dock", "floating", v)
            }
        }
        OptionRow {
            title: I18n.t("App position")
            Segmented {
                options: [{ v: "center", t: I18n.t("Centered") }, { v: "left", t: I18n.t("At start") }]
                value: Settings.dock.align
                onPicked: v => Settings.set("dock", "align", v)
            }
        }
        OptionRow { title: I18n.t("Start button (Launchpad)"); Toggle { checked: Settings.dock.showStart; onToggled: c => Settings.set("dock", "showStart", c) } }
        OptionRow { title: I18n.t("Search button"); Toggle { checked: Settings.dock.showSearch; onToggled: c => Settings.set("dock", "showSearch", c) } }
        OptionRow { title: I18n.t("Downloads folder next to the Trash"); Toggle { checked: Settings.dock.showDownloads; onToggled: c => Settings.set("dock", "showDownloads", c) } }
        OptionRow { title: I18n.t("Update notice"); Toggle { checked: Settings.dock.showUpdates; onToggled: c => Settings.set("dock", "showUpdates", c) } }
    }

    // ------------------------------------------------- default browser
    property string browser: ""
    readonly property var browsers: Apps.everything.filter(a => (a.categories ?? []).includes("WebBrowser")).map(a => ({ v: a.id + ".desktop", t: a.name }))
    Process {
        id: getBrowser
        running: true
        command: ["xdg-settings", "get", "default-web-browser"]
        stdout: StdioCollector { onStreamFinished: page.browser = text.trim() }
    }
    Process { id: setBrowser; onExited: getBrowser.running = true }
    Group {
        OptionRow {
            title: I18n.t("Default web browser")
            Choice {
                options: page.browsers
                value: page.browser
                placeholder: page.browser.replace(/\.desktop$/, "") || "—"
                onPicked: v => { setBrowser.command = ["xdg-settings", "set", "default-web-browser", v]; setBrowser.running = true; }
            }
        }
    }

    // ------------------------------------------------------------ windows
    Group {
        title: I18n.t("Windows")
        OptionRow {
            title: I18n.t("Window buttons")
            help: I18n.t("For apps that draw their own title bar (GTK).")
            Segmented {
                options: [{ v: true, t: I18n.t("On the left") }, { v: false, t: I18n.t("On the right") }]
                value: Settings.windows.buttonsLeft
                onPicked: v => Settings.set("windows", "buttonsLeft", v)
            }
        }
        OptionRow {
            title: I18n.t("Window animations")
            help: I18n.t("When opening, closing and moving windows. Turn off to make everything instant.")
            Toggle {
                checked: Settings.windows.animations !== "none"
                onToggled: c => Settings.set("windows", "animations", c ? "smooth" : "none")
            }
        }
    }

    Group {
        title: I18n.t("Gestures & shortcuts")
        help: I18n.t("Change them in the Hyprland config (~/.config/hypr).")
        OptionRow { title: I18n.t("Mission Control"); help: I18n.t("Swipe up with three fingers"); icon: "view_quilt"; iconColor: "#8E8E93" }
        OptionRow { title: I18n.t("Launchpad"); help: I18n.t("Swipe down with three fingers"); icon: "apps"; iconColor: "#8E8E93" }
        OptionRow { title: I18n.t("Switch desktop"); help: I18n.t("Swipe sideways with four fingers"); icon: "swap_horiz"; iconColor: "#8E8E93" }
        OptionRow { title: I18n.t("Switch window"); help: I18n.t("Swipe sideways with three fingers"); icon: "tab"; iconColor: "#8E8E93" }
    }
}
