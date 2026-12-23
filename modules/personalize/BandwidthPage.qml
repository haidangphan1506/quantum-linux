import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.components

// Bandwidth: current speed, total cap (automatic or manual) and priority / limit
// per app. netprio (tc + nftables) applies it according to the app's cgroup.
ColumnLayout {
    id: page
    spacing: 16

    Component.onCompleted: { NetPrio.users++; SysInfo.barUsers++; }
    Component.onDestruction: { NetPrio.users--; SysInfo.barUsers--; }

    readonly property var d: NetPrio.data
    readonly property bool manual: d.down !== "auto" && d.down !== undefined
    readonly property var apps: d.apps ?? []
    readonly property int shareSum: apps.reduce((s, a) => s + a.share, 0) + (d.otherShare ?? 0)
    // slider maximum: double the measured value, at least 10 Mbps
    readonly property int maxDown: Math.max(10000, Math.ceil(Math.max(NetPrio.totalDown, d.measured?.down ?? 0) * 2 / 1000) * 1000)
    readonly property int maxUp: Math.max(10000, Math.ceil(Math.max(NetPrio.totalUp, d.measured?.up ?? 0) * 2 / 1000) * 1000)

    // per-app level (1 Low, 2 Medium, 3 High) ↔ priority; the slider remains for fine tuning
    readonly property var levelShare: ({ 1: 5, 2: 20, 3: 60 })
    function levelOf(share: int): int { return share <= 10 ? 1 : share <= 40 ? 2 : 3; }

    function pct(share: int): int { return page.shareSum > 0 ? Math.round(share * 100 / page.shareSum) : 0; }
    function limitText(k: real): string { return k <= 0 ? "∞" : NetPrio.fmtKbitShort(k); }
    function speedText(s: var): string {
        return s ? "↓ " + SysInfo.fmtRate(s.down) + "   ↑ " + SysInfo.fmtRate(s.up) : "—";
    }
    function appIconFor(a: var): string {
        return ({ brave: "brave-browser", herdr: "utilities-terminal" })[a.id] ?? a.label.toLowerCase();
    }

    // ---------------------------------------------------------------- not installed
    Group {
        shown: NetPrio.loaded && !NetPrio.installed
        help: I18n.t("Install it once in a terminal:") + "  sudo ~/.local/share/netprio/install.sh"
        OptionRow {
            title: I18n.t("netprio is not installed")
            icon: "speed"
            iconColor: "#8E8E93"
        }
    }

    // ---------------------------------------------------------------- general
    Group {
        shown: NetPrio.installed
        help: NetPrio.error !== "" ? "⚠ " + NetPrio.error
            : !NetPrio.enabled ? I18n.t("All apps share the network with no rules.")
            : d.pending ? I18n.t("Waiting for a full connection to measure the speed…")
            : I18n.t("When several apps use the network at once, each gets its share; if only one is using it, it can use all of it (up to its limit).")
        OptionRow {
            title: I18n.t("Bandwidth per app")
            icon: "speed"
            iconColor: "#34C759"
            help: NetPrio.busy ? (NetPrio.busyCmd === "remeasure" || NetPrio.busyCmd === "enable" ? I18n.t("Measuring speed…") : I18n.t("Applying…"))
                : NetPrio.active ? I18n.t("Active") + " · ↓ " + NetPrio.fmtKbit(NetPrio.totalDown) + "  ↑ " + NetPrio.fmtKbit(NetPrio.totalUp)
                : I18n.t("Inactive")
            Toggle { checked: NetPrio.enabled; onToggled: c => NetPrio.run([c ? "enable" : "disable"]) }
        }
        OptionRow {
            title: I18n.t("Current speed")
            Txt { text: "↓ " + SysInfo.fmtRate(SysInfo.netDown) + "   ↑ " + SysInfo.fmtRate(SysInfo.netUp); color: Theme.fgMuted; font.features: { "tnum": 1 } }
        }
        OptionRow {
            title: I18n.t("Show speed in the menu bar")
            Toggle {
                checked: Settings.layout.topBar.showNetSpeed
                onToggled: c => Settings.setPath("layout.topBar.showNetSpeed", c)
            }
        }
    }

    // ---------------------------------------------------------------- total cap
    Group {
        shown: NetPrio.installed && NetPrio.enabled
        title: I18n.t("Total speed")
        help: page.manual ? I18n.t("Set it a bit below the real network speed so priorities take effect.")
            : I18n.t("Measured on connect, using ") + (d.headroom ?? 90) + "% " + I18n.t("of the measured speed.")
        OptionRow {
            title: I18n.t("Mode")
            Segmented {
                options: [{ v: "auto", t: I18n.t("Automatic") }, { v: "manual", t: I18n.t("Manual") }]
                value: page.manual ? "manual" : "auto"
                onPicked: v => {
                    if (v === "auto") NetPrio.run(["set", "auto", "auto"]);
                    else NetPrio.run(["set", String(Math.max(256, NetPrio.totalDown)), String(Math.max(128, NetPrio.totalUp))]);
                }
            }
        }
        OptionRow {
            visible: page.manual
            title: I18n.t("Download")
            Slider {
                from: 256; to: page.maxDown; step: 64
                value: NetPrio.totalDown
                text: NetPrio.fmtKbitShort(value)
                onMoved: v => NetPrio.run(["set", String(Math.round(v)), String(NetPrio.totalUp)])
            }
        }
        OptionRow {
            visible: !page.manual
            title: I18n.t("Download")
            Txt { text: NetPrio.fmtKbit(NetPrio.totalDown); color: Theme.fgMuted }
        }
        OptionRow {
            visible: page.manual
            title: I18n.t("Upload")
            Slider {
                from: 128; to: page.maxUp; step: 64
                value: NetPrio.totalUp
                text: NetPrio.fmtKbitShort(value)
                onMoved: v => NetPrio.run(["set", String(NetPrio.totalDown), String(Math.round(v))])
            }
        }
        OptionRow {
            visible: !page.manual
            title: I18n.t("Upload")
            Txt { text: NetPrio.fmtKbit(NetPrio.totalUp); color: Theme.fgMuted }
        }
        OptionRow {
            visible: !page.manual
            title: I18n.t("Measure again")
            PillButton {
                text: NetPrio.busy && NetPrio.busyCmd === "remeasure" ? I18n.t("Measuring…") : I18n.t("Measure")
                icon: "refresh"
                implicitHeight: 28
                enabled_: !NetPrio.busy
                onClicked: if (!NetPrio.busy) NetPrio.run(["remeasure"])
            }
        }
    }

    // ---------------------------------------------------------------- per app
    Repeater {
        model: NetPrio.enabled ? page.apps : []
        delegate: Group {
            id: appGroup
            required property var modelData
            readonly property var app: modelData
            title: app.label
            help: I18n.t("Matches: ") + app.globs.join(", ")

            OptionRow {
                title: appGroup.app.running.length > 0 ? I18n.t("In use") : I18n.t("Not running")
                appIcon: page.appIconFor(appGroup.app)
                help: appGroup.app.running.length > 0 ? page.speedText(NetPrio.speeds[appGroup.app.id]) : ""
                PillButton {
                    text: I18n.t("Remove")
                    danger: true
                    implicitHeight: 28
                    onClicked: NetPrio.run(["app-del", appGroup.app.id])
                }
            }
            OptionRow {
                title: I18n.t("Level")
                help: I18n.t("When competing it gets ~") + page.pct(appGroup.app.share) + "% " + I18n.t("of the network")
                Segmented {
                    options: [{ v: 1, t: I18n.t("Low") }, { v: 2, t: I18n.t("Medium") }, { v: 3, t: I18n.t("High") }]
                    value: page.levelOf(appGroup.app.share)
                    onPicked: v => NetPrio.setApp(Object.assign({}, appGroup.app, { share: page.levelShare[v] }))
                }
            }
            OptionRow {
                title: I18n.t("Priority")
                help: I18n.t("Fine-tune: ") + I18n.t("from 1 to 100")
                Slider {
                    from: 1; to: 100; step: 1
                    value: appGroup.app.share
                    text: String(Math.round(value))
                    minText: I18n.t("Low"); maxText: I18n.t("High")
                    onMoved: v => NetPrio.setApp(Object.assign({}, appGroup.app, { share: v }))
                }
            }
            OptionRow {
                title: I18n.t("Download limit")
                Slider {
                    from: 0; to: page.maxDown; step: 64
                    value: appGroup.app.limitDown
                    text: page.limitText(value)
                    onMoved: v => NetPrio.setApp(Object.assign({}, appGroup.app, { limitDown: v < 64 ? 0 : v }))
                }
            }
            OptionRow {
                title: I18n.t("Upload limit")
                Slider {
                    from: 0; to: page.maxUp; step: 64
                    value: appGroup.app.limitUp
                    text: page.limitText(value)
                    onMoved: v => NetPrio.setApp(Object.assign({}, appGroup.app, { limitUp: v < 64 ? 0 : v }))
                }
            }
        }
    }

    // ---------------------------------------------------------------- the rest
    Group {
        shown: NetPrio.installed && NetPrio.enabled
        title: I18n.t("Other apps")
        help: I18n.t("Everything not listed above (standalone terminals, services, containers…).")
        OptionRow {
            title: I18n.t("In use")
            icon: "apps"
            iconColor: "#8E8E93"
            help: page.speedText(NetPrio.speeds._other)
        }
        OptionRow {
            title: I18n.t("Priority")
            help: I18n.t("When competing it gets ~") + page.pct(d.otherShare ?? 0) + "% " + I18n.t("of the network")
            Slider {
                from: 1; to: 100; step: 1
                value: d.otherShare ?? 10
                text: String(Math.round(value))
                minText: I18n.t("Low"); maxText: I18n.t("High")
                onMoved: v => NetPrio.run(["other-share", String(Math.round(v))])
            }
        }
    }

    // ---------------------------------------------------------------- add
    Group {
        shown: NetPrio.installed && NetPrio.enabled
        title: I18n.t("Add app")
        help: I18n.t("Open apps that don't have a rule yet. Open the app first if it isn't listed.")
        Repeater {
            model: d.candidates ?? []
            OptionRow {
                required property var modelData
                title: modelData.label
                help: modelData.glob
                appIcon: modelData.label.toLowerCase()
                PillButton {
                    text: I18n.t("Add")
                    icon: "add"
                    implicitHeight: 28
                    enabled_: (page.apps.length) < 14
                    onClicked: NetPrio.addApp(modelData.label, modelData.glob)
                }
            }
        }
        OptionRow {
            visible: (d.candidates ?? []).length === 0
            title: I18n.t("No other apps open")
        }
    }
}
