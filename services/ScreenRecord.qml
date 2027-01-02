pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Trạng thái quay màn hình (scripts/screen-record.sh, gpu-screen-recorder): hiện chấm đỏ + thời gian
// trên thanh menu. quantumd (tema «record») báo ngay khi bắt đầu và khi trình quay thoát, không phải
// hỏi định kỳ; chỉ khi không có daemon mới dò bằng pgrep.
Singleton {
    id: root

    readonly property string stateFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/screen-record.file"
    readonly property string script: Quickshell.env("HOME") + "/.config/hypr/scripts/screen-record.sh"

    property bool active: false
    property real startedAt: 0          // ms epoch
    property int seconds: 0
    readonly property string label: {
        const m = Math.floor(seconds / 60), s = seconds % 60;
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s;
    }

    // bấm lại để dừng và lưu (cùng nút bật/tắt với phím tắt)
    function stop(): void { Quickshell.execDetached([root.script]); }

    function apply(recording: bool, since: real): void {
        if (recording) {
            if (!active) startedAt = since > 0 ? since : Date.now();
            active = true;
            tick();
        } else {
            active = false;
            seconds = 0;
        }
    }
    function tick(): void { seconds = Math.max(0, Math.floor((Date.now() - startedAt) / 1000)); }

    DaemonTopic {
        id: daemon
        topic: "record"
        onReceived: d => root.apply(d.active, d.startedAt)
    }

    // đồng hồ chỉ chạy khi đang quay
    Timer { interval: 1000; repeat: true; running: root.active; onTriggered: root.tick() }

    // dự phòng khi không có daemon (hoặc bản cũ)
    property bool waited: false
    Timer { running: true; interval: 3000; onTriggered: root.waited = true }
    Timer {
        interval: root.active ? 1000 : 3000
        running: root.waited && !daemon.live
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!probe.running) probe.running = true
    }

    Process {
        id: probe
        command: ["sh", "-c", `pgrep -f '^gpu-screen-recorder' >/dev/null && { stat -c %Y '${root.stateFile}' 2>/dev/null || echo 1; } || echo 0`]
        stdout: StdioCollector {
            onStreamFinished: {
                // t === 1: đang quay nhưng chưa có file trạng thái → tính từ lúc thấy đầu tiên
                const t = parseInt(text.trim()) || 0;
                root.apply(t > 0, t > 1 ? t * 1000 : 0);
            }
        }
    }
}
