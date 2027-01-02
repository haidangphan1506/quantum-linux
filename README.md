# Quantum Shell (Caelestia)

Desktop shell viết bằng [Quickshell](https://quickshell.org) (QML) cho **Hyprland** trên **Arch Linux**:
thanh menu kiểu macOS + dock, Spotlight, Launchpad, Mission Control (overview), control center,
màn hình khoá (PAM), thông báo, OSD, screensaver, bộ chuyển cửa sổ Alt+Tab, hiệu ứng genie, trang
*Personalize* (màu, bar, dock, âm thanh, ngôn ngữ…), cùng các app phụ
(Task Manager, Store, Learn).

## Cài đặt nhanh

```bash
git clone https://github.com/haidangphan1506/quantum-linux.git
cd quantum-linux
./install.sh          # thêm --yes để không bị hỏi, --dry-run để xem trước
```

`install.sh` (chạy bằng user thường, tự gọi `sudo`):

1. cài ~55 gói từ repo chính thức (hyprland, quickshell, Qt6, pipewire, iwd, bluez, kitty, **fish**, eza, starship, zoxide, cliphist, grim…);
2. cài font **Material Symbols Rounded** từ AUR (`ttf-material-symbols-variable-git`; dùng **paru**, tự cài `paru-bin` nếu chưa có; bỏ qua bằng `--no-aur`);
3. **gói còn thiếu cho Arch**: XWayland, openssh, mesa + driver GPU tự phát hiện (Intel/AMD/NVIDIA), gvfs/tumbler/thunar-volman/archive cho Thunar, font Nerd cho `eza --icons`, ripgrep, base-devel, `hyprlauncher`/`hyprshutdown` (Super+R / Super+M).
4. **gói bổ sung (chỉ cài cái còn thiếu)**: `blueman`, nhóm `fcitx5-im` + `fcitx5-unikey`, `htop`, `btop`, `pavucontrol`, `unzip`, `docker` + `docker-compose` (bật dịch vụ, thêm user vào nhóm `docker`), `lazygit`, `lazydocker`, `bun` (repo → AUR `bun-bin` → bun.sh), `opencode-ai` (qua `bun install -g`). Gói không có trong repo chính sẽ thử AUR. Bỏ qua cả nhóm bằng `--no-extras`;
5. bật dịch vụ iwd + systemd-networkd + systemd-resolved (thay NetworkManager), bluetooth, upower, power-profiles-daemon, pipewire;
6. liên kết repo vào `~/.config/quickshell/caelestia` (và bí danh `quantum`), launcher vào `~/.local/bin`, `.desktop` + icon vào `~/.local/share`;
7. **chép cấu hình vào hệ thống** (từ `config/`): `~/.config/hypr` (Hyprland Lua), `fish`, `Thunar`, `pavucontrol.ini`, `kitty/kitty.conf` (`shell /usr/bin/fish`), `xfce4/helpers.rc` (terminal = kitty). Thư mục/file đã tồn tại và khác sẽ được sao lưu thành `<tên>.bak-<ngày>`. Cuối cùng đặt **fish làm shell mặc định** (`chsh`).

Tuỳ chọn: `--yes`, `--dry-run`, `--no-aur`, `--no-hypr` (không đụng `~/.config/hypr`), `--no-dotfiles` (không chép fish/Thunar/kitty…), `--no-extras`, `--no-voice` (không cài bộ giọng nói của trợ lý).

Sau khi cài: đăng xuất/đăng nhập lại (nhóm `docker`, shell fish), chạy `fcitx5-configtool` để thêm bộ gõ Unikey.

## Chạy

| Tình huống | Lệnh |
|---|---|
| Từ TTY | `Hyprland` (đăng nhập bằng user thường) |
| Đang trong Hyprland | `qs -c caelestia` (xem log: `qs -c caelestia log`) |
| Chạy thử không cần cài | `qs -p /đường/dẫn/quantum-linux` |
| Nạp lại sau khi sửa | tự hot-reload; hoặc `pkill qs; qs -c caelestia -d` |

Cấu hình Hyprland nằm ở `config/hypr/` (`hyprland.lua` nạp các module trong `hyprlands/`; phím tắt trong `variable.lua`).

### Phím tắt chính (`config/hypr/variable.lua`)

**Terminal (kitty chạy fish): `Super+Enter`, `Super+Q`, `Ctrl+Alt+T`**; `Super+Shift+Enter` mở terminal chạy btop · `Super+Q` mở terminal · `Super+C` copy · `Super+V` paste · `Super+X` đóng app đang focus ·
 `Super+E` file manager · `Super+Space`/`Super+R` Spotlight · tap `Super` Launchpad · `Super+Shift+R` quay toàn màn hình · `Super+Alt+R` quay vùng chọn (bấm lại để dừng, lưu ở `~/Videos/Recordings`) · `Super+Shift+V` lịch sử clipboard · `Ctrl+Shift+Esc` Activity Monitor ·
**`Super+D` trợ lý giọng nói** · `Super+Shift+D` trợ lý đọc báo cáo hằng ngày · `Super+A` control center · `Super+Shift+X` menu phiên · `Super+L` khoá · `Super+W` hình nền ·
`Super+I` Personalize · `Super+Shift+V` clipboard · `Super+S` chụp vùng · `Alt+Tab` chuyển cửa sổ ·
`Ctrl+Shift+Esc` Task Manager · `Super+1..0` workspace · cử chỉ 3/4 ngón (touchpad).
Mọi thứ đều đi qua IPC: `qs -c caelestia ipc call <target> <hàm>` (xem `grep -rn IpcHandler .`).

### Giống macOS (mới)

| Tính năng | Cách dùng |
|---|---|
| Tự khoá, tắt màn hình, tự ngủ, khoá trước khi ngủ | Cài đặt → Màn hình khoá (mặc định: khoá sau 15 phút, tắt màn hình sau 20 phút, không tự ngủ) |
| Spotlight: tính toán, đổi đơn vị (`10 km to mi`), tìm file, tìm web | `Super+Space` |
| Trung tâm thông báo | bấm đồng hồ hoặc `Super+N` |
| Chọn loa / tai nghe nhanh | `Super+A` → bấm dòng "Âm lượng" |
| Bảng emoji · nhận chữ trong ảnh · thu phóng | `Super+Ctrl+Space` · `Super+Shift+T` · `Super+Alt+=` / `-` |
| File trên desktop, widget, góc nóng | Cài đặt → Màn hình nền & Dock |
| Desktop: kéo thả (vào thư mục), khoanh chọn nhiều file, kéo widget, menu chuột phải (thư mục mới, dán, đổi hình nền) | trực tiếp trên desktop |
| Tiện ích (widget) như macOS: thêm từ gallery (bấm hoặc kéo ra), kéo để xếp theo lưới; chuột phải để sửa, đổi cỡ, xoá | chuột phải trên desktop → Sửa tiện ích |
| Desktop, bàn phím: đổi tên · thùng rác · xem nhanh · sao chép/cắt/dán | `Enter` · `Delete` · `Space` · `Ctrl+C/X/V` |
| Độ phân giải, tần số quét, vị trí màn hình | Cài đặt → Màn hình |
| Thời gian sử dụng (mặc định tắt), Trợ năng, Quyền riêng tư | thanh bên Cài đặt |
| Người dùng, Chia sẻ (SSH, LocalSend, KDE Connect), Sao lưu | Cài đặt → Hệ thống |
| Màn hình đăng nhập | `./install.sh --greeter` |

Đã cài từ trước: chạy lại `./install.sh` để có gói mới, và chép `config/hypr` sang `~/.config/hypr` để có phím tắt mới.
Chưa có: menu thật của ứng dụng trên thanh menu, cài đặt Ethernet/VPN, máy in, tường lửa.

### Trợ lý giọng nói

Bấm `Super+D` rồi nói tiếng Việt; trợ lý trả lời thành tiếng, có phụ đề và linh vật diễn theo. Cùng phím đó: đang nghe thì
gửi luôn, đang nói thì ngắt. Cũng gõ chữ được trong khung. Câu sau nhớ câu trước; nghỉ 10 phút thì bắt đầu cuộc mới.

`install.sh` hỏi rồi cài luôn. Cài riêng (tải khoảng 130 MB model, không cần GPU; chạy lại được để cài tiếp phần còn thiếu):

```bash
scripts/assistant-setup.sh
```

**Rảnh tay**

- **Gọi tên:** bật nút hình tai trong khung, trong Personalize → Trợ lý (hoặc `... ipc call assistant wake`), rồi nói "Trợ lý ơi, …" hoặc chỉ "Trợ lý ơi" và đợi
  đáp. Mặc định tắt vì micro phải mở suốt. Mọi lời không có câu gọi bị bỏ ngay trên máy, không ghi và không gửi. Tự nghỉ khi khoá
  màn hình hoặc pin từ 20% trở xuống.
- **Chen ngang:** đang nghe trả lời mà nói một câu thì trợ lý im và nghe câu mới. Nói "thôi", "dừng lại đi" để dừng hẳn. Hơn một giây
  đầu mỗi câu trả lời chưa chen được (bộ khử vọng đang học tiếng loa); lúc đó dùng `Super+D`. TV hoặc người khác nói gần micro cũng
  có thể làm trợ lý im; tắt được trong Personalize → Trợ lý.
- Khử vọng là `pipewire -c apps/assistant/echo.conf`, chỉ chạy trong lúc trợ lý nói, không đụng cấu hình PipeWire của máy.
- **Tên và lời chào:** trợ lý tên Alex và gọi bạn là Hải. Bấm phím hay nút micro lúc bắt đầu cuộc nói chuyện thì Alex chào
  trước rồi mới nghe. Đổi tên ở khoá `botName`, `userName` trong mục `assistant` của file cài đặt. Gọi được bằng "Trợ lý ơi", "Này Alex" hoặc "Alex ơi". Hai câu có tên Alex kém
  chắc hơn vì bộ nghe chỉ biết tiếng Việt. Xem máy chép giọng bạn thành gì:
  `~/.local/share/quantum/assistant/venv/bin/python apps/assistant/wake-check.py`.
- **Hội thoại liên tục:** trả lời xong một câu bạn nói (bấm phím, gọi tên hay chen ngang) thì nghe tiếp, khoảng 7 giây không ai
  nói thì nghỉ. Nói "thôi" để dừng. Câu gõ chữ không mở micro. Tắt trong Personalize → Trợ lý; khi đã tắt, trợ lý chỉ tự nghe
  tiếp lúc nó hỏi lại trong chế độ rảnh tay.
- Gọi tên ngay khoảnh khắc trợ lý vừa nói xong có thể bị hụt, vì micro đang đổi chế độ: đợi một nhịp rồi gọi lại.

**Điều khiển máy**

| Làm ngay | Phải bấm xác nhận trong khung | Không bao giờ |
|---|---|---|
| âm lượng, độ sáng, nhạc (kể cả mở bài theo tên), mở ứng dụng đã cài, mở bảng và trang cài đặt, chế độ tối, ánh sáng đêm, không làm phiền, bật wifi/bluetooth, xem giờ, pin, thời tiết | khoá màn hình, tắt wifi, tắt bluetooth, chế độ trò chơi | đọc hay xoá file, chạy lệnh, tắt máy |

Nói "mở bài …" thì trợ lý tìm trên YouTube và phát tiếng của kết quả đầu tiên bằng `mpv` + `yt-dlp` (install.sh cài sẵn; cài
tay: `sudo pacman -S mpv mpv-mpris yt-dlp`). Nói "tạm dừng", "phát tiếp", "tắt nhạc" để điều khiển. Sau khi mở nhạc trợ lý không
tự nghe tiếp. Không phát được thì thường do `yt-dlp` cũ: cập nhật gói.

Claude chỉ thấy danh sách trong `apps/assistant/actions.py`; `services/AssistantActions.qml` kiểm tra lại từng lời gọi rồi mới làm.
Khi bạn hỏi tình trạng máy, kết quả (tên mạng wifi, thiết bị bluetooth, tên bài đang phát…) được gửi tới Claude để trả lời; hỏi thời tiết
thì vị trí lấy theo IP như `services/Weather`. Tắt hẳn quyền này, chọn model, tốc độ đọc, gọi tên: **Personalize → Trợ lý**.

**Cần biết**

- Cần lệnh `claude` (Claude Code) đã đăng nhập. Trợ lý dùng chung giới hạn 5 giờ / 7 ngày với Claude Code.
- Nghe và đọc chạy trên máy (sherpa-onnx), âm thanh không ghi ra đĩa và không gửi đi. **Phần chữ nghe được thì gửi tới Claude**, và
  Claude Code lưu bản ghi trong `~/.claude/projects` như mọi phiên khác.
- Có đèn báo cam trên thanh mỗi khi micro mở (hình tai: chỉ chờ gọi tên); bấm vào để đóng. Khoá màn hình là đóng.
- Từ tiếng Anh hay bị nghe sai (vd. "Firefox"); phụ đề cho biết máy đã nghe thành gì.
- Cài Quantum Shell từ trước: chép dòng `assistant toggle` trong `config/hypr/variable.lua` sang `~/.config/hypr/variable.lua`.
- IPC: `qs -c caelestia ipc call assistant toggle | ask "câu hỏi" | stop | wake | status`.
- Mã: `apps/assistant/voiced.py` (nghe, hỏi, đọc) + `actions.py` (công cụ cho Claude) ↔ `services/Assistant.qml` ↔ `modules/assistant/`.
- Giọng đọc: Piper `vais1000`, huấn luyện từ bộ dữ liệu VAIS-1000 (CC BY 4.0). Model nghe `zipformer-vi` tải từ trang phát hành của
  sherpa-onnx, gói không kèm giấy phép nên repo không chép lại.

### Linh vật desktop

Một linh vật nổi trên desktop (`modules/buddy/`): kéo để đổi chỗ, click để vuốt ve, chuột phải mở menu
(đổi nhân vật, vẫy chào, cho ăn, đi ngủ, ẩn). App toàn màn hình sẽ che nó.

| Nhân vật | `id` | Hành vi riêng |
|---|---|---|
| Mochi | `mochi` | linh vật mặc định |
| Mây | `may` | bay lơ lửng; mưa, tuyết, nắng, trăng theo thời tiết (dùng `services/Weather`, định vị theo IP hoặc thành phố đã chọn) |
| Đốm | `dom` | cháy to theo tải CPU |
| Bít | `bit` | báo pin yếu, sạc, số thông báo, bản cập nhật |
| Mướp | `muop` | nhìn và đuổi theo con trỏ (`hyprctl cursorpos`), ngủ cuộn tròn |
| Nấm | `nam` | nhắc nghỉ mắt mỗi 20 phút, uống nước mỗi 45 phút |

Lựa chọn và vị trí lưu ở `~/.config/quantum/buddy.json`. IPC: `qs -c caelestia ipc call buddy toggle`,
`... buddy character muop`. Bản Mochi chạy trong terminal: `python3 scripts/terminal-buddy.py`.

## Motty (SSH client)

`scripts/motty-setup.sh` build Motty từ source kèm patch nút cửa sổ bên trái và launcher chạy qua
XWayland (bản Wayland native không nhận click ngoài vùng 1440×900). Chạy sau `install.sh`; xem trước
bằng `--dry-run`. Host và mật khẩu không nằm trong repo: xuất file `.mottybak` ở
**Settings → Backup & sync** và cất riêng trước khi cài lại máy.

## Cấu trúc

| Thư mục | Nội dung |
|---|---|
| `shell.qml` | điểm vào: Splash → nạp lười toàn bộ desktop |
| `modules/` | từng thành phần giao diện (bar, dock, lock, launcher [clipboard + Spotlight], launchpad, overview, personalize…) |
| `services/` | singleton: Settings, Theme, Audio, Net, Bt, Wm (cửa sổ), Updates, Weather, I18n… |
| `components/` | widget dùng chung |
| `apps/` | app Quickshell độc lập (`activitymonitor`, `store`, `learn`) và trợ lý giọng nói `assistant` |
| `config/` | cấu hình chép vào `~/.config`: `hypr/` (Lua + hàm `cael_*` trong `hyprlands/minimize.lua`), `fish/`, `Thunar/`, `pavucontrol.ini` |
| `pam/` | cấu hình PAM cho màn hình khoá |
| `scripts/`, `rust/`, `tools/idle` | thu thập mức dùng Claude Code, phát hiện idle → screensaver, cầu nối Wi-Fi với iwd |

Cấu hình người dùng lưu ở `~/.config/quantum/settings.json`, màu ở `~/.local/state/quantum/colors.json`.

## Review source — các điểm cần biết

**Phụ thuộc ngoài repo (chưa có trong source này).** Shell gọi một số lệnh `quantum-*` thuộc bản Quantum Linux đầy đủ.
Chúng *không* có ở đây nên khi chạy riêng, các tính năng liên quan sẽ không hoạt động (shell vẫn chạy, chỉ ghi lỗi vào log):

| Lệnh thiếu | Ảnh hưởng |
|---|---|
| `quantum-theme` | không sinh `colors.json` → dùng bảng màu mặc định; đổi màu/chế độ game trong Personalize không áp dụng ra GTK/Hyprland |
| `quantum-update`, hook `quantum-reboot.hook` | nút cập nhật hệ thống / nhắc khởi động lại |
| `quantum-center`, `quantum-display`, `quantum-files` | Trung tâm cài đặt, ánh sáng ban đêm/gamma, trình quản lý file được ghim sẵn trên dock |

Mặc định dock ghim `quantum-files`, `quantum-center` nên các ô này sẽ trống cho tới khi bạn đổi ghim trong Personalize → Dock (hoặc sửa `dock.pinned` trong `settings.json`).

**Cấu hình Hyprland (`config/hypr`).** Lấy từ repo `ARCH-LINUX-SYSTEM/hyprland` và đã review/sửa:
- đường dẫn cứng `/home/user/...` → `$HOME` (file manager tự rơi về `thunar` nếu không có `thunar-themed`; `CAELESTIA_WALLPAPERS_DIR`);
- `Super+E` bị gán trùng (file manager *và* `caelestia:settings`) → settings chuyển sang `Super+Shift+E`;
- `caelth` (bộ đổi profile) và CLI `caelestia` không bắt buộc: thiếu thì gọi thẳng `qs -c caelestia ipc call …` / `qs -c caelestia -d`;
- thêm `monitor` mặc định cho màn hình ngoài (trước chỉ có `eDP-1`), bỏ rule `epic-mouse-v1` mẫu thừa; autostart thêm `cliphist`, `blueman-applet`, polkit agent;
- các plugin `hyprbars.so` / `cael-minimize.so` là tuỳ chọn (không có thì bỏ qua, nhưng nút "_" của app như Brave sẽ không thu nhỏ được).
- Cú pháp Lua của mọi file đã được nạp thử với Hyprland API giả; **chưa chạy trên Hyprland thật**.

**fish.** Sửa: `ssh-agent` chỉ khởi động ở shell tương tác (trước đây sinh agent thừa mỗi lần chạy script), bỏ cờ `--apple-use-keychain` (chỉ macOS), `alias gc 'git commitm'`/`gpd 'git pulld…'` (lệnh không tồn tại) → `git commit`/`git pull`, bỏ `alias ps "podman ps"` (đè lệnh `ps`; thay bằng `dps` = docker ps), `TERMINAL` = `kitty` (trước là `fish`, vốn là shell chứ không phải terminal). Thêm alias `lg`, `lzd`.

Không đưa vào repo: `herdr-app/` (có telemetry id cá nhân), `mimeapps.list` (trỏ tới Brave và `cael-quicklook` chưa có), `fish_variables` (trạng thái máy, chứa đường dẫn user cũ) và các file `.bak`.

**Yêu cầu Hyprland ≥ 0.55.** Cú pháp `hl.dsp.*` / `hyprctl eval` chỉ có từ khi Hyprland chuyển sang cấu hình Lua. `hyprland.conf` kiểu cũ không dùng được.

**Nhất quán, dọn dẹp:**
- Code gọi `qs -c caelestia` nhưng một số comment ghi `qs -c quantum` và "Wayfire" (di sản từ bản trước). Installer tạo cả hai tên cấu hình để không lệch.
- `shell.qml` ghim icon theme `MacTahoe` (AUR `mactahoe-icon-theme`, `install.sh` đã tự cài) → icon app trên dock giống macOS; nếu chưa cài sẽ dùng fallback Adwaita.
- Các chuỗi giao diện trộn Tây Ban Nha/Việt (`i18n/strings.json` là từ điển chung) — chủ ý, không phải lỗi.
- Weather gọi `ipapi.co` / `open-meteo.com` (xác định vị trí theo IP khi chưa chọn thành phố) — lưu ý riêng tư.
- Python (`scripts/*.py`, `collector.py`) và `keybinds.sh` qua kiểm tra cú pháp; chưa có test tự động nào trong repo.
- `scripts/keybinds.sh` đọc `~/.config/hypr/variable.lua` — nay đã khớp vì installer chép file này.

## Xử lý sự cố

- **Icon hiện ô vuông** → thiếu font: `fc-list | grep -i "Material Symbols"`; cài `ttf-material-symbols-variable-git`.
- **`qs: config not found`** → kiểm tra `ls -l ~/.config/quickshell/`.
- **Không khoá được màn hình** → cần `pam/password.conf` (đi kèm repo) và `pam_unix` (có sẵn).
- **Không có wifi/bluetooth** → `systemctl status iwd systemd-networkd bluetooth`; Wi-Fi cần `~/.local/lib/quantum/quantum-helper` (chạy `scripts/rust-install.sh`).
- **Trước khi đẩy code** → chạy `tools/check.sh` (fmt, clippy, test, cú pháp QML); CI trên GitHub chạy đúng script này.
- **Sửa code trong `rust/` mà shell không đổi** → chạy `scripts/rust-install.sh`. Shell có đang phải dùng script Python dự phòng không: `journalctl --user -t quantum`. Trạng thái daemon: `systemctl --user status quantumd`.
- **Lỗi QML khi khởi động** → `qs -c caelestia log`; đảm bảo `qt6-quick3d`, `qt6-5compat`, `qt6-multimedia` đã cài.

## Giấy phép

Xem [LICENSE](LICENSE).
