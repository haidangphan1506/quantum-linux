import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// Locked screen as in macOS: when the screensaver starts, lock now and,
// specific to Quantum, which cards are shown on each side and in what order.
ColumnLayout {
    id: page

    spacing: 16

    readonly property var info: ({
        weather: { k: "#32ADE6", t: I18n.t("Weather"), h: I18n.t("Today's temperature and forecast"), i: "partly_cloudy_day" },
        fetch: { k: "#3A3A3C", t: I18n.t("System card"), h: I18n.t("Your PC «fetch» style plus the palette"), i: "terminal" },
        media: { k: "#FF2D55", t: I18n.t("Music"), h: I18n.t("What's playing, with controls"), i: "music_note" },
        stats: { k: "#34C759", t: I18n.t("System usage"), h: I18n.t("CPU, temperature, RAM and disk"), i: "monitoring" },
        notifs: { k: "#FF3B30", t: I18n.t("Notifications"), h: I18n.t("Alerts grouped by app"), i: "notifications" },
        calendar: { k: "#FF9500", t: I18n.t("Calendar"), h: I18n.t("The month with today marked"), i: "calendar_month" },
    })
    readonly property var all: ["weather", "fetch", "media", "stats", "notifs", "calendar"]
    readonly property var unused: all.filter(k => Settings.lock.left.indexOf(k) < 0 && Settings.lock.right.indexOf(k) < 0)

    function setSide(side: string, list: var): void { Settings.setPath("lock." + side, list); }
    function move(side: string, i: int, d: int): void {
        const l = Array.from(Settings.lock[side]);
        const j = i + d;
        if (j < 0 || j >= l.length) return;
        [l[i], l[j]] = [l[j], l[i]];
        setSide(side, l);
    }
    function remove(side: string, i: int): void {
        const l = Array.from(Settings.lock[side]);
        l.splice(i, 1);
        setSide(side, l);
    }
    function swapSide(side: string, i: int): void {
        const other = side === "left" ? "right" : "left";
        const a = Array.from(Settings.lock[side]), b = Array.from(Settings.lock[other]);
        b.push(a.splice(i, 1)[0]);
        Settings.setMany({ lock: { [side]: a, [other]: b } });
    }
    function add(k: string, side: string): void { setSide(side, Array.from(Settings.lock[side]).concat([k])); }

    Group {
        OptionRow {
            title: I18n.t("Start Screen Saver when inactive")
            icon: "hourglass_top"
            iconColor: "#8E8E93"
            help: I18n.t("It never appears while you watch a video or play full screen.")
            Choice {
                options: [{ v: 0, t: I18n.t("Never") }, { v: 60, t: I18n.t("For 1 minute") }, { v: 120, t: I18n.t("For 2 minutes") },
                          { v: 300, t: I18n.t("For 5 minutes") }, { v: 600, t: I18n.t("For 10 minutes") }, { v: 1200, t: I18n.t("For 20 minutes") },
                          { v: 1800, t: I18n.t("For 30 minutes") }, { v: 3600, t: I18n.t("For 1 hour") }, { v: 7200, t: I18n.t("For 2 hours") }]
                value: Settings.screensaver.enabled ? Settings.screensaver.timeout : 0
                onPicked: v => Settings.setMany({ screensaver: v === 0 ? { enabled: false } : { enabled: true, timeout: v } })
            }
        }
        OptionRow {
            title: I18n.t("Screen saver")
            help: I18n.t("Matrix-style character rain. Move the mouse or press a key to exit.")
            icon: "slideshow"
            iconColor: "#34C759"
            PillButton { text: I18n.t("View screen saver"); implicitHeight: 28; onClicked: Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "screensaver", "start"]) }
        }
        OptionRow {
            title: I18n.t("Lock the Screen")
            icon: "lock"
            iconColor: "#3A3A3C"
            help: I18n.t("Also with Super + L.")
            RowLayout {
                spacing: 8
                PillButton { text: I18n.t("Preview"); implicitHeight: 28; onClicked: Quickshell.execDetached(["qs", "-c", "caelestia", "ipc", "call", "lock", "preview"]) }
                PillButton { text: I18n.t("Lock now"); implicitHeight: 28; onClicked: Shell.lock() }
            }
        }
        NavRow {
            title: I18n.t("Notification previews")
            icon: "notifications"
            iconColor: "#FF3B30"
            value: Settings.lock.showNotifContent ? I18n.t("Always") : I18n.t("When unlocked")
            onClicked: Shell.settingsGo("notifications")
        }
    }

    // columns (one list per side, rows as in macOS System Settings)
    Repeater {
        model: [{ s: "left", t: I18n.t("Left side") }, { s: "right", t: I18n.t("Right side") }]
        Group {
            id: sideGroup
            required property var modelData
            required property int index
            title: modelData.t
            help: index === 0 ? I18n.t("Sort them with the arrows, move them to the other side or remove them. The last one on each side fills the remaining space.") : ""
            OptionRow {
                visible: Settings.lock[sideGroup.modelData.s].length === 0
                title: I18n.t("No cards")
                dim: true
            }
            Repeater {
                model: Settings.lock[sideGroup.modelData.s]
                OptionRow {
                    id: row
                    required property string modelData
                    required property int index
                    readonly property var it: page.info[modelData] ?? { t: modelData, h: "", i: "widgets", k: "#8E8E93" }
                    title: it.t
                    help: it.h
                    icon: it.i
                    iconColor: it.k
                    RowLayout {
                        spacing: 2
                        IconButton { icon: "arrow_upward"; iconSize: 18; implicitWidth: 32; implicitHeight: 32; opacity: row.index > 0 ? 1 : 0.3; onClicked: page.move(sideGroup.modelData.s, row.index, -1) }
                        IconButton { icon: "arrow_downward"; iconSize: 18; implicitWidth: 32; implicitHeight: 32; opacity: row.index < Settings.lock[sideGroup.modelData.s].length - 1 ? 1 : 0.3; onClicked: page.move(sideGroup.modelData.s, row.index, 1) }
                        IconButton { icon: sideGroup.modelData.s === "left" ? "arrow_forward" : "arrow_back"; iconSize: 18; implicitWidth: 32; implicitHeight: 32; onClicked: page.swapSide(sideGroup.modelData.s, row.index) }
                        IconButton { icon: "close"; iconSize: 18; implicitWidth: 32; implicitHeight: 32; onClicked: page.remove(sideGroup.modelData.s, row.index) }
                    }
                }
            }
        }
    }

    // unused cards
    Group {
        shown: page.unused.length > 0
        title: I18n.t("Add")
        Repeater {
            model: page.unused
            OptionRow {
                id: addRow
                required property string modelData
                readonly property var it: page.info[modelData]
                title: it.t
                help: it.h
                icon: it.i
                iconColor: it.k
                RowLayout {
                    spacing: 8
                    PillButton { text: I18n.t("Left side"); implicitHeight: 28; onClicked: page.add(addRow.modelData, "left") }
                    PillButton { text: I18n.t("Right side"); implicitHeight: 28; onClicked: page.add(addRow.modelData, "right") }
                }
            }
        }
    }

    Group {
        title: I18n.t("Weather")
        OptionRow {
            title: I18n.t("Weather city")
            icon: "partly_cloudy_day"
            iconColor: "#32ADE6"
            help: I18n.t("Leave it empty to use your approximate location (from your connection).")
            Rectangle {
                implicitWidth: 240; implicitHeight: 40; radius: 20
                color: Theme.surfaceHigh
                border.width: cityIn.activeFocus ? 2 : 1
                border.color: cityIn.activeFocus ? Theme.primary : Theme.alpha(Theme.fg, 0.1)
                TextInput {
                    id: cityIn
                    anchors.fill: parent
                    anchors.leftMargin: 16; anchors.rightMargin: 16
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: Theme.font; font.pixelSize: Theme.textNormal
                    color: Theme.fg
                    clip: true
                    text: Settings.lock.city
                    onEditingFinished: if (text !== Settings.lock.city) Settings.setPath("lock.city", text.trim())
                    Txt { anchors.verticalCenter: parent.verticalCenter; visible: !cityIn.text && !cityIn.activeFocus; text: I18n.t("Automatic"); color: Theme.fgMuted }
                }
            }
        }
    }
}
