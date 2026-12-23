import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services
import qs.components

// Battery as in macOS System Settings: level over the last 24 hours,
// "Low Power Mode", energy mode, battery health and optimized charging.
ColumnLayout {
    id: page
    spacing: 16

    readonly property var bat: UPower.displayDevice
    readonly property bool present: bat?.isLaptopBattery ?? false
    readonly property real pct: (bat?.percentage ?? 0) > 1 ? bat.percentage / 100 : (bat?.percentage ?? 0)
    readonly property bool charging: bat?.state === UPowerDeviceState.Charging
    readonly property bool full: bat?.state === UPowerDeviceState.FullyCharged

    property var history: []          // [{ t: seconds, v: 0..100, s: state }]
    property var sys: ({})            // cycles, design capacity and limited charge (sysfs)

    // sysfs gives µWh (or µAh): dividing by 1e6 yields Wh (or Ah)
    function amt(raw: var): real { return Number(raw) / 1e6 || 0; }
    function fmtAmt(raw: var): string {
        const v = amt(raw);
        return v > 0 ? v.toFixed(1) + " " + (page.sys.unit || "Wh") : "—";
    }

    function hm(sec: real): string {
        if (!sec || sec <= 0) return "";
        const h = Math.floor(sec / 3600), m = Math.round((sec % 3600) / 60);
        return h > 0 ? h + " h " + m + " min" : m + " min";
    }

    Component.onCompleted: { hist.running = true; sysProc.running = true; }
    Timer { interval: 120000; running: true; repeat: true; onTriggered: hist.running = true }

    Process {
        id: hist
        command: ["busctl", "--json=short", "call", "org.freedesktop.UPower", "/org/freedesktop/UPower/devices/battery_BAT0",
                  "org.freedesktop.UPower.Device", "GetHistory", "suu", "charge", "86400", "200"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const rows = JSON.parse(text).data[0];
                    page.history = rows.filter(r => r[1] > 0).map(r => ({ t: r[0], v: r[1], s: r[2] })).sort((a, b) => a.t - b.t);
                } catch (e) {}
            }
        }
    }
    Process {
        id: sysProc
        command: ["sh", "-c", `b=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -1)
echo "cycles=$(cat $b/cycle_count 2>/dev/null)"
echo "full=$(cat $b/energy_full 2>/dev/null || cat $b/charge_full 2>/dev/null)"
echo "design=$(cat $b/energy_full_design 2>/dev/null || cat $b/charge_full_design 2>/dev/null)"
echo "unit=$([ -e $b/energy_full ] && echo Wh || echo Ah)"
c=$(ls /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode 2>/dev/null | head -1)
[ -n "$c" ] && echo "conservation=$(cat $c)" && echo "conservationPath=$c"`]
        stdout: StdioCollector {
            onStreamFinished: {
                const o = {};
                for (const l of text.split("\n")) { const i = l.indexOf("="); if (i > 0) o[l.slice(0, i)] = l.slice(i + 1).trim(); }
                page.sys = o;
            }
        }
    }
    Process { id: consProc; onExited: sysProc.running = true }

    // level per hour (24 bars): last known value of each hour
    readonly property var hours: {
        const now = Date.now() / 1000;
        const out = [];
        let j = 0, last = null;
        for (let h = 23; h >= 0; h--) {
            const end = now - h * 3600;
            while (j < history.length && history[j].t <= end) { last = history[j]; j++; }
            out.push(last ? { v: last.v, c: last.s === 1 } : null);
        }
        return out;
    }

    Group {
        visible: !page.present
        OptionRow { title: I18n.t("This computer has no battery."); icon: "power"; iconColor: "#34C759" }
    }

    // ------------------------------------------------------------ state
    Group {
        visible: page.present
        OptionRow {
            title: Math.round(page.pct * 100) + "%"
            help: page.full ? I18n.t("Fully charged")
                : page.charging ? I18n.t("Charging") + (page.bat.timeToFull > 0 ? " · " + page.hm(page.bat.timeToFull) + " " + I18n.t("until full") : "")
                : !UPower.onBattery ? I18n.t("Plugged in, not charging")
                : I18n.t("On battery") + (page.bat.timeToEmpty > 0 ? " · " + page.hm(page.bat.timeToEmpty) + " " + I18n.t("remaining") : "")
            icon: page.charging ? "battery_charging_full" : "battery_full"
            iconColor: page.pct < 0.2 && !page.charging ? "#FF3B30" : "#34C759"
            Txt { visible: (page.bat?.changeRate ?? 0) !== 0; text: Math.abs(page.bat.changeRate).toFixed(1) + " W"; color: Theme.fgMuted }
        }
    }

    // ------------------------------------------------------------ health
    Group {
        visible: page.present
        help: I18n.t("Maximum capacity measures how much charge the battery holds compared to when it was new.")
        OptionRow {
            id: healthRow
            readonly property real health: page.bat?.healthSupported && page.bat.healthPercentage > 0 ? page.bat.healthPercentage
                : Number(page.sys.design) > 0 ? Math.min(100, 100 * Number(page.sys.full) / Number(page.sys.design)) : 0
            title: I18n.t("Battery Health")
            help: health > 0 ? I18n.t("Maximum capacity") + ": " + Math.round(health) + "%" : ""
            Txt { text: healthRow.health === 0 ? "—" : healthRow.health >= 80 ? I18n.t("Normal") : I18n.t("Service recommended"); color: Theme.fgMuted }
        }
        OptionRow {
            visible: page.amt(page.sys.full) > 0
            title: I18n.t("Current capacity")
            Txt { text: page.fmtAmt(page.sys.full); color: Theme.fgMuted }
        }
        OptionRow {
            visible: page.amt(page.sys.design) > 0
            title: I18n.t("Design capacity")
            Txt { text: page.fmtAmt(page.sys.design); color: Theme.fgMuted }
        }
    }

    // ------------------------------------------------------------ energy
    Group {
        title: I18n.t("Energy mode")
        help: I18n.t("Low Power Mode reduces energy usage: the battery lasts longer and the fan is quieter.")
        OptionRow {
            title: I18n.t("Low Power Mode")
            Choice {
                options: [{ v: "never", t: I18n.t("Never") }, { v: "always", t: I18n.t("Always") },
                          { v: "battery", t: I18n.t("Only on Battery") }, { v: "adapter", t: I18n.t("Only on Power Adapter") }]
                value: Settings.power.lowPower
                onPicked: v => Settings.set("power", "lowPower", v)
            }
        }
        OptionRow {
            title: I18n.t("Energy mode")
            help: HyprApply.lowActive ? I18n.t("Low Power Mode is in control right now.") : ""
            Segmented {
                options: [{ v: PowerProfile.PowerSaver, t: I18n.t("Power saver") }, { v: PowerProfile.Balanced, t: I18n.t("Balanced") }]
                    .concat(PowerProfiles.hasPerformanceProfile ? [{ v: PowerProfile.Performance, t: I18n.t("Performance") }] : [])
                value: PowerProfiles.profile
                onPicked: v => PowerProfiles.profile = v
            }
        }
    }

    // ------------------------------------------------------------ chart
    Group {
        visible: page.present
        // chart of the last 24 hours
        ColumnLayout {
            Layout.fillWidth: true
            Layout.topMargin: 6
            Layout.bottomMargin: 12
            spacing: 6
            Txt { text: I18n.t("Battery level · last 24 hours"); color: Theme.fgMuted; font.pixelSize: Theme.textSmall }
            Item {
                Layout.fillWidth: true
                implicitHeight: 110
                // guide lines for 0, 50 and 100 %
                Repeater {
                    model: [0, 50, 100]
                    Item {
                        required property int modelData
                        width: parent.width
                        y: (1 - modelData / 100) * 100
                        Rectangle { width: parent.width - 36; height: 1; color: Theme.alpha(Theme.fg, 0.1) }
                        Txt { x: parent.width - 30; y: -7; text: modelData + "%"; font.pixelSize: Theme.textSmall - 2; color: Theme.fgMuted }
                    }
                }
                Row {
                    width: parent.width - 36
                    height: 100
                    spacing: 3
                    Repeater {
                        model: page.hours
                        Item {
                            required property var modelData
                            width: (parent.width - 23 * 3) / 24
                            height: 100
                            Rectangle {
                                visible: !!modelData
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: Math.max(2, (modelData?.v ?? 0))
                                radius: 2
                                color: modelData?.c ? "#30D158" : "#34C759"
                                opacity: modelData?.c ? 0.6 : 1
                            }
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.rightMargin: 36
                Txt { text: I18n.t("24 h ago"); color: Theme.fgMuted; font.pixelSize: Theme.textSmall - 1; Layout.fillWidth: true }
                Txt { text: I18n.t("Now"); color: Theme.fgMuted; font.pixelSize: Theme.textSmall - 1 }
            }
        }
    }

    // ------------------------------------------------------------ health
    Group {
        visible: page.present && (!!page.sys.cycles || !!page.sys.conservationPath)
        OptionRow {
            visible: !!page.sys.cycles
            title: I18n.t("Cycle count")
            Txt { text: page.sys.cycles ?? ""; color: Theme.fgMuted }
        }
        OptionRow {
            visible: !!page.sys.conservationPath
            title: I18n.t("Optimized charging")
            help: I18n.t("Stops charging before 100% so the battery ages more slowly (Lenovo conservation mode). Asks for your password.")
            Toggle {
                checked: page.sys.conservation === "1"
                onToggled: c => {
                    consProc.command = ["pkexec", "sh", "-c", "echo " + (c ? 1 : 0) + " > '" + page.sys.conservationPath + "'"];
                    consProc.running = true;
                }
            }
        }
    }
}
