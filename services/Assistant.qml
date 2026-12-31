pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.services

// Trợ lý giọng nói. Việc nặng (nghe, hỏi Claude, đọc) nằm ở apps/assistant/voiced.py; ở đây chỉ giữ
// trạng thái cho giao diện và gửi lệnh. Tiến trình đó chỉ mở khi dùng lần đầu, tự thoát sau 10 phút nghỉ;
// bật gọi tên thì nó chạy suốt để chờ câu «Trợ lý ơi».
// IPC: qs -c caelestia ipc call assistant toggle | ask "câu hỏi" | report | stop | wake | status
Singleton {
    id: root

    property bool open: false               // khung trò chuyện đang hiện
    property string state: "idle"           // idle | listening | thinking | speaking
    property real level: 0                  // độ to 0..1 của micro hoặc của giọng đọc
    property string error: ""               // mã lỗi, xem errorText()
    readonly property bool busy: state !== "idle"
    readonly property bool listening: state === "listening"
    property bool micOpen: false            // micro đang mở, tính cả lúc chờ gọi tên
    // chờ gọi tên: tạm nghỉ khi khoá màn hình hoặc pin yếu
    readonly property bool lowBattery: UPower.onBattery && (UPower.displayDevice?.isLaptopBattery ?? false) && UPower.displayDevice.percentage <= 0.2
    readonly property bool waking: Settings.assistant.wake && !Shell.locked && !lowBattery
    readonly property alias messages: log
    signal answered

    ListModel { id: log }              // { mine: bool, body: string }
    property bool _replying: false          // dòng cuối đang được viết tiếp

    readonly property string label: state === "listening" ? I18n.t("Te escucho…")
        : state === "thinking" ? I18n.t("Pensando…") : state === "speaking" ? I18n.t("Hablando") : Settings.assistant.botName || I18n.t("Asistente de Quantum")

    // ------------------------------------------------------------- điều khiển
    // Một phím cho mọi việc: nghỉ -> nghe; đang nghe -> gửi luôn; đang nghĩ hoặc nói -> ngắt
    function toggle(): void {
        if (state === "listening")
            send({ cmd: "finish" });
        else if (busy)
            stop();
        else
            listen();
    }

    function show(): void { open = true; }

    function listen(): void {
        open = true;
        error = "";
        _replying = false;
        send({ cmd: "listen" });
    }

    function stop(): void {
        if (proc.running)
            send({ cmd: "stop" });
        _replying = false;
    }

    function setWake(on: bool): void {
        _crashes = 0;
        error = "";
        setOption("wake", on);
    }
    // onWakingChanged: _sync()        // TẠM TẮT trợ lý
    // Component.onCompleted: _sync()  // TẠM TẮT trợ lý
    function _sync(): void {
        if (proc.running || waking)
            send(_config());
    }

    function close(): void {
        stop();
        open = false;
    }

    function ask(text: string): void {
        if (!text.trim())
            return;
        open = true;
        error = "";
        _add(true, text.trim());
        send({ cmd: "text", text: text });
    }

    // Báo cáo hằng ngày: phím Super+Shift+D (IPC report).
    readonly property string reportAsk: "Đọc cho mình báo cáo hằng ngày của máy"
    readonly property string reportAgain: "Đọc lại báo cáo hằng ngày vừa rồi"

    // Phím Super+Shift+D: đọc lại báo cáo đã có trong cuộc trò chuyện; chưa có thì lập báo cáo mới.
    // Trợ lý quên cuộc trò chuyện sau 10 phút nghỉ, nên khi đọc lại thì gửi kèm nguyên văn báo cáo đang hiện.
    function report(): void {
        let at = -1;
        for (let i = 0; i < log.count; i++)
            if (log.get(i).mine && log.get(i).body === reportAsk)
                at = i;
        const answer = at >= 0 && at + 1 < log.count && !log.get(at + 1).mine ? log.get(at + 1).body.trim() : "";
        if (!answer) {
            ask(reportAsk);
            return;
        }
        open = true;
        error = "";
        _add(true, reportAgain);
        send({ cmd: "text", text: "Đọc nguyên văn đoạn báo cáo dưới đây cho mình, giữ đúng nội dung, không kiểm tra lại máy: " + answer });
    }

    // hỏi lại câu gần nhất sau khi lỗi
    function retry(): void {
        for (let i = messages.count - 1; i >= 0; i--) {
            if (messages.get(i).mine) {
                const text = messages.get(i).body;
                messages.remove(i, messages.count - i);
                ask(text);
                return;
            }
        }
        listen();
    }

    function reset(): void {
        if (proc.running)
            send({ cmd: "reset" });
        messages.clear();
        error = "";
        _replying = false;
    }

    function setOption(key: string, value: var): void {
        Settings.set("assistant", key, value);
        if (key === "model" || key === "actions")
            messages.clear();       // đổi những thứ này là bắt đầu cuộc mới
        _sync();
    }

    function install(): void {
        Quickshell.execDetached(["kitty", "--title", I18n.t("Asistente de Quantum"), "--hold", Quickshell.shellDir + "/scripts/assistant-setup.sh"]);
        if (proc.running)
            proc.signal(15);        // lần sau mở lại với bộ giọng nói vừa cài
        error = "";
    }

    function errorText(code: string): string {
        switch (code) {
        case "no-voice": return I18n.t("Falta instalar las voces. Puedes escribir mientras tanto.");
        case "no-mic": return I18n.t("No encuentro ningún micrófono.");
        case "mic-muted": return I18n.t("El micrófono está silenciado.");
        case "no-speaker": return I18n.t("No puedo reproducir sonido.");
        case "no-claude": return I18n.t("Falta el comando claude en este equipo.");
        case "no-login": return I18n.t("Inicia sesión en Claude: abre una terminal y ejecuta claude.");
        case "limit": return I18n.t("Se agotó el límite de uso de Claude. Prueba más tarde.");
        case "offline": return I18n.t("Sin conexión con Claude.");
        case "crash": return I18n.t("El asistente se cerró inesperadamente.");
        }
        return I18n.t("Algo salió mal.");
    }

    // ------------------------------------------------------------- tiến trình
    // Claude nhờ làm một việc (apps/assistant/actions.py). Việc cần hỏi thì hiện nút xác nhận trong khung:
    // chỉ nhận bấm chuột, không nhận giọng nói, để TV hay người khác không đồng ý thay được.
    property var confirm: null              // { id, text, run }
    function answer(yes: bool): void {
        const c = confirm;
        confirm = null;
        if (c)
            _result(c.id, yes ? c.run() : "Người dùng không đồng ý.");
    }
    function _result(id: int, text: string): void { send({ cmd: "result", id: id, text: text }); }
    function _action(id: int, name: string, args: var): void {
        let r;
        try {
            r = Settings.assistant.actions ? AssistantActions.run(name, args) : "Chưa bật quyền điều khiển máy.";
        } catch (e) {
            console.warn("assistant:", name, e);
            r = "Không làm được.";
        }
        if (typeof r === "string") {
            _result(id, r);
        } else if (r.confirm) {
            confirm = { id: id, text: r.confirm, run: r.run };
            open = true;
            send({ cmd: "say", text: "Bạn bấm xác nhận giúp mình nhé." });
        } else {
            poll.start_(id, r.poll);
        }
    }
    // việc phải đợi (thời tiết): hỏi lại mỗi 0,3 giây, tối đa 9 giây
    Timer {
        id: poll
        property int req: 0
        property int left: 0
        property var ask: null
        interval: 300
        repeat: true
        function start_(id: int, fn: var): void { req = id; ask = fn; left = 30; restart(); }
        onTriggered: {
            const text = ask() || (--left <= 0 ? "Chưa lấy được, thử lại sau." : "");
            if (text) {
                stop();
                root._result(req, text);
            }
        }
    }

    property var _queue: []
    property int _crashes: 0
    Timer { id: restart; interval: 3000; onTriggered: root._sync() }

    function _config(): var {
        const s = Settings.assistant;
        return { cmd: "config", model: s.model, voice: s.voice, speed: s.speed, wake: waking, barge: s.barge, follow: s.follow, actions: s.actions, botName: s.botName, userName: s.userName };
    }

    function send(o: var): void {
        if (proc.running && proc.started_) {
            proc.write(JSON.stringify(o) + "\n");
            return;
        }
        _queue.push(o);
        proc.running = true;
    }

    function _add(mine: bool, body: string): void {
        messages.append({ mine: mine, body: body });
        if (messages.count > 60)
            messages.remove(0, messages.count - 60);
        _replying = !mine;
    }

    function _handle(line: string): void {
        let d;
        try { d = JSON.parse(line); } catch (e) { return; }
        switch (d.event) {
        case "state":
            state = d.state;
            if (busy)
                _crashes = 0;
            level = 0;
            break;
        case "level":
            level = d.v;
            break;
        case "action":
            _action(d.id, d.name, d.args);
            break;
        case "action-cancel":
            if (confirm?.id === d.id)
                confirm = null;
            if (poll.req === d.id)
                poll.stop();
            break;
        case "mic":
            micOpen = d.open;
            break;
        case "called":      // vừa được gọi tên
            open = true;
            error = "";
            break;
        case "forgot":      // nghỉ lâu, Claude đã quên cuộc này
            log.clear();
            break;
        case "heard":
            open = true;
            error = "";
            _add(true, d.text);
            break;
        case "delta":
            if (_replying)
                messages.setProperty(messages.count - 1, "body", messages.get(messages.count - 1).body + d.text);
            else
                _add(false, d.text);
            break;
        case "done":
            _replying = false;
            answered();
            break;
        case "error":
            console.warn("assistant:", d.code, d.detail ?? "");
            _replying = false;
            error = d.code;
            open = true;
            if (d.code === "no-voice" && Settings.assistant.wake)
                Settings.set("assistant", "wake", false);
            break;
        }
    }

    Process {
        id: proc
        property bool started_: false
        command: [Quickshell.shellDir + "/apps/assistant/quantum-assistant"]
        stdinEnabled: true
        stdout: SplitParser { onRead: line => root._handle(line) }
        stderr: SplitParser { onRead: line => console.warn("assistant:", line) }
        onStarted: {
            started_ = true;
            const q = root._queue;
            root._queue = [];
            for (const o of [root._config(), ...q])
                write(JSON.stringify(o) + "\n");
        }
        onExited: code => {
            started_ = false;
            // chết giữa lúc đang làm việc mới là lỗi; tự nghỉ hoặc bị install() tắt thì thôi
            if (root.busy && code !== 0)
                root.error = "crash";
            if (code === 0)
                log.clear();        // Claude cũng đã quên cuộc này
            root._replying = false;
            root._queue = [];
            root.state = "idle";
            root.level = 0;
            root.micOpen = false;
            root.confirm = null;
            poll.stop();
            if (root.waking && ++root._crashes <= 3)
                restart.start();
        }
    }

    // khoá màn hình: đóng micro và im ngay
    Connections {
        target: Shell
        function onLockRequested() { root.close(); }
    }

    IpcHandler {
        target: "assistant"
        function toggle(): void { root.toggle(); }
        function show(): void { root.show(); }
        function stop(): void { root.close(); }
        function ask(text: string): void { root.ask(text); }
        function report(): void { root.report(); }
        function wake(): void { root.setWake(!Settings.assistant.wake); }
        function status(): string { return (root.error && !root.busy ? "error:" + root.error : root.state) + (root.micOpen ? " mic" : ""); }
    }
}
