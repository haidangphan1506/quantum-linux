pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import qs.services

// Những việc trợ lý được làm trên máy, khớp với danh sách trong apps/assistant/actions.py.
// run() trả về một trong ba dạng:
//   "chữ"                    đã làm xong; chữ là kết quả để Claude báo lại
//   { confirm: "…", run }    phải hỏi người dùng trước, đồng ý thì gọi run() (trả về chữ)
//   { poll }                 phải đợi: gọi poll() tới khi nó trả về chữ
// Tham số đến từ Claude nên luôn kiểm tra lại ở đây; không ghép chúng vào lệnh shell nào.
Singleton {
    id: root

    readonly property var player: Mpris.players.values.find(p => p.isPlaying) ?? Mpris.players.values[0] ?? null

    function run(name: string, args: var): var {
        switch (name) {
        case "status": return status();
        case "weather": return weather();
        case "volume": return volume(args);
        case "brightness": return brightness(args);
        case "media": return media(args.action);
        case "play_music": return playMusic(String(args.query ?? ""));
        case "open_app": return openApp(String(args.name ?? ""));
        case "open_panel": return openPanel(args.panel);
        case "open_settings":
            Shell.personalizePage(String(args.page));
            return "Đã mở.";
        case "switch": return toggle(args.target, args.on === true);
        case "lock_screen":
            return { confirm: I18n.t("¿Bloquear la pantalla?"), run: () => { Shell.lock(); return "Đã khoá."; } };
        }
        return "Không có công cụ này.";
    }

    function percent(v: real): string { return Math.round(v * 100) + "%"; }

    function status(): string {
        const now = new Date(), b = UPower.displayDevice, out = [];
        out.push("Bây giờ: " + Qt.locale("vi_VN").toString(now, "HH:mm, dddd, d MMMM yyyy"));
        out.push(b?.isLaptopBattery ? "pin " + percent(b.percentage) + (UPower.onBattery ? ", không sạc" : ", đang cắm sạc") : "máy không có pin");
        out.push(Audio.muted ? "loa đang tắt tiếng" : "âm lượng " + percent(Audio.volume));
        if (Brightness.available)
            out.push("độ sáng " + percent(Brightness.value));
        out.push("wifi " + (!Net.wifiEnabled ? "đang tắt" : Net.connectedName ? "nối với " + Net.connectedName : "chưa nối mạng nào"));
        out.push("bluetooth " + (!Bt.enabled ? "đang tắt" : Bt.connected.length ? "nối với " + Bt.connected.map(d => d.name).join(", ") : "bật, chưa nối thiết bị"));
        if (player)
            out.push((player.isPlaying ? "đang phát: " : "đang tạm dừng: ") + [player.trackTitle, player.trackArtist].filter(x => x).join(" - ").slice(0, 100));
        out.push(Notifs.count + " thông báo, " + Updates.count + " bản cập nhật");
        return out.join(". ") + ".";
    }

    function weather(): var {
        const text = () => Weather.ready && Date.now() - Weather.updated < 40 * 60 * 1000
            ? `${Weather.text}, ${Math.round(Weather.temp)} độ C, cảm giác như ${Math.round(Weather.feels)}; hôm nay từ ${Math.round(Weather.low)} đến ${Math.round(Weather.high)} độ.` : "";
        Weather.refresh();
        return text() || { poll: text };
    }

    // mức mới 0..1 từ { percent } hoặc { change }; -1 nếu tham số sai
    function level(args: var, now: real): real {
        const v = Number.isFinite(args.percent) ? args.percent / 100 : Number.isFinite(args.change) ? now + args.change / 100 : -1;
        return v < 0 && !Number.isFinite(args.change) ? -1 : Math.max(0, Math.min(1, v));
    }

    function volume(args: var): string {
        if (!Audio.ready)
            return "Không thấy loa nào.";
        if (typeof args.mute === "boolean") {
            if (Audio.muted !== args.mute)
                Audio.toggleMute();
            return args.mute ? "Đã tắt tiếng." : "Đã bật tiếng.";
        }
        const v = level(args, Audio.volume);
        if (v < 0)
            return "Thiếu mức âm lượng.";
        Audio.setVolume(v);
        return "Âm lượng giờ là " + percent(v) + ".";
    }

    function brightness(args: var): string {
        if (!Brightness.available)
            return "Máy này không chỉnh được độ sáng.";
        const v = level(args, Brightness.value);
        if (v < 0)
            return "Thiếu mức độ sáng.";
        Brightness.set(Math.max(0.05, v));      // đừng để màn hình tối hẳn
        return "Độ sáng giờ là " + percent(Math.max(0.05, v)) + ".";
    }

    // Nhạc do trợ lý mở: một tiến trình mpv chỉ phát tiếng, shell tự giữ để tắt hay đổi bài.
    // Tạm dừng, tiếp tục đi qua MPRIS như mọi trình phát khác (gói mpv-mpris).
    Process {
        id: music
        property string title: ""
        property int code: 0            // mã thoát, 0 là chưa lỗi
        property var next: null         // lệnh chờ chạy khi bài cũ tắt xong
        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith("QPLAY:") && !music.next)
                    music.title = line.slice(6, 106);
            }
        }
        onExited: exitCode => {
            if (next) {
                command = next;
                next = null;
                running = true;
            } else {
                code = exitCode;
            }
        }
    }

    // Từ khoá đến từ Claude: đi vào mpv như một tham số riêng ("$1"), shell không diễn giải nó.
    function playMusic(query: string): var {
        const q = query.replace(/[\x00-\x1f]/g, " ").trim().slice(0, 100);
        if (!q)
            return "Thiếu tên bài.";
        const cmd = ["sh", "-c",
            "command -v mpv >/dev/null && command -v yt-dlp >/dev/null || exit 127; " +
            "exec mpv --no-video --quiet --ytdl-format=bestaudio/best --term-playing-msg='QPLAY:${media-title}' -- \"$1\"",
            "sh", "ytdl://ytsearch1:" + q];
        music.title = "";
        music.code = 0;
        if (music.running) {
            music.next = cmd;
            music.running = false;
        } else {
            music.command = cmd;
            music.running = true;
        }
        let waits = 0;
        return {
            poll: () => {
                if (music.title)
                    return "Đang phát: " + music.title;
                if (music.code === 127)
                    return "Máy chưa cài mpv hoặc yt-dlp.";
                if (music.code !== 0)
                    return "Không phát được: kiểm tra mạng hoặc cập nhật yt-dlp.";
                return ++waits >= 25 ? "Đang tải bài, vài giây nữa sẽ phát." : "";
            }
        };
    }

    function media(action: string): string {
        if (action === "stop" && music.running) {
            music.next = null;
            music.running = false;
            return "Đã tắt nhạc.";
        }
        const p = player;
        if (!p)
            return "Không có nhạc hay video nào đang mở.";
        if (action === "play" && p.canPlay) p.play();
        else if (action === "pause" && p.canPause) p.pause();
        else if (action === "next" && p.canGoNext) p.next();
        else if (action === "previous" && p.canGoPrevious) p.previous();
        else if (action === "stop" && p.canControl) p.stop();
        else return "Trình phát này không làm được việc đó.";
        return "Đã làm.";
    }

    // La búsqueda va por quantumd y llega asíncrona: se devuelve {poll} hasta tener la respuesta
    function openApp(name: string): var {
        const q = Apps.normalize(name.trim());
        // Apps.search tìm cả trong mô tả; ở đây chỉ nhận khi khớp tên hoặc loại, để không mở nhầm
        // (đầu một từ, hoặc nằm giữa từ nếu đủ dài)
        const fits = s => (" " + Apps.normalize(s)).includes(" " + q) || (q.length >= 4 && Apps.normalize(s).includes(q));
        let found = null;
        if (q) Apps.search(name, r => { found = r; });
        else found = [];
        return { poll: () => {
            if (found === null) return "";
            const hit = found.find(a => fits(a.name)) ?? found.find(a => fits(a.genericName));
            if (!hit)
                return "Không thấy ứng dụng này. Đang có: " + Apps.all.map(a => a.name).slice(0, 80).join(", ") + ".";
            Apps.launch(hit);
            return "Đã mở " + hit.name + ".";
        } };
    }

    function openPanel(panel: string): string {
        switch (panel) {
        case "wifi": Shell.openWifi(); break;
        case "bluetooth": Shell.openBluetooth(); break;
        case "control_center": Shell.closeAll(); Shell.controlCenterOpen = true; break;
        case "clipboard": Shell.closeAll(); Shell.clipboardOpen = true; break;
        case "wallpapers": Shell.closeAll(); Shell.wallpapersOpen = true; break;
        case "launchpad": Shell.launchpadRequest("open"); break;
        case "overview": Shell.overviewRequest("open"); break;
        case "activity_monitor": if (!Shell.activityOpen) Shell.toggleActivity(); break;
        case "store": Shell.openStore("", ""); break;
        default: return "Không có mục này.";
        }
        return "Đã mở.";
    }

    function toggle(target: string, on: bool): var {
        const done = on ? "Đã bật." : "Đã tắt.";
        switch (target) {
        case "dark_mode": Settings.set("appearance", "mode", on ? "dark" : "light"); return done;
        case "night_light": Settings.set("display", "nightLight", on); return done;
        case "do_not_disturb": Settings.set("notifications", "dnd", on); return done;
        case "wifi":
            if (Net.wifiEnabled === on) return on ? "Wifi đang bật sẵn." : "Wifi đang tắt sẵn.";
            if (on) { Net.toggleWifi(); return done; }
            return { confirm: I18n.t("¿Apagar el Wi-Fi? El asistente se quedará sin conexión."), run: () => { Net.toggleWifi(); return done; } };
        case "bluetooth":
            if (!Bt.available) return "Máy không có bluetooth.";
            if (Bt.enabled === on) return on ? "Bluetooth đang bật sẵn." : "Bluetooth đang tắt sẵn.";
            if (on) { Bt.toggle(); return done; }
            return { confirm: I18n.t("¿Apagar el Bluetooth? Se desconectarán los auriculares y otros dispositivos."), run: () => { Bt.toggle(); return done; } };
        case "game_mode":
            return { confirm: on ? I18n.t("¿Activar el modo juego? Quita las animaciones y los efectos.") : I18n.t("¿Desactivar el modo juego?"),
                     run: () => { Shell.setGameMode(on); return done; } };
        }
        return "Không có chế độ này.";
    }
}
