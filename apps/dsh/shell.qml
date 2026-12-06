import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

// DeepSeek Harness: bảng điều khiển nhỏ cho server Web UI của DSH (`dsh web`).
// App độc lập (tiến trình Quickshell riêng, như Quantum Store): mở bằng launcher `quantum-dsh`.
// Server được dshctl.py khởi động NỀN (setsid) nên sống tiếp sau khi đóng cửa sổ này;
// trạng thái "đang chạy" xác định theo cổng, không theo file PID.
// Cấu hình: ~/.config/quantum/dsh.json   {"workspace": "…", "port": 3080, "dsh": "…", "log": "…"}
// Nhật ký:  ~/.local/state/quantum/dsh-web.log
// IPC: qs -p …/apps/dsh/shell.qml ipc call dsh open|start|stop|close|status
ShellRoot {
    id: app

    readonly property string dir: Quickshell.shellDir
    readonly property string ctl: app.dir + "/dshctl.py"
    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string confDir: (Quickshell.env("XDG_CONFIG_HOME") || app.home + "/.config") + "/quantum"
    readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || app.home + "/.local/state") + "/quantum"
    readonly property string cfgPath: app.confDir + "/dsh.json"
    readonly property string logPath: app.stateDir + "/dsh-web.log"
    readonly property string mono: "CaskaydiaCove Nerd Font Mono"
    readonly property string uiFont: "Inter"

    // ------------------------------------------------------------------ giao diện: đọc settings/colors của shell
    property var settings: ({})
    property var colors: ({})
    FileView {
        path: app.confDir + "/settings.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: { try { app.settings = JSON.parse(text()) || ({}); } catch (e) { app.settings = ({}); } }
    }
    FileView {
        path: (Quickshell.env("XDG_STATE_HOME") || app.home + "/.local/state") + "/quantum/colors.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: { try { app.colors = JSON.parse(text()) || ({}); } catch (e) { app.colors = ({}); } }
    }
    readonly property string lang: app.settings.ui?.lang === "en" ? "en" : "vi"
    function tr(vi: string, en: string): string { return app.lang === "en" ? en : vi; }

    readonly property bool dark: (app.colors.mode ?? app.settings.appearance?.mode ?? "dark") !== "light"
    readonly property color win: app.dark ? "#1c1c1e" : "#f5f5f7"
    readonly property color card: app.dark ? "#252527" : "#ffffff"
    readonly property color cardHover: app.dark ? "#2e2e31" : "#ececee"
    readonly property color fg: app.dark ? "#f2f2f4" : "#1d1d1f"
    readonly property color muted: app.dark ? "#9a9a9e" : "#6e6e73"
    readonly property color line: app.dark ? "#36363a" : "#dcdce0"
    readonly property color accent: app.settings.appearance?.accent || "#0a84ff"
    readonly property color good: "#30d158"
    readonly property color warn: "#ff9f0a"
    readonly property color danger: "#ff453a"

    // ------------------------------------------------------------------ cấu hình app (dsh.json)
    property var cfg: ({})
    FileView {
        id: cfgFile
        path: app.cfgPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { app.cfg = JSON.parse(text()) || ({}); } catch (e) { app.cfg = ({}); }
        }
        onLoadFailed: app.cfg = ({})
    }
    function expand(p): string {
        const s = String(p ?? "").trim();
        if (s === "~") return app.home;
        if (s.startsWith("~/")) return app.home + s.slice(1);
        return s;
    }
    readonly property string workspace: app.expand(app.cfg.workspace || (app.home + "/Documents/deepseek-harness"))
    readonly property int port: {
        const p = Number(app.cfg.port);
        return Number.isInteger(p) && p >= 1 && p <= 65535 ? p : 3080;
    }
    readonly property string url: "http://127.0.0.1:" + app.port
    readonly property string iconUrl: app.dir + "/../../assets/quantum-dsh.svg"

    // ------------------------------------------------------------------ trạng thái server
    property bool running: false
    property int pid: 0
    property bool busy: false           // đang start/stop (chờ dshctl trả lời)
    property bool pendingOpen: false    // start xong thì mở trình duyệt
    property bool stopArmed: false      // bấm Dừng lần 2 mới tắt server
    property string dshPath: ""
    property string authUrl: ""         // URL có launch token (chỉ biết khi server do app khởi động)
    property string err: ""
    property string toast: ""
    property string logText: ""

    function parseJson(t): var {
        try { return JSON.parse(String(t || "")); } catch (e) { return null; }
    }
    function applyStatus(o): void {
        if (!o) return;
        app.running = !!o.running;
        app.pid = o.pid ?? 0;
        app.dshPath = o.dsh ?? "";
        app.authUrl = o.url ?? "";
    }
    readonly property string openUrl: app.authUrl !== "" ? app.authUrl : app.url
    function refresh(): void {
        if (!statusProc.running) statusProc.running = true;
    }
    function refreshLog(): void {
        logFile.reload();
    }
    function openBrowser(): void {
        Quickshell.execDetached(["xdg-open", app.openUrl]);
    }
    function copyUrl(): void {
        Quickshell.execDetached(["wl-copy", app.openUrl]);
        app.toast = app.tr("Đã chép URL", "URL copied");
        toastTimer.restart();
    }
    function openFolder(): void {
        Quickshell.execDetached(["xdg-open", app.workspace]);
    }
    function startHarness(): void {
        if (app.busy) return;
        app.err = "";
        app.busy = true;
        app.pendingOpen = true;
        app.stopArmed = false;
        startProc.command = ["python3", app.ctl, "start", "--port", String(app.port), "--workspace", app.workspace];
        startProc.running = true;
    }
    // nút chính: đang chạy thì mở Web UI, chưa chạy thì khởi động rồi mở
    function openHarness(): void {
        if (app.running) app.openBrowser();
        else app.startHarness();
    }
    function stopHarness(): void {
        if (!app.running || app.busy) return;
        if (!app.stopArmed) {
            app.stopArmed = true;
            app.toast = app.tr("Bấm Dừng lần nữa để tắt server", "Click Stop again to stop the server");
            toastTimer.restart();
            armTimer.restart();
            return;
        }
        app.stopArmed = false;
        app.busy = true;
        app.err = "";
        stopProc.command = ["python3", app.ctl, "stop", "--port", String(app.port)];
        stopProc.running = true;
    }
    function clearLog(): void {
        clearProc.command = ["python3", app.ctl, "clear-log"];
        clearProc.running = true;
    }
    function commitWorkspace(): void {
        const p = String(field.text || "").trim();
        if (p === "" || p === app.workspace) { field.text = app.workspace; return; }
        saveProc.command = ["python3", app.ctl, "set-workspace", "--workspace", p];
        saveProc.running = true;
    }

    // ------------------------------------------------------------------ tiến trình
    Process {
        id: statusProc
        property string buf: ""
        command: ["python3", app.ctl, "status", "--port", String(app.port)]
        stdout: SplitParser { onRead: line => statusProc.buf = line }
        onExited: {
            const o = app.parseJson(statusProc.buf);
            statusProc.buf = "";
            app.applyStatus(o);
        }
    }
    Process {
        id: startProc
        property string buf: ""
        stdout: SplitParser { onRead: line => startProc.buf = line }
        stderr: SplitParser { onRead: line => console.warn("dshctl start:", line) }
        onExited: {
            const o = app.parseJson(startProc.buf);
            startProc.buf = "";
            app.busy = false;
            if (!o || !o.ok) {
                app.pendingOpen = false;
                app.err = (o && (o.detail || o.error)) ? (o.detail || o.error) : app.tr("Không khởi động được dsh web", "Could not start dsh web");
            } else {
                app.applyStatus(o);
                if (app.pendingOpen) { app.openBrowser(); app.pendingOpen = false; }
            }
            app.refresh();
            app.refreshLog();
        }
    }
    Process {
        id: stopProc
        property string buf: ""
        stdout: SplitParser { onRead: line => stopProc.buf = line }
        stderr: SplitParser { onRead: line => console.warn("dshctl stop:", line) }
        onExited: {
            const o = app.parseJson(stopProc.buf);
            stopProc.buf = "";
            app.busy = false;
            if (!o || !o.ok) app.err = app.tr("Server không phản hồi lệnh dừng", "The server did not answer the stop request");
            app.running = false;
            app.pid = 0;
            app.authUrl = "";
            app.refresh();
            app.refreshLog();
        }
    }
    Process {
        id: saveProc
        property string buf: ""
        stdout: SplitParser { onRead: line => saveProc.buf = line }
        onExited: {
            const o = app.parseJson(saveProc.buf);
            saveProc.buf = "";
            if (o && o.ok) {
                app.toast = app.tr("Đã lưu thư mục làm việc", "Workspace saved");
                cfgFile.reload();
                field.text = o.workspace || field.text;
            } else {
                app.err = (o && (o.detail || o.error)) ? (o.detail || o.error) : app.tr("Không lưu được thư mục", "Could not save the workspace");
                field.text = app.workspace;
            }
            toastTimer.restart();
        }
    }
    Process {
        id: clearProc
        property string buf: ""
        stdout: SplitParser { onRead: line => clearProc.buf = line }
        onExited: {
            clearProc.buf = "";
            app.logText = "";
            app.refreshLog();
        }
    }
    FileView {
        id: logFile
        path: app.logPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            // che launch token khi hiện log (token cho phép vào Web UI local; chỉ cần khi mở bằng nút)
            const clean = text().replace(/([?&]token=)[^\s&]+/g, "$1••••");
            const lines = clean.split("\n");
            app.logText = lines.length > 250 ? lines.slice(-250).join("\n") : clean;
        }
        onLoadFailed: app.logText = ""
    }

    Timer {
        id: poll
        interval: 4000
        repeat: true
        running: true
        onTriggered: app.refresh()
    }
    Timer { id: toastTimer; interval: 2200; onTriggered: app.toast = "" }
    Component.onCompleted: {
        app.refresh();
        app.refreshLog();
        if (Quickshell.env("QS_DSH_OPEN") === "1") app.openHarness();   // quantum-dsh --open
    }
    Timer { id: armTimer; interval: 4000; onTriggered: app.stopArmed = false }

    IpcHandler {
        target: "dsh"
        function open(): void { app.openHarness() }
        function start(): void { app.startHarness() }
        function stop(): void { app.stopHarness() }
        function close(): void { Qt.quit() }
        function status(): string {
            return `running=${app.running} pid=${app.pid} port=${app.port} busy=${app.busy} workspace=${app.workspace}`;
        }
    }

    // ------------------------------------------------------------------ cửa sổ
    FloatingWindow {
        id: window
        title: "DeepSeek Harness"
        visible: true
        onVisibleChanged: if (!visible) Qt.quit()
        implicitWidth: 720
        implicitHeight: 600
        minimumSize: Qt.size(560, 460)
        color: app.win

        Shortcut { sequence: "Esc"; onActivated: Qt.quit() }
        Shortcut { sequence: "Ctrl+R"; onActivated: app.refresh() }
        Shortcut { sequence: "Ctrl+O"; onActivated: app.openHarness() }

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // ====================================================== thanh tiêu đề (kéo để di chuyển)
            Item {
                Layout.fillWidth: true
                implicitHeight: 56

                DragZone { }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 12
                    z: 1

                    // nút đóng kiểu macOS
                    Rectangle {
                        width: 13; height: 13; radius: 6.5
                        color: closeMa.pressed ? "#c94b41" : closeHover.hovered ? "#ff5f57" : "#ef4f47"
                        border.color: Qt.rgba(0, 0, 0, 0.14)
                        HoverHandler { id: closeHover }
                        MouseArea {
                            id: closeMa
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Qt.quit()
                        }
                    }
                    Image {
                        source: app.iconUrl
                        sourceSize: Qt.size(48, 48)
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                    }
                    ColumnLayout {
                        spacing: 1
                        T { text: "DeepSeek Harness"; font.pixelSize: 14; font.bold: true }
                        T { text: app.tr("Web UI · dsh web", "Web UI · dsh web"); color: app.muted; font.pixelSize: 11 }
                    }
                    Item { Layout.fillWidth: true }
                    Pill { active: app.running; label: app.busy ? app.tr("Đang xử lý…", "Working…") : app.running ? app.tr("Đang chạy", "Running") : app.tr("Chưa chạy", "Stopped") }
                }

                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: app.line }
            }

            // ====================================================== nội dung
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: 16
                spacing: 12

                // ---- server
                Card {
                    Layout.fillWidth: true
                    implicitHeight: serverCol.implicitHeight + 28

                    ColumnLayout {
                        id: serverCol
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12

                            Rectangle {
                                width: 44; height: 44; radius: 12
                                color: Qt.rgba(app.accent.r, app.accent.g, app.accent.b, app.running ? 0.18 : 0.10)
                                Sym { anchors.centerIn: parent; text: "hub"; size: 24; color: app.running ? app.accent : app.muted }
                            }
                            ColumnLayout {
                                spacing: 2
                                Layout.fillWidth: true
                                T {
                                    text: app.url
                                    color: app.running ? app.accent : app.fg
                                    font.family: app.mono; font.pixelSize: 15; font.bold: true
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: app.running
                                        cursorShape: app.running ? Qt.PointingHandCursor : Qt.ArrowCursor
                                        onClicked: app.openBrowser()
                                    }
                                }
                                T {
                                    text: {
                                        const bits = [app.tr("cổng", "port") + " " + app.port];
                                        if (app.running && app.pid > 0) bits.push("PID " + app.pid);
                                        if (app.dshPath) bits.push(app.dshPath.split("/").pop());
                                        return bits.join(" · ");
                                    }
                                    color: app.muted; font.pixelSize: 11
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Btn {
                                icon: app.running ? "open_in_new" : "play_arrow"
                                label: app.running ? app.tr("Mở DeepSeek Harness", "Open DeepSeek Harness") : app.tr("Khởi động & mở", "Start & open")
                                primary: true
                                enabled: !app.busy
                                onClicked: app.openHarness()
                            }
                            Btn {
                                icon: "stop"
                                label: app.stopArmed ? app.tr("Dừng?", "Stop?") : app.tr("Dừng", "Stop")
                                danger: true
                                enabled: app.running && !app.busy
                                onClicked: app.stopHarness()
                            }
                            Item { Layout.fillWidth: true }
                            Btn { icon: "content_copy"; label: app.tr("Chép URL", "Copy URL"); enabled: app.running; onClicked: app.copyUrl() }
                            Btn { icon: "folder_open"; label: app.tr("Thư mục", "Folder"); onClicked: app.openFolder() }
                        }

                        T {
                            visible: app.err !== ""
                            Layout.fillWidth: true
                            text: app.err
                            color: app.danger
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                        T {
                            visible: app.running && app.authUrl === ""
                            Layout.fillWidth: true
                            text: app.tr("URL không kèm token (server khởi động từ nơi khác) — trình duyệt đã đăng nhập vẫn mở được; nếu bị 401, hãy mở URL in trong terminal hoặc cho app khởi động lại server.",
                                         "The URL has no token (the server was started elsewhere) — a browser already signed in still opens it; on 401, use the URL printed in the terminal or let this app restart the server.")
                            color: app.muted
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                        T {
                            visible: app.err === "" && !app.dshPath
                            Layout.fillWidth: true
                            text: app.tr("Không thấy lệnh dsh — cài bằng: npm i -g @deepseek-ai/dsh", "The dsh command was not found — install it: npm i -g @deepseek-ai/dsh")
                            color: app.warn
                            font.pixelSize: 11
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // ---- thư mục làm việc
                Card {
                    Layout.fillWidth: true
                    implicitHeight: wsCol.implicitHeight + 28
                    ColumnLayout {
                        id: wsCol
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 8
                        T { text: app.tr("Thư mục làm việc", "Working directory"); color: app.muted; font.pixelSize: 11; font.bold: true }
                        Field {
                            id: field
                            Layout.fillWidth: true
                            text: app.workspace
                            placeholder: app.home + "/Documents/deepseek-harness"
                            onAccepted: app.commitWorkspace()
                        }
                        T {
                            Layout.fillWidth: true
                            text: app.tr("dsh web chạy trong thư mục này; Web UI dùng nó làm điểm bắt đầu khi bạn chọn workspace.",
                                         "dsh web runs in this directory; the Web UI starts here when you choose a workspace.")
                            color: app.muted; font.pixelSize: 11; wrapMode: Text.Wrap
                        }
                    }
                }

                // ---- nhật ký server
                Card {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: 120

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            T { text: app.tr("Nhật ký server", "Server log"); color: app.muted; font.pixelSize: 11; font.bold: true }
                            Item { Layout.fillWidth: true }
                            T { text: app.logPath; color: app.muted; font.pixelSize: 10; font.family: app.mono; elide: Text.ElideMiddle; Layout.maximumWidth: 300 }
                            Btn { icon: "delete_sweep"; label: app.tr("Xoá", "Clear"); small: true; onClicked: app.clearLog() }
                        }
                        LogView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                        }
                    }
                }
            }

            // ====================================================== chân trang
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                color: "transparent"
                T {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    verticalAlignment: Text.AlignVCenter
                    text: app.tr("Server chạy nền (setsid) — đóng cửa sổ này không tắt server.",
                                 "The server runs detached (setsid) — closing this window does not stop it.")
                    color: app.muted
                    font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }
        }

        // thông báo nhỏ (đã chép, đã lưu, bấm Dừng lần nữa…)
        Rectangle {
            id: toastBox
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 38
            z: 20
            visible: app.toast !== ""
            opacity: visible ? 1 : 0
            implicitWidth: toastTxt.implicitWidth + 26
            implicitHeight: 30
            radius: 15
            color: app.dark ? "#3a3a3d" : "#2c2c2e"
            T {
                id: toastTxt
                anchors.centerIn: parent
                text: app.toast
                color: "#fff"
                font.pixelSize: 11
            }
            Behavior on opacity { NumberAnimation { duration: 140 } }
        }

    }

    // ------------------------------------------------------------------ thành phần
    // vùng kéo cửa sổ kiểu thanh tiêu đề (Wayland: nhờ compositor di chuyển)
    component DragZone: MouseArea {
        id: dz
        anchors.fill: parent
        property point p0
        onPressed: m => p0 = Qt.point(m.x, m.y)
        onPositionChanged: m => { if (pressed && Math.abs(m.x - p0.x) + Math.abs(m.y - p0.y) > 6) dz.Window.window.startSystemMove(); }
    }
    component T: Text {
        color: app.fg
        font.family: app.uiFont
        font.pixelSize: 12
        textFormat: Text.PlainText
    }
    component Sym: Text {
        property int size: 16
        font.family: "Material Symbols Rounded"
        font.pixelSize: size
        color: app.fg
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
    component Pill: Rectangle {
        id: pill
        property bool active: false
        property string label: ""
        implicitWidth: pillRow.implicitWidth + 20
        implicitHeight: 24
        radius: 12
        color: pill.active ? Qt.rgba(app.good.r, app.good.g, app.good.b, 0.16)
                           : Qt.rgba(app.muted.r, app.muted.g, app.muted.b, 0.14)
        RowLayout {
            id: pillRow
            anchors.centerIn: parent
            spacing: 6
            Rectangle {
                width: 7; height: 7; radius: 3.5
                color: pill.active ? app.good : app.muted
            }
            T { text: pill.label; font.pixelSize: 11; color: pill.active ? app.good : app.muted }
        }
    }
    component Card: Rectangle {
        radius: 12
        color: app.card
        border.width: 1
        border.color: app.line
    }
    component Btn: Rectangle {
        id: b
        property string label: ""
        property string icon: ""
        property bool primary: false
        property bool danger: false
        property bool small: false
        signal clicked()
        implicitHeight: b.small ? 24 : 32
        implicitWidth: bRow.implicitWidth + (b.small ? 18 : 24)
        radius: b.small ? 7 : 9
        opacity: b.enabled ? 1 : 0.4
        color: {
            if (b.primary) return b.danger ? app.danger : app.accent;
            if (b.danger) return Qt.rgba(app.danger.r, app.danger.g, app.danger.b, bHover.hovered ? 0.22 : 0.12);
            return bHover.hovered ? app.cardHover : "transparent";
        }
        border.width: b.primary ? 0 : 1
        border.color: b.danger ? Qt.rgba(app.danger.r, app.danger.g, app.danger.b, 0.45) : app.line
        HoverHandler { id: bHover }
        MouseArea {
            anchors.fill: parent
            enabled: b.enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: b.clicked()
        }
        RowLayout {
            id: bRow
            anchors.centerIn: parent
            spacing: 6
            Sym {
                visible: b.icon !== ""
                text: b.icon
                size: b.small ? 13 : 16
                color: b.primary ? "#fff" : b.danger ? app.danger : app.fg
            }
            T {
                visible: b.label !== ""
                text: b.label
                font.pixelSize: b.small ? 11 : 12
                font.bold: b.primary
                color: b.primary ? "#fff" : b.danger ? app.danger : app.fg
            }
        }
    }
    component Field: Rectangle {
        id: f
        property alias text: input.text
        property string placeholder: ""
        signal accepted()
        implicitHeight: 34
        radius: 8
        color: app.dark ? "#1b1b1d" : "#f2f2f4"
        border.width: 1
        border.color: input.activeFocus ? app.accent : app.line
        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: TextInput.AlignVCenter
            color: app.fg
            selectionColor: Qt.rgba(app.accent.r, app.accent.g, app.accent.b, 0.35)
            selectedTextColor: app.fg
            font.family: app.mono
            font.pixelSize: 12
            clip: true
            selectByMouse: true
            activeFocusOnTab: true
            onAccepted: f.accepted()
        }
        T {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            verticalAlignment: Text.AlignVCenter
            visible: input.text === ""
            text: f.placeholder
            color: app.muted
            font.pixelSize: 12
            font.family: app.mono
            elide: Text.ElideRight
        }
    }
    component LogView: Rectangle {
        id: lv
        color: app.dark ? "#151517" : "#f7f7f9"
        radius: 8
        border.width: 1
        border.color: app.line
        clip: true
        Flickable {
            id: flick
            anchors.fill: parent
            anchors.margins: 10
            contentWidth: width
            contentHeight: logTxt.paintedHeight
            boundsBehavior: Flickable.StopAtBounds
            Text {
                id: logTxt
                width: flick.width
                text: app.logText !== "" ? app.logText : app.tr("(chưa có nhật ký — server chưa được khởi động từ app này)", "(no log yet — the server has not been started from this app)")
                color: app.muted
                opacity: app.logText !== "" ? 1 : 0.7
                font.family: app.mono
                font.pixelSize: 11
                wrapMode: Text.WrapAnywhere
                textFormat: Text.PlainText
                onPaintedHeightChanged: flick.contentY = Math.max(0, flick.contentHeight - flick.height)
            }
        }
    }
}
