import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Wi-Fi as in macOS System Settings: switch, the connected network with its
// "Details…" (IP, router, DNS, MAC, forget), "Known Networks" and "Other Networks"
// (the password is typed in the same row).
ColumnLayout {
    id: page
    spacing: 16

    Component.onCompleted: Net.startScan()
    Component.onDestruction: if (!Shell.wifiPage) Net.stopScanLater()

    readonly property var current: Net.networks.find(n => n.connected) ?? null

    // The lists are NOT bindings: with ~80 networks, every signal change of any of them
    // filtered/sorted again and the Repeater recreated all rows (CPU ~100 % and ~1 s delay on
    // entering or leaving). They are recalculated every 2 s and replaced only if networks or order change.
    property var known: []
    property var others: []
    property int hiddenCount: 0
    property bool showAll: false
    readonly property int maxOthers: showAll ? 60 : 10   // few rows on opening: creating/destroying each one is costly
    function sameList(a: var, b: var): bool {
        if (a.length !== b.length) return false;
        for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
        return true;
    }
    function refreshLists(): void {
        const bySignal = (a, b) => Net.signalOf(b) - Net.signalOf(a);
        const all = Net.networks;
        const k = all.filter(n => n.known && !n.connected).sort(bySignal);
        const oAll = all.filter(n => !n.known && !n.connected && n.name).sort(bySignal);
        const o = oAll.slice(0, maxOthers);
        hiddenCount = oAll.length - o.length;
        if (!sameList(k, known)) known = k;
        if (!sameList(o, others)) others = o;
    }
    Timer {
        interval: 2000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: page.refreshLists()
    }
    property bool details: false
    property var info: ({})

    function bars(net: var): string {
        const s = Net.signalOf(net);
        return s > 75 ? "signal_wifi_4_bar" : s > 50 ? "network_wifi_3_bar" : s > 25 ? "network_wifi_2_bar" : "network_wifi_1_bar";
    }
    function loadInfo(): void { infoProc.running = true; }
    Process {
        id: infoProc
        command: ["sh", "-c", "d=$(nmcli -t -f DEVICE,TYPE device | awk -F: '$2==\"wifi\"{print $1; exit}'); [ -n \"$d\" ] && nmcli -t -f IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,IP6.ADDRESS,GENERAL.HWADDR device show \"$d\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const o = {};
                for (const l of text.split("\n")) {
                    const i = l.indexOf(":");
                    if (i < 0) continue;
                    const k = l.slice(0, i).replace(/\[\d+\]/, ""), v = l.slice(i + 1).replace(/\\:/g, ":");
                    if (!o[k]) o[k] = v; else o[k] += ", " + v;
                }
                page.info = o;
            }
        }
    }
    function forget(ssid: string): void {
        Quickshell.execDetached(["nmcli", "connection", "delete", "id", ssid]);
        page.details = false;
    }

    Group {
        help: !Net.hasDevice ? I18n.t("No Wi-Fi adapter found") : ""
        OptionRow {
            title: "Wi-Fi"
            icon: "wifi"
            iconColor: "#007AFF"
            Toggle { checked: Net.wifiEnabled; onToggled: Net.toggleWifi() }
        }
        OptionRow {
            visible: Net.wifiEnabled && page.current !== null
            title: page.current?.name ?? ""
            help: "● " + I18n.t("Connected")
            RowLayout {
                spacing: 8
                Icon { visible: page.current && Net.securityKind(page.current) !== "open"; text: "lock"; size: 16; color: Theme.fgMuted }
                Icon { text: page.current ? page.bars(page.current) : "wifi"; size: 18 }
                PillButton {
                    text: page.details ? I18n.t("Hide") : I18n.t("Details…")
                    implicitHeight: 28
                    onClicked: { page.details = !page.details; if (page.details) page.loadInfo(); }
                }
            }
        }
        OptionRow { visible: page.details && !!page.current; title: I18n.t("IP address"); Txt { text: (page.info["IP4.ADDRESS"] ?? "—"); color: Theme.fgMuted } }
        OptionRow { visible: page.details && !!page.current; title: I18n.t("Router"); Txt { text: page.info["IP4.GATEWAY"] || "—"; color: Theme.fgMuted } }
        OptionRow { visible: page.details && !!page.current; title: "DNS"; Txt { text: page.info["IP4.DNS"] || "—"; color: Theme.fgMuted; elide: Text.ElideRight; width: Math.min(implicitWidth, 320) } }
        OptionRow { visible: page.details && !!page.current; title: I18n.t("MAC address"); Txt { text: page.info["GENERAL.HWADDR"] || "—"; color: Theme.fgMuted } }
        OptionRow {
            visible: page.details && !!page.current
            title: ""
            RowLayout {
                spacing: 8
                PillButton { text: I18n.t("Disconnect"); implicitHeight: 28; onClicked: { Net.disconnect(page.current.name); page.details = false; } }
                PillButton { text: I18n.t("Forget This Network…"); danger: true; implicitHeight: 28; onClicked: page.forget(page.current.name) }
            }
        }
    }

    Group {
        visible: Net.wifiEnabled && page.known.length > 0
        title: I18n.t("Known Networks")
        Repeater { model: page.known; delegate: WifiNetRow {} }
    }

    Group {
        visible: Net.wifiEnabled
        title: I18n.t("Other Networks")
        help: Net.status !== "" ? Net.status : ""
        Repeater { model: page.others; delegate: WifiNetRow {} }
        OptionRow {
            visible: page.hiddenCount > 0 || page.showAll
            title: page.showAll ? I18n.t("Show less") : I18n.t("Show more") + " (" + page.hiddenCount + ")"
            PillButton {
                text: page.showAll ? I18n.t("Less") : I18n.t("More")
                implicitHeight: 28
                onClicked: { page.showAll = !page.showAll; page.refreshLists(); }
            }
        }
        OptionRow {
            visible: page.others.length === 0
            title: Net.scanning ? I18n.t("Searching for networks…") : I18n.t("No other networks")
            PillButton { text: I18n.t("Search"); icon: "refresh"; implicitHeight: 28; onClicked: Net.startScan() }
        }
    }
}
