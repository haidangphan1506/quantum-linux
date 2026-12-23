pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Claude Code usage for the bar: current session (context, cost…), % used of the
// 5 h and 7 day windows (statusLine → scripts/claude-statusline.py) and, as a fallback,
// tokens from local logs (scripts/claude-usage.py). Only queries while shown.
Singleton {
    id: root

    property bool active: false
    property bool ready: false
    property var session: null
    property var limits: null          // { five_hour: { used, resets }, seven_day: { … } } o null
    property int sessions5h: 0
    property real cost5h: 0
    property var block: ({ active: false, reset: 0, start: 0, burn_per_h: 0, tokens: 0, msgs: 0, input: 0, output: 0, cache_write: 0, cache_read: 0 })
    property var week: ({ start: 0, tokens: 0, msgs: 0, input: 0, output: 0, cache_write: 0, cache_read: 0, daily: [0, 0, 0, 0, 0, 0, 0], models: [] })
    // tokens and messages since the last daily reset (04:00)
    property var since4: ({ start: 0, tokens: 0, msgs: 0, input: 0, output: 0, cache_write: 0, cache_read: 0, models: [] })
    // last prompt cache use (epoch s) and its TTL (s); last = 0 if unknown
    property var cache: ({ last: 0, ttl: 300 })

    // Seconds of cache left from "now" (epoch s), or -1 if unknown
    function cacheLeft(now: real): real {
        if (!cache.last) return -1;
        return Math.max(0, cache.last + cache.ttl - now);
    }

    // 4 min 32 s / 45 s
    function fmtCountdown(s: real): string {
        if (s < 0) return "—";
        const m = Math.floor(s / 60), r = Math.floor(s % 60);
        return m > 0 ? m + " min " + String(r).padStart(2, "0") + " s" : r + " s";
    }

    // Duration of each limit window (s)
    function windowSecs(key: string): real {
        return key === "seven_day" ? 7 * 86400 : 5 * 3600;
    }

    // Fraction (0-1) already elapsed of a limit's window, or -1 if unknown
    function elapsed(key: string, now: real): real {
        const r = limits?.[key]?.resets ?? 0;
        if (!r || r <= now) return -1;
        return Math.min(1, Math.max(0, 1 - (r - now) / windowSecs(key)));
    }

    // % that will have been used at reset if the same pace continues, or -1
    function projected(key: string, now: real): real {
        const u = used(key), e = elapsed(key, now);
        return u >= 0 && e >= 0.05 ? u / e : -1;
    }

    // Reset time: "14:00" if today, otherwise "Tue 14:00"
    function resetAt(epoch: real): string {
        if (!epoch) return "";
        const d = new Date(epoch * 1000), n = new Date();
        const hm = String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");
        return d.toDateString() === n.toDateString() ? hm : I18n.weekdaysShort[(d.getDay() + 6) % 7] + " " + hm;
    }

    // Percentage left of a limit (0-100), or -1 if unknown
    function left(key: string): real {
        const l = limits?.[key];
        return l && l.used != null ? Math.max(0, 100 - l.used) : -1;
    }

    // Percentage already used of a limit (0-100), or -1 if unknown
    function used(key: string): real {
        const l = limits?.[key];
        return l && l.used != null ? Math.min(100, Math.max(0, l.used)) : -1;
    }

    // Time (HH:mm) at which a limit was read, or "" if unknown
    function readAt(key: string): string {
        const r = limits?.[key]?.read ?? 0;
        if (!r) return "";
        const d = new Date(r * 1000);
        return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");
    }

    // Percentage of context used in the current session, or -1
    readonly property real ctxPct: session?.ctx_pct ?? -1

    // 1,2 M / 845 k / 912
    function fmtTokens(n: real): string {
        if (n >= 1e6) return (n / 1e6).toFixed(n >= 1e7 ? 0 : 1).replace(".", ",") + " M";
        if (n >= 1e3) return Math.round(n / 1e3) + " k";
        return String(Math.round(n));
    }

    // Time until an instant (epoch s): "2 h 14 min", "3 d 4 h"
    function until(epoch: real, now: real): string {
        if (!epoch) return "";
        const s = Math.max(0, epoch - now);
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
        if (d > 0) return d + " " + I18n.t("d") + " " + h + " " + I18n.t("h");
        return (h > 0 ? h + " " + I18n.t("h") + " " : "") + m + " " + I18n.t("min");
    }

    // 3 h 12 min → "3 h 12 min"; session duration in ms
    function fmtDuration(ms: real): string {
        if (!ms) return "";
        const m = Math.floor(ms / 60000);
        return m >= 60 ? Math.floor(m / 60) + " " + I18n.t("h") + " " + (m % 60) + " " + I18n.t("min") : m + " " + I18n.t("min");
    }

    Timer {
        interval: 20000
        repeat: true
        running: root.active
        triggeredOnStart: true
        onTriggered: if (!proc.running) proc.running = true
    }

    Process {
        id: proc
        command: ["python3", Quickshell.shellDir + "/scripts/claude-usage.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text);
                    root.session = d.session;
                    root.limits = d.limits;
                    root.sessions5h = d.sessions_5h ?? 0;
                    root.cost5h = d.cost_5h ?? 0;
                    root.block = d.block ?? root.block;
                    root.week = d.week ?? root.week;
                    root.cache = d.cache ?? root.cache;
                    root.since4 = d.since4 ?? root.since4;
                    root.ready = true;
                } catch (e) {
                    root.ready = false;
                }
            }
        }
    }
}
