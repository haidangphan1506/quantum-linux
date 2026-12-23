import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.services
import qs.components

// System monitor in the top bar: CPU temperature, CPU and RAM usage
// in real time. Clicking opens a panel with all the details (CPU/GPU/SSD
// temperatures, network, disk, load, uptime and top processes).
MouseArea {
    id: root

    property var barWindow: null
    property bool compact: false

    implicitWidth: row.implicitWidth + 14
    implicitHeight: 24
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    // click: opens the detail panel PINNED (it does not close on outside click) and, if
    // already open, closes it · right click: Activity Monitor
    onClicked: e => {
        if (e.button === Qt.RightButton) { panel.close(); Shell.toggleActivity(); }
        else if (panel.visible) panel.close();
        else panel.pinAndShow();
    }

    Component.onCompleted: SysInfo.barUsers++
    Component.onDestruction: SysInfo.barUsers--

    HoverTip {
        target: root
        hovered: root.containsMouse && !panel.visible
        text: "CPU " + Math.round(SysInfo.cpu * 100) + "% · RAM " + Math.round(SysInfo.ram * 100) + "%"
            + (SysInfo.temp > 0 ? " · " + I18n.t("Temperature") + " " + Math.round(SysInfo.temp) + "°C" : "")
            + " · " + I18n.t("Click: pin system details")
    }

    function shown(): bool {
        let i = root;
        while (i) { if (!i.visible) return false; i = i.parent; }
        return true;
    }

    // Tests: qs -c caelestia ipc call sysmon open|close|toggle|pin|unpin|status (first screen only)
    IpcHandler {
        target: "sysmon"
        // only the visible instance (floating or attached bar, not both) registers the handler
        enabled: root.shown() && root.barWindow !== null && root.barWindow.screen === Quickshell.screens[0]
        function open(): void { panel.pinAndShow(); }
        function close(): void { panel.pinned = false; panel.close(); }
        function toggle(): void { if (panel.visible) panel.close(); else panel.pinAndShow(); }
        function pin(): void { panel.pinned = true; panel.visible = true; }
        function unpin(): void { panel.pinned = false; }
        function togglePin(): void { panel.pinned = !panel.pinned; if (panel.pinned) panel.visible = true; }
        function status(): string {
            return JSON.stringify({
                visible: panel.visible,
                pinned: panel.pinned,
                apps: SysInfo.apps.map(a => a.name + " x" + a.count + " cpu=" + a.cpu.toFixed(1) + " mem=" + a.mem.toFixed(1)),
                procs: SysInfo.procs.map(p => p.name)
            });
        }
    }

    // %RAM của một app (top) → dung lượng: MB dưới 1 GB, GB từ 1 GB trở lên
    function fmtProcMem(pct: real): string {
        const gb = pct / 100 * SysInfo.ramTotalGb;
        return gb >= 1 ? gb.toFixed(1) + " GB" : Math.round(gb * 1024) + " MB";
    }

    function tempColor(t: real): color {
        const l = SysInfo.tempLevel(t);
        return l === 2 ? Theme.macRed : l === 1 ? Theme.macOrange : Theme.fg;
    }

    Rectangle {
        anchors.fill: parent
        radius: 5
        // pinned: highlighted more so it is clear the panel will not close by itself
        color: panel.pinned ? Theme.alpha(Theme.fg, 0.30)
             : panel.visible ? Theme.alpha(Theme.fg, 0.22)
             : root.containsMouse ? Theme.alpha(Theme.fg, 0.12) : "transparent"
    }

    // "Pinned" dot (does not change the bar width)
    Rectangle {
        visible: panel.pinned
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.rightMargin: 2
        anchors.topMargin: 2
        width: 5; height: 5; radius: 2.5
        color: Theme.macBlue
    }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 4

        Icon {
            visible: SysInfo.temp > 0
            text: "device_thermostat"
            size: 15
            color: root.tempColor(SysInfo.temp)
        }
        Txt {
            visible: SysInfo.temp > 0
            text: Math.round(SysInfo.temp) + "°"
            font.pixelSize: 13
            font.features: { "tnum": 1 }
            color: root.tempColor(SysInfo.temp)
        }
        Item { visible: !root.compact; implicitWidth: 4 }
        Icon { visible: !root.compact; text: "memory"; size: 15 }
        Txt {
            visible: !root.compact
            text: Math.round(SysInfo.cpu * 100) + "%"
            font.pixelSize: 13
            font.features: { "tnum": 1 }
            Layout.minimumWidth: 30
        }
        Icon { visible: !root.compact; text: "memory_alt"; size: 15 }
        Txt {
            visible: !root.compact
            text: Math.round(SysInfo.ram * 100) + "%"
            font.pixelSize: 13
            font.features: { "tnum": 1 }
            Layout.minimumWidth: 30
        }
    }

    // ------------------------------------------------------------ panel
    component Spark: Canvas {
        id: sp
        property var values: []
        property real max: 1
        property color stroke: Theme.primary
        implicitHeight: 36
        onValuesChanged: requestPaint()
        onStrokeChanged: requestPaint()
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const v = sp.values;
            if (v.length < 2) return;
            const w = width, h = height, step = w / 29, x0 = w - (v.length - 1) * step;
            const y = val => h - 2 - Math.min(1, val / sp.max) * (h - 4);
            ctx.beginPath();
            ctx.moveTo(x0, h);
            for (let i = 0; i < v.length; i++) ctx.lineTo(x0 + i * step, y(v[i]));
            ctx.lineTo(w, h);
            ctx.closePath();
            ctx.fillStyle = Qt.rgba(sp.stroke.r, sp.stroke.g, sp.stroke.b, 0.18);
            ctx.fill();
            ctx.beginPath();
            for (let i = 0; i < v.length; i++) i === 0 ? ctx.moveTo(x0, y(v[0])) : ctx.lineTo(x0 + i * step, y(v[i]));
            ctx.strokeStyle = sp.stroke;
            ctx.lineWidth = 1.6;
            ctx.stroke();
        }
    }

    // Card: icon, title, large value and chart
    component StatCard: Rectangle {
        id: sc
        property string icon
        property string title
        property string value
        property string sub
        property var values: []
        property real max: 1
        property color accent: Theme.macBlue
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: scCol.implicitHeight + 20
        radius: 10
        color: Theme.popoverCard
        border.width: 1
        border.color: Theme.popoverCardBorder
        ColumnLayout {
            id: scCol
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.margins: 10
            spacing: 2
            RowLayout {
                spacing: 5
                Icon { text: sc.icon; size: 15; color: sc.accent }
                Txt { text: sc.title; font.pixelSize: 12; color: Theme.fgMuted }
            }
            Txt { text: sc.value; font.pixelSize: 20; font.weight: Font.Bold; font.features: { "tnum": 1 } }
            Txt { Layout.fillWidth: true; text: sc.sub; font.pixelSize: 11; color: Theme.fgMuted; elide: Text.ElideRight }
            Spark { Layout.fillWidth: true; Layout.topMargin: 4; values: sc.values; max: sc.max; stroke: sc.accent }
        }
    }

    // Detail row: label · value
    component InfoRow: RowLayout {
        property string icon
        property string label
        property string value
        property color valueColor: Theme.fg
        Layout.fillWidth: true
        spacing: 8
        Icon { text: parent.icon; size: 16; color: Theme.fgMuted }
        Txt { Layout.fillWidth: true; text: parent.label; font.pixelSize: 13; color: Theme.fgMuted }
        Txt { text: parent.value; font.pixelSize: 13; font.weight: Font.DemiBold; font.features: { "tnum": 1 }; color: parent.valueColor }
    }

    component Bar: Rectangle {
        property real value: 0
        property color accent: Theme.macBlue
        Layout.fillWidth: true
        implicitHeight: 5
        radius: 3
        color: Theme.alpha(Theme.fg, 0.1)
        Rectangle {
            width: parent.width * Math.min(1, Math.max(0, parent.value))
            height: parent.height
            radius: 2.5
            color: parent.accent
            Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
        }
    }

    PopupWindow {
        id: panel

        property real closedAt: 0
        // Pinned: the panel does not close on outside click (to watch the system); close it with the bar button, Esc or by unpinning
        property bool pinned: false
        // The focus grab is requested while the panel is visible (so Esc always closes).
        // On unpinning it is requested again so an outside click closes: while pinned the grab
        // may have been released without the panel closing.
        property bool grabWanted: false
        function open(): void { if (Date.now() - closedAt > 200) visible = true; }
        // open and pin at once (click on the bar's temperature/CPU area)
        function pinAndShow(): void { pinned = true; visible = true; }
        function close(): void { pinned = false; if (visible) { visible = false; closedAt = Date.now(); } }

        onVisibleChanged: grabWanted = visible
        onPinnedChanged: {
            if (!pinned && visible) {
                grabWanted = false;
                Qt.callLater(function() { if (panel.visible && !panel.pinned) panel.grabWanted = true; });
            }
        }

        anchor.item: root
        anchor.rect.x: root.width - implicitWidth
        anchor.rect.y: root.height + 3
        implicitWidth: 360
        implicitHeight: col.implicitHeight + 28
        color: "transparent"

        Binding { target: SysInfo; property: "detail"; value: panel.visible }

        Timer {
            id: clearTimer
            interval: 250
            onTriggered: if (!panel.pinned) panel.close()
        }

        HyprlandFocusGrab {
            windows: root.barWindow ? [panel, root.barWindow] : [panel]
            // focus is requested even with the panel pinned: so Esc always closes it;
            // an outside click only closes if not pinned (see onCleared)
            active: panel.visible && panel.grabWanted
            // On pressing inside the panel the compositor may release the grab before delivering the click:
            // wait an instant so the pin has a chance to pin it
            onCleared: if (!panel.pinned) clearTimer.restart()
        }

        Rectangle {
            anchors.fill: parent
            radius: 12
            color: Theme.popover   // macOS popover
            Glass {}
            border.width: 1
            border.color: panel.pinned ? Theme.alpha(Theme.macBlue, 0.55) : Theme.popoverBorder
            focus: true
            Keys.onEscapePressed: panel.close()

            ColumnLayout {
                id: col
                anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                anchors.margins: 14
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    Txt { Layout.fillWidth: true; text: I18n.t("System"); font.pixelSize: 15; font.weight: Font.Bold }
                    // Pin: keeps the panel open on outside click
                    MouseArea {
                        implicitWidth: 26
                        implicitHeight: 26
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPressed: panel.pinned = !panel.pinned
                        Rectangle {
                            anchors.fill: parent
                            radius: 6
                            color: panel.pinned ? Theme.alpha(Theme.macBlue, 0.25) : parent.containsMouse ? Theme.alpha(Theme.fg, 0.12) : "transparent"
                        }
                        Icon {
                            anchors.centerIn: parent
                            text: "push_pin"
                            size: 16
                            color: panel.pinned ? Theme.macBlue : Theme.fgMuted
                            rotation: panel.pinned ? 0 : 45
                        }
                    }
                    Txt { text: I18n.t("Up ") + SysInfo.fmtUptime(SysInfo.uptime); font.pixelSize: 12; color: Theme.fgMuted }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    StatCard {
                        icon: "memory"; title: "CPU"
                        value: Math.round(SysInfo.cpu * 100) + "%"
                        sub: (SysInfo.cpuMhz / 1000).toFixed(2) + " GHz"
                        values: SysInfo.cpuHistory
                        accent: Theme.macBlue
                    }
                    StatCard {
                        icon: "memory_alt"; title: "RAM"
                        value: Math.round(SysInfo.ram * 100) + "%"
                        sub: SysInfo.ramUsedGb.toFixed(1) + " / " + SysInfo.ramTotalGb.toFixed(0) + " GB"
                        values: SysInfo.ramHistory
                        accent: Theme.macOrange
                    }
                    StatCard {
                        icon: "device_thermostat"; title: I18n.t("Temp.")
                        value: SysInfo.temp > 0 ? Math.round(SysInfo.temp) + "°C" : "—"
                        sub: "CPU"
                        values: SysInfo.tempHistory
                        max: 100
                        accent: SysInfo.tempLevel(SysInfo.temp) === 2 ? Theme.macRed : SysInfo.tempLevel(SysInfo.temp) === 1 ? Theme.macOrange : Theme.macGreen
                    }
                }

                // GPU: load, frequency, VRAM, power draw and performance mode
                RowLayout {
                    visible: SysInfo.gpuOk
                    Layout.fillWidth: true
                    spacing: 8
                    StatCard {
                        icon: "developer_board"; title: "GPU"
                        value: Math.round(SysInfo.gpuBusy * 100) + "%"
                        sub: SysInfo.gpuMhz > 0 ? SysInfo.gpuMhz + " / " + SysInfo.gpuMaxMhz + " MHz" : I18n.t("Performance")
                        values: SysInfo.gpuHistory
                        accent: Theme.macGreen
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.fillHeight: true
                        implicitHeight: gCol.implicitHeight + 20
                        radius: 10
                        color: Theme.popoverCard
                        border.width: 1
                        border.color: Theme.popoverCardBorder
                        ColumnLayout {
                            id: gCol
                            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 6
                            InfoRow { icon: "memory_alt"; label: "VRAM"; value: SysInfo.gpuVramUsedGb.toFixed(1) + " / " + SysInfo.gpuVramTotalGb.toFixed(1) + " GB" }
                            Bar { value: SysInfo.gpuVramTotalGb > 0 ? SysInfo.gpuVramUsedGb / SysInfo.gpuVramTotalGb : 0; accent: Theme.macOrange }
                            InfoRow { visible: SysInfo.gpuPower > 0; icon: "bolt"; label: I18n.t("Consumption"); value: SysInfo.gpuPower.toFixed(1) + " W" }
                            InfoRow { visible: SysInfo.gpuTemp > 0; icon: "device_thermostat"; label: I18n.t("Temp."); value: Math.round(SysInfo.gpuTemp) + " °C"; valueColor: root.tempColor(SysInfo.gpuTemp) }
                            InfoRow { visible: SysInfo.gpuPerf !== ""; icon: "speed"; label: I18n.t("Performance"); value: SysInfo.gpuPerf }
                        }
                    }
                }

                // Temperatures
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: tCol.implicitHeight + 20
                    radius: 10
                    color: Theme.popoverCard
                    border.width: 1
                    border.color: Theme.popoverCardBorder
                    ColumnLayout {
                        id: tCol
                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 6
                        InfoRow { icon: "memory"; label: I18n.t("Processor"); value: SysInfo.temp > 0 ? Math.round(SysInfo.temp) + " °C" : "—"; valueColor: root.tempColor(SysInfo.temp) }
                        InfoRow { visible: SysInfo.gpuTemp > 0; icon: "developer_board"; label: I18n.t("Graphics Card"); value: Math.round(SysInfo.gpuTemp) + " °C"; valueColor: root.tempColor(SysInfo.gpuTemp) }
                        InfoRow { visible: SysInfo.ssdTemp > 0; icon: "hard_drive"; label: "SSD"; value: Math.round(SysInfo.ssdTemp) + " °C"; valueColor: root.tempColor(SysInfo.ssdTemp) }
                    }
                }

                // Disk, network, load
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: dCol.implicitHeight + 20
                    radius: 10
                    color: Theme.popoverCard
                    border.width: 1
                    border.color: Theme.popoverCardBorder
                    ColumnLayout {
                        id: dCol
                        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 6
                        InfoRow { icon: "hard_drive"; label: I18n.t("Disk"); value: Math.round(SysInfo.diskUsedGb) + " / " + Math.round(SysInfo.diskTotalGb) + " GB" }
                        Bar { value: SysInfo.disk; accent: Theme.macBlue }
                        InfoRow { visible: SysInfo.swapTotalGb > 0; icon: "swap_horiz"; label: "Swap"; value: SysInfo.swapUsedGb.toFixed(1) + " / " + SysInfo.swapTotalGb.toFixed(0) + " GB" }
                        InfoRow { icon: "download"; label: I18n.t("Download"); value: SysInfo.fmtRate(SysInfo.netDown) }
                        InfoRow { icon: "upload"; label: I18n.t("Upload"); value: SysInfo.fmtRate(SysInfo.netUp) }
                        InfoRow { icon: "speed"; label: I18n.t("Load (1/5/15 min)"); value: SysInfo.load }
                    }
                }

                // Apps: sum of all processes of each program (e.g. all of Brave's)
                Txt { text: I18n.t("Top apps"); font.pixelSize: 12; font.weight: Font.DemiBold; color: Theme.fgMuted }
                Repeater {
                    model: SysInfo.apps
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 8
                        Txt { Layout.fillWidth: true; text: modelData.name + (modelData.count > 1 ? "  ×" + modelData.count : ""); font.pixelSize: 13; elide: Text.ElideRight }
                        Txt { text: modelData.cpu.toFixed(1) + "%"; font.pixelSize: 12; font.features: { "tnum": 1 }; color: Theme.macBlue; Layout.minimumWidth: 44; horizontalAlignment: Text.AlignRight }
                        Txt { text: root.fmtProcMem(modelData.mem); font.pixelSize: 12; font.features: { "tnum": 1 }; color: Theme.fgMuted; Layout.minimumWidth: 70; horizontalAlignment: Text.AlignRight }
                    }
                }
                Txt { visible: SysInfo.apps.length === 0; text: I18n.t("Measuring…"); font.pixelSize: 12; color: Theme.fgMuted }

                // Processes
                Txt { text: I18n.t("Top processes"); font.pixelSize: 12; font.weight: Font.DemiBold; color: Theme.fgMuted }
                Repeater {
                    model: SysInfo.procs
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 8
                        Txt { Layout.fillWidth: true; text: modelData.name; font.pixelSize: 13; elide: Text.ElideRight }
                        Txt { text: modelData.cpu.toFixed(1) + "%"; font.pixelSize: 12; font.features: { "tnum": 1 }; color: Theme.macBlue; Layout.minimumWidth: 44; horizontalAlignment: Text.AlignRight }
                        Txt { text: root.fmtProcMem(modelData.mem); font.pixelSize: 12; font.features: { "tnum": 1 }; color: Theme.fgMuted; Layout.minimumWidth: 70; horizontalAlignment: Text.AlignRight }
                    }
                }
                Txt { visible: SysInfo.procs.length === 0; text: I18n.t("Measuring…"); font.pixelSize: 12; color: Theme.fgMuted }
            }
        }
    }
}
