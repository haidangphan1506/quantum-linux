import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pam
import Quickshell.Io
import qs.services

// Lock screen (secure Wayland protocol + PAM).
Scope {
    id: root

    property string password: ""
    // on typing again, the error notice is cleared
    onPasswordChanged: if (password.length && error) error = ""
    property bool busy: false
    property string error: ""
    // exit animation: the screen says goodbye and only then unlocks
    property bool leaving: false
    property bool success: false

    Timer {
        id: demo
        property string left: ""
        interval: 110; repeat: true
        onTriggered: {
            if (!left.length) { stop(); return; }
            root.password += left.charAt(0);
            left = left.substring(1);
        }
    }
    Timer {
        id: leaveTimer
        interval: 650
        onTriggered: {
            if (root.previewOpen) root.previewOpen = false;
            else lock.locked = false;
            root.leaving = false;
            root.success = false;
        }
    }
    function leave(): void {
        if (leaving) return;
        leaving = true;
        if (success) Sounds.play("unlock");
        leaveTimer.start();
    }

    function tryUnlock(): void {
        if (busy || password === "")
            return;
        busy = true;
        error = "";
        pam.start();
    }

    Connections {
        target: Shell
        function onLockRequested() {
            root.password = "";
            root.error = "";
            root.leaving = false;
            lock.locked = true;
            Sounds.play("lock");
        }
    }

    PamContext {
        id: pam
        configDirectory: Quickshell.shellDir + "/pam"
        config: "password.conf"

        onPamMessage: {
            if (responseRequired)
                respond(root.password);
        }
        onCompleted: result => {
            root.busy = false;
            if (result === PamResult.Success) {
                root.success = true;
                root.password = "";
                root.leave();
            } else {
                root.error = I18n.t("Wrong password");
                root.password = "";
                Sounds.play("error");
            }
        }
        onError: {
            root.busy = false;
            root.error = I18n.t("Could not verify the password");
        }
    }

    WlSessionLock {
        id: lock

        WlSessionLockSurface {
            color: Theme.surface
            LockSurface { anchors.fill: parent; lock: root }
        }
    }

    // Preview (Personalize → Lock): the same screen on a normal layer,
    // without locking the session. Closed with Esc or Enter.
    property bool previewOpen: false
    LazyLoader {
        active: root.previewOpen
        PanelWindow {
            screen: Wm.screen
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quantum-lock-preview"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            color: Theme.surface
            LockSurface { anchors.fill: parent; lock: root; preview: true; onClosePreview: { root.password = ""; root.leave(); } }
        }
    }

    IpcHandler {
        target: "lock"
        function lock(): void { Shell.lock(); }
        function preview(): void { root.previewOpen = true; Sounds.play("lock"); }
        function closePreview(): void { root.leave(); }
        // preview only (for videos and tests): types letters one at a time
        function demoType(text: string): void {
            if (!root.previewOpen) return;
            demo.left = text;
            demo.start();
        }
        function demoError(): void { if (root.previewOpen) { root.password = ""; root.error = ""; root.error = I18n.t("Wrong password"); Sounds.play("error"); } }
        function demoUnlock(): void { if (root.previewOpen) { root.success = true; root.password = ""; root.leave(); } }
    }
}
