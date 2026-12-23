pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// System sounds (made for Quantum, in assets/sounds). Played with
// pw-play (PipeWire). Enabled, adjusted or turned off in Personalize → Sounds.
Singleton {
    id: root

    readonly property bool enabled: Settings.sounds.enabled
    readonly property real volume: Settings.sounds.volume
    readonly property string dir: Quickshell.shellDir + "/assets/sounds/"

    // Sound styles (made for Quantum, branding/sounds): "quantum" is the original
    readonly property var packs: [
        { id: "quantum", name: "Quantum", desc: I18n.t("Soft glass bells. The classic."), icon: "blur_on" },
        { id: "cristal", name: I18n.t("Crystal"), desc: I18n.t("Bright, clear little chimes."), icon: "diamond" },
        { id: "zen", name: "Zen", desc: I18n.t("Kalimba and wood: calm and soft."), icon: "spa" },
        { id: "espacial", name: I18n.t("Space"), desc: I18n.t("Echoing synths, like in outer space."), icon: "rocket_launch" },
        { id: "minimo", name: I18n.t("Minimal"), desc: I18n.t("Short taps you barely notice."), icon: "radio_button_unchecked" },
        { id: "burbujas", name: I18n.t("Bubbles"), desc: I18n.t("Water bubbles, fun."), icon: "bubble_chart" },
        { id: "piano", name: "Piano", desc: I18n.t("Piano notes."), icon: "piano" },
        { id: "synthwave", name: "Synthwave", desc: I18n.t("Eighties and energetic."), icon: "graphic_eq" },
    ]
    function file(pack: string, name: string): string {
        return dir + (pack && pack !== "quantum" ? pack + "/" : "") + name + ".oga";
    }

    // Preview of a style (welcome, Personalize): only one at a time. Tapping the
    // same style again stops it; tapping another cuts the previous and starts the new one.
    property string previewing: ""
    property string _pending: ""
    function preview(pack: string): void {
        if (previewing === pack && previewProc.running) { _pending = ""; previewProc.signal(15); return; }
        _pending = pack;
        if (previewProc.running) previewProc.signal(15);      // when finished, the pending one starts
        else _startPending();
    }
    function _startPending(): void {
        if (!_pending) return;
        previewing = _pending;
        previewProc.command = ["pw-play", "--volume", String(Math.max(0.3, Math.min(1, volume))), file(_pending, "preview")];
        _pending = "";
        previewProc.running = true;
    }
    function stopPreview(): void { _pending = ""; if (previewProc.running) previewProc.signal(15); }
    Process {
        id: previewProc
        onExited: { root.previewing = ""; root._startPending(); }
    }

    // name: startup | volume | toggle-on | toggle-off | click | notification | lock | unlock | screenshot
    //       error (wrong password) | error-network (network/Bluetooth failed) | error-service (a service went down)
    //       warning (notice without breaking anything) | recovered (a service works again)
    function play(name: string): void {
        if (!enabled && name !== "test") return;
        if (name === "test") name = "notification";
        if (name === "startup" && !Settings.sounds.startup) return;
        // do not stack the same sound many times (e.g. when moving the volume)
        const now = Date.now();
        if (now - (_last[name] ?? 0) < 70) return;
        _last[name] = now;
        Quickshell.execDetached(["pw-play", "--volume", String(Math.max(0, Math.min(1, volume))),
                                 file(Settings.sounds.pack, name)]);
    }
    property var _last: ({})

    // System toast for a problem or a recovery. Sent as "Quantum": Notifs does not
    // play it again (the error sound above already plays).
    function toast(title: string, body: string, icon: string): void {
        Quickshell.execDetached(["notify-send", "-a", "Quantum", "-i", icon || "dialog-information", title, body]);
    }

}
