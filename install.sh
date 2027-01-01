#!/usr/bin/env bash
# Quantum Shell (Caelestia) - trình cài đặt cho Arch Linux.
# Cài gói, font, cấu hình Hyprland (Lua) và liên kết shell vào ~/.config/quickshell/caelestia.
#
#   ./install.sh              cài đặt bình thường
#   ./install.sh --yes        không hỏi xác nhận (pacman --noconfirm)
#   ./install.sh --no-aur     bỏ qua gói AUR (font Material Symbols sẽ phải tự cài)
#   ./install.sh --dry-run    chỉ in ra việc sẽ làm
#   ./install.sh --no-hypr    không đụng tới ~/.config/hypr
#   ./install.sh --no-extras  bỏ qua gói dev (docker, lazygit, bun, opencode...)
#   ./install.sh --no-dotfiles không chép config fish/Thunar/pavucontrol/kitty
#   ./install.sh --no-voice   không cài bộ giọng nói của trợ lý (tải khoảng 130 MB)
#   ./install.sh --greeter    thêm màn hình đăng nhập (greetd + tuigreet); mặc định không đụng
set -euo pipefail

REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/quantum"
BIN="$HOME/.local/bin"
USER="${USER:-$(id -un)}"
STAMP="$(date +%Y%m%d-%H%M%S)"

YES=0 AUR=1 DRY=0 HYPR=1 EXTRAS=1 DOTS=1 VOICE=1 GREETER=0
for a in "$@"; do
  case "$a" in
    -y|--yes) YES=1 ;;
    --no-aur) AUR=0 ;;
    --dry-run) DRY=1 ;;
    --no-hypr) HYPR=0 ;;
    --no-extras) EXTRAS=0 ;;
    --no-dotfiles) DOTS=0 ;;
    --no-voice) VOICE=0 ;;
    --greeter) GREETER=1 ;;
    -h|--help) sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Tuỳ chọn không hợp lệ: $a" >&2; exit 2 ;;
  esac
done

c() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
w() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
run() { if ((DRY)); then printf '  (dry-run) %s\n' "$*"; else "$@"; fi; }

# ---------- kiểm tra môi trường ----------
[[ $EUID -ne 0 ]] || die "Đừng chạy bằng root/sudo. Script sẽ tự gọi sudo khi cần."
[[ -r /etc/arch-release ]] || die "Script này chỉ dành cho Arch Linux (hoặc dẫn xuất có pacman)."
command -v pacman >/dev/null || die "Không tìm thấy pacman."
command -v sudo >/dev/null || die "Cần cài sudo trước (pacman -S sudo)."
[[ -f "$REPO/shell.qml" ]] || die "Không thấy shell.qml trong $REPO - chạy script từ thư mục source."

PAC=(sudo pacman -S --needed); ((YES)) && PAC+=(--noconfirm)

# ---------- gói từ repo chính thức ----------
PKGS=(
  # compositor + shell
  hyprland quickshell xdg-desktop-portal-hyprland xdg-desktop-portal-gtk polkit-kde-agent
  # Qt6 mà các module QML import (Quick3D cho agentviz3d/agentoffice, Multimedia cho wallpaper động)
  qt6-declarative qt6-5compat qt6-multimedia qt6-quick3d qt6-svg qt6-wayland qt6-shadertools
  # âm thanh, mạng, bluetooth, nguồn
  pipewire pipewire-pulse pipewire-alsa wireplumber libpulse swh-plugins   # swh: limiter cho sink Boost/Mono
  iwd bluez bluez-utils blueman
  upower power-profiles-daemon brightnessctl
  # trợ lý phát nhạc theo tên bài (mpv-mpris: để tạm dừng, chuyển bài)
  mpv mpv-mpris yt-dlp
  # công cụ shell gọi trực tiếp
  kitty cliphist wl-clipboard grim slurp playerctl libnotify jq curl git python
  nodejs   # backend của Quantum Learn (chạy shell mô phỏng của khoá học)
  pacman-contrib fastfetch ffmpeg xdg-utils
  rust   # build backend rust/ (quantum-helper, quantumd, quantumctl)
  # ứng dụng + font
  fish eza starship zoxide direnv swappy thunar exo xdg-user-dirs
  # thiếu trước đây: XWayland (app X11), ssh-agent (fish dùng), driver GPU/vulkan, Thunar (mount/ảnh thu nhỏ/nén), font có icon cho eza
  xorg-xwayland openssh pciutils mesa gvfs gvfs-mtp tumbler thunar-volman thunar-archive-plugin file-roller
  ttf-jetbrains-mono-nerd ripgrep base-devel less man-db bluez-obex
  nautilus firefox inter-font ttf-jetbrains-mono noto-fonts noto-fonts-emoji
  # tìm file trong Spotlight, bảng emoji, nhận chữ trong ảnh, sao lưu, đọc màn hình, chia sẻ với điện thoại
  fd gnome-characters tesseract tesseract-data-eng tesseract-data-vie rsync orca kdeconnect
)
# bỏ qua tên gói không còn trong repo (Arch hay đổi tên/gộp gói) thay vì để pacman huỷ cả lượt cài
OK_PKGS=() BAD_PKGS=()
for p in "${PKGS[@]}"; do
  if pacman -Si "$p" >/dev/null 2>&1 || pacman -Sg "$p" >/dev/null 2>&1; then OK_PKGS+=("$p"); else BAD_PKGS+=("$p"); fi
done
((${#BAD_PKGS[@]})) && w "Không có trong repo (bỏ qua): ${BAD_PKGS[*]}"
c "Cài gói từ repo chính thức (${#OK_PKGS[@]} gói)"
run "${PAC[@]}" "${OK_PKGS[@]}"

# ---------- gói AUR ----------
# Dùng paru. Material Symbols Rounded: font icon bắt buộc (Theme.iconFont).
# hyprlauncher (Super+R) và hyprshutdown (Super+M) nếu chưa có trong repo chính.
AUR_PKGS=(ttf-material-symbols-variable-git mactahoe-icon-theme localsend-bin)   # mactahoe: icon theme kiểu macOS (shell.qml ghim sẵn)
aur_helper() { command -v paru >/dev/null && echo paru; }
if ((AUR)); then
  H="$(aur_helper || true)"
  if [[ -z "$H" ]]; then
    c "Chưa có paru - cài paru-bin từ AUR"
    if ((DRY)); then echo "  (dry-run) git clone https://aur.archlinux.org/paru-bin.git && makepkg -si"
    else
      sudo pacman -S --needed --noconfirm base-devel git
      tmp="$(mktemp -d)"; git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
      (cd "$tmp/paru-bin" && makepkg -si --noconfirm); rm -rf "$tmp"; H=paru
    fi
  fi
  c "Cài gói AUR: ${AUR_PKGS[*]}"
  A=("${H:-paru}" -S --needed); ((YES)) && A+=(--noconfirm)
  run "${A[@]}" "${AUR_PKGS[@]}" || w "Cài AUR thất bại - icon trên shell sẽ hiện ô vuông cho tới khi có font 'Material Symbols Rounded'."
else
  w "Bỏ qua AUR: tự cài font 'Material Symbols Rounded' (ttf-material-symbols-variable-git)."
fi

# ---------- backend Rust ----------
c "Build backend Rust, cài vào ~/.local/lib/quantum và bật quantumd"
if command -v cargo >/dev/null || ((DRY)); then
  RUST_ARGS=(); ((DRY)) && RUST_ARGS=(--dry-run)
  "$REPO/scripts/rust-install.sh" "${RUST_ARGS[@]}" || w "Build hoặc cài backend Rust lỗi - shell tạm dùng script Python, riêng Wi-Fi và số đo CPU, RAM, mạng sẽ không hoạt động."
else
  w "Không có cargo - shell tạm dùng script Python, riêng Wi-Fi và số đo CPU, RAM, mạng sẽ không hoạt động."
fi

# ---------- dịch vụ systemd ----------
# Wi-Fi do iwd quản lý (services/Net.qml), IP do systemd-networkd cấp, DNS do systemd-resolved.
# Chỉ được một trình quản lý giữ card Wi-Fi: máy đang dùng NetworkManager thì chuyển ở lần khởi
# động sau (không --now) để không rớt mạng giữa lúc cài.
c "Mạng: iwd + systemd-networkd + systemd-resolved"
if ! grep -qsE '^(Type=wlan|Name=wl)' /etc/systemd/network/*.network; then
  if ((DRY)); then echo "  (dry-run) tạo /etc/systemd/network/25-quantum.network"
  else printf '[Match]\nType=ether wlan\nKind=!*\n\n[Network]\nDHCP=yes\n' | sudo tee /etc/systemd/network/25-quantum.network >/dev/null; fi
fi
if systemctl is-active -q NetworkManager.service || systemctl is-enabled -q NetworkManager.service 2>/dev/null; then
  NET_NOW=()
  w "Đang dùng NetworkManager: sẽ chuyển sang iwd sau khi khởi động lại. Mật khẩu Wi-Fi đã lưu KHÔNG được chuyển, hãy nhập lại trong Cài đặt → Wi-Fi."
else NET_NOW=(--now); fi
NET_OK=1
for s in iwd systemd-networkd systemd-resolved; do
  run sudo systemctl enable "${NET_NOW[@]}" "$s.service" || { NET_OK=0; w "Không bật được $s.service (bị mask? sudo systemctl unmask $s.service)"; }
done
if ((NET_OK)); then
  # chỉ tắt cái cũ khi cái mới đã bật được, tránh khởi động lại mà không có mạng
  for s in NetworkManager wpa_supplicant; do
    systemctl is-enabled -q "$s.service" 2>/dev/null && { run sudo systemctl disable "$s.service" || true; }
  done
  [[ "$(readlink /etc/resolv.conf)" == *systemd/resolve/* ]] || ((${#NET_NOW[@]} == 0)) \
    || run sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
  ((${#NET_NOW[@]})) || w "Sau khi khởi động lại, nếu không phân giải được tên miền: sudo ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf"
fi

c "Bật dịch vụ: bluetooth, upower, power-profiles-daemon"
for s in bluetooth upower power-profiles-daemon; do
  run sudo systemctl enable --now "$s.service" || w "Không bật được $s.service"
done
run systemctl --user enable --now pipewire.service pipewire-pulse.service wireplumber.service || true

# ---------- liên kết shell vào quickshell ----------
c "Liên kết shell: $CFG/quickshell/caelestia -> $REPO"
run mkdir -p "$CFG/quickshell" "$STATE" "$BIN" "$CFG/quantum"
link() { # link <đích> <đường dẫn liên kết>
  local target="$1" dest="$2"
  if [[ -L "$dest" ]]; then run ln -sfn "$target" "$dest"
  elif [[ -e "$dest" ]]; then w "Sao lưu $dest -> $dest.bak-$STAMP"; run mv "$dest" "$dest.bak-$STAMP"; run ln -s "$target" "$dest"
  else run ln -s "$target" "$dest"; fi
}
link "$REPO" "$CFG/quickshell/caelestia"
link "$REPO" "$CFG/quickshell/quantum"        # bí danh: một số comment/tài liệu dùng "qs -c quantum"

# launcher cho các app phụ + .desktop (Wm.qml tra icon/tên qua DesktopEntries)
link "$REPO/apps/agentoffice/claude-agentoffice" "$BIN/claude-agentoffice"
link "$REPO/apps/agentviz3d/claude-agentviz3d" "$BIN/claude-agentviz3d"
link "$REPO/apps/agenthq/claude-agenthq" "$BIN/claude-agenthq"
link "$REPO/apps/store/quantum-store" "$BIN/quantum-store"
link "$REPO/apps/learn/quantum-learn" "$BIN/quantum-learn"
link "$REPO/apps/vpsdash/quantum-vps" "$BIN/quantum-vps"
# quantum-vps-helper (chạy root qua sudo) KHÔNG link vào $BIN và KHÔNG tự cài sudoers: collector.py đọc file này ngay trong repo
# và tự sinh lệnh cài (hello.helper_install). Ở đây chỉ bảo đảm quyền thực thi và nhắc người dùng cài bằng tay.
[[ -f "$REPO/apps/vpsdash/quantum-vps-helper" ]] && run chmod +x "$REPO/apps/vpsdash/quantum-vps-helper"
c "VPS Dashboard: helper root là tuỳ chọn, cài bằng tay (cần sudo, xem $REPO/apps/vpsdash/README.md): trong app, mục cài helper hiển thị lệnh để chạy"
run mkdir -p "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/scalable/apps"
for d in quantum-personalize claude-agenthq quantum-activitymonitor quantum-store quantum-learn quantum-vps; do
  run install -Dm644 "$REPO/assets/$d.desktop" "$HOME/.local/share/applications/$d.desktop"
  run install -Dm644 "$REPO/assets/$d.svg" "$HOME/.local/share/icons/hicolor/scalable/apps/$d.svg"
done
# icon «Cài đặt» giống macOS: lấy bánh răng của MacTahoe nếu theme đã cài (không có thì giữ icon riêng)
for f in /usr/share/icons/MacTahoe*/apps/scalable/preferences-system.svg; do
  if [[ -f "$f" ]]; then run install -Dm644 "$f" "$HOME/.local/share/icons/hicolor/scalable/apps/quantum-personalize.svg"; break; fi
done
# Quantum Store dùng icon App Store của MacTahoe (Icon=Appstore); không có theme đó thì dùng icon riêng trong hicolor
run install -Dm644 "$REPO/assets/quantum-store.svg" "$HOME/.local/share/icons/hicolor/scalable/apps/Appstore.svg"
run gtk-update-icon-cache -qf "$HOME/.local/share/icons/hicolor" 2>/dev/null || true
# statusLine của Claude Code: ghi % giới hạn 5 h / 7 ngày để ClaudeMeter trên thanh hiển thị (không ghi đè statusLine có sẵn,
# chỉ đổi lệnh cũ trỏ tới claude-statusline.py sang quantum-helper statusline)
if ! ((DRY)) && command -v python3 >/dev/null 2>&1; then
  python3 - "$HOME/.local/lib/quantum/quantum-helper statusline" <<'PY' || w "Không cấu hình được statusLine cho Claude Code"
import json, os, sys
cmd = sys.argv[1]
p = os.path.expanduser("~/.claude/settings.json")
os.makedirs(os.path.dirname(p), exist_ok=True)
try:
    d = json.load(open(p))
except (OSError, ValueError):
    d = {}
sl = d.get("statusLine")
if not isinstance(sl, dict):
    d["statusLine"] = {"type": "command", "command": cmd}
elif "claude-statusline.py" in str(sl.get("command", "")):
    sl["command"] = cmd
json.dump(d, open(p, "w"), indent=2, ensure_ascii=False)
PY
fi
case ":$PATH:" in *":$BIN:"*) ;; *) w "$BIN chưa nằm trong PATH - thêm: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;; esac

# ---------- gói bổ sung (chỉ cài cái còn thiếu) ----------
# Dùng `pacman -S --needed` nên gói đã có sẽ bị bỏ qua; gói không có trong repo thì thử AUR.
have() { pacman -Qq "$1" >/dev/null 2>&1; }
in_repo() { pacman -Si "$1" >/dev/null 2>&1; }
cmd_or_pkg() { command -v "$1" >/dev/null 2>&1 || have "$2"; }
EXTRA_PKGS=(
  blueman                                  # bluetooth GUI (đã nằm trong gói chính, giữ để chắc chắn)
  fcitx5-im fcitx5-unikey                  # nhóm fcitx5 (fcitx5, configtool, gtk, qt) + bộ gõ Telex/VNI
  htop btop pavucontrol unzip
  docker docker-compose
  lazygit lazydocker
  archlinux-appstream-data libjxl          # Quantum Store: icon/ảnh/danh mục ứng dụng (+ djxl đổi icon .jxl sang PNG)
  hyprlauncher hyprshutdown                # Super+R / Super+M trong config (repo hoặc AUR)
)
install_extras() {
  local missing=() aur=() p
  for p in "${EXTRA_PKGS[@]}"; do
    # nhóm gói (fcitx5-im) -> pacman -Sg; còn lại kiểm tra đã cài chưa
    if pacman -Sg "$p" >/dev/null 2>&1; then missing+=("$p"); continue; fi
    have "$p" && continue
    if in_repo "$p"; then missing+=("$p"); else aur+=("$p"); fi
  done
  ((${#missing[@]})) && { c "Cài thêm: ${missing[*]}"; run "${PAC[@]}" "${missing[@]}"; } || c "Gói bổ sung (repo): đã đủ"
  if ((${#aur[@]})); then
    if ((AUR)) && [[ -n "$(aur_helper || true)" ]]; then
      local H2; H2="$(aur_helper)"; local A2=("$H2" -S --needed); ((YES)) && A2+=(--noconfirm)
      c "Không có trong repo chính, cài từ AUR: ${aur[*]}"; run "${A2[@]}" "${aur[@]}" || w "AUR thất bại: ${aur[*]}"
    else w "Không cài được (không có trong repo, AUR bị tắt/không có helper): ${aur[*]}"; fi
  fi

  # bun: repo -> AUR (bun-bin)
  if ! cmd_or_pkg bun bun && ! command -v "$HOME/.bun/bin/bun" >/dev/null; then
    c "Cài bun"
    if in_repo bun; then run "${PAC[@]}" bun
    elif ((AUR)) && [[ -n "$(aur_helper || true)" ]]; then local A3=("$(aur_helper)" -S --needed); ((YES)) && A3+=(--noconfirm); run "${A3[@]}" bun-bin
    else w "Bỏ qua bun: không có trong repo và AUR bị tắt/không có helper (không tự chạy script tải từ mạng). Tự cài: https://bun.sh"; fi
  fi
  # opencode-ai (npm package) qua bun
  local B; B="$(command -v bun || echo "$HOME/.bun/bin/bun")"
  if command -v opencode >/dev/null || [[ -x "$HOME/.bun/bin/opencode" ]]; then c "opencode-ai: đã có"
  elif ((DRY)) || [[ -x "$B" ]]; then c "Cài opencode-ai (bun)"; run "$B" install -g opencode-ai || w "Cài opencode-ai thất bại"
  else w "Bỏ qua opencode-ai vì chưa có bun"; fi

  # docker: bật dịch vụ + thêm user vào nhóm docker (cần đăng nhập lại)
  if have docker || ((DRY)); then
    run sudo systemctl enable --now docker.service || w "Không bật được docker.service"
    id -nG "$USER" | tr ' ' '\n' | grep -qx docker || { run sudo usermod -aG docker "$USER"; w "Đã thêm $USER vào nhóm docker - đăng xuất/đăng nhập lại để dùng docker không cần sudo."; }
  fi
}
((EXTRAS)) && install_extras

# ---------- driver GPU (phát hiện bằng lspci) ----------
gpu_drivers() {
  command -v lspci >/dev/null || return 0
  local g; g="$(lspci -nn 2>/dev/null | grep -Ei 'vga|3d|display')"; local d=()
  grep -qi 'intel'  <<<"$g" && d+=(vulkan-intel intel-media-driver)
  grep -qiE 'amd|ati|radeon' <<<"$g" && d+=(vulkan-radeon)   # VA-API cho AMD đã nằm trong mesa
  grep -qi 'nvidia' <<<"$g" && d+=(nvidia-open-dkms nvidia-utils linux-headers) && w "NVIDIA: cần thêm 'nvidia_drm.modeset=1' vào kernel cmdline và env LIBVA_DRIVER_NAME/GBM_BACKEND theo wiki Hyprland."
  ((${#d[@]})) && { c "Driver GPU: ${d[*]}"; run "${PAC[@]}" "${d[@]}" || w "Cài driver GPU thất bại"; }
  return 0
}
gpu_drivers

# ---------- chép cấu hình vào hệ thống ----------
# Chép (không symlink) để bạn sửa tự do; bản cũ được sao lưu thành <tên>.bak-<ngày>.
put() { # put <nguồn> <đích>  (file hoặc thư mục)
  local src="$1" dst="$2"
  if [[ -e "$dst" || -L "$dst" ]]; then
    if [[ -d "$src" && -d "$dst" ]] && diff -rq "$src" "$dst" >/dev/null 2>&1; then return; fi
    if [[ -f "$src" && -f "$dst" ]] && cmp -s "$src" "$dst"; then return; fi
    w "Sao lưu $dst -> $dst.bak-$STAMP"; run mv "$dst" "$dst.bak-$STAMP"
  fi
  run mkdir -p "$(dirname "$dst")"; run cp -a "$src" "$dst"
}
if ((HYPR)); then
  c "Cấu hình Hyprland (Lua, cần Hyprland >= 0.55): $CFG/hypr"
  put "$REPO/config/hypr" "$CFG/hypr"
  run chmod +x "$CFG/hypr/scripts/"*.sh 2>/dev/null || true
  # Thanh tieu de kieu macOS (nut do/vang/xanh) can plugin hyprbars build cho dung ban Hyprland
  if [[ ! -e "$HOME/.local/lib/hyprland/hyprbars.so" ]]; then
    c "Build plugin hyprbars (thanh tieu de kieu macOS)"
    run bash "$CFG/hypr/scripts/build-hyprbars.sh" \
      || w "Build hyprbars thất bại - chạy tay: ~/.config/hypr/scripts/build-hyprbars.sh"
  fi
fi
if ((DOTS)); then
  c "Cấu hình fish, Thunar, pavucontrol, kitty, nút cửa sổ GTK"
  put "$REPO/config/fish"    "$CFG/fish"
  put "$REPO/config/Thunar"  "$CFG/Thunar"
  put "$REPO/config/pavucontrol.ini" "$CFG/pavucontrol.ini"
  # sink ảo Boost (+6 dB, limiter) và Mono cho tai nghe - xem config/pipewire/pipewire.conf.d/quantum-audio.conf
  put "$REPO/config/pipewire/pipewire.conf.d/quantum-audio.conf" "$CFG/pipewire/pipewire.conf.d/quantum-audio.conf"
  # Nút cửa sổ kiểu macOS (đỏ/vàng/xanh, bên trái) cho app GTK và Brave/Chromium (theme GTK)
  for v in 3 4; do
    put "$REPO/config/gtk/quantum-window-buttons-gtk$v.css" "$CFG/gtk-$v.0/quantum-window-buttons.css"
    grep -qs 'quantum-window-buttons.css' "$CFG/gtk-$v.0/gtk.css" \
      || { ((DRY)) || echo '@import url("quantum-window-buttons.css");' >> "$CFG/gtk-$v.0/gtk.css"; }
  done
  run gsettings set org.gnome.desktop.wm.preferences button-layout 'close,minimize,maximize:' || true
  # kitty chạy fish; Thunar "Open Terminal Here" (exo-open) dùng kitty
  if [[ ! -e "$CFG/kitty/kitty.conf" ]]; then
    run mkdir -p "$CFG/kitty"; ((DRY)) || printf 'shell /usr/bin/fish\nconfirm_os_window_close 0\n' > "$CFG/kitty/kitty.conf"
  else grep -q '^shell ' "$CFG/kitty/kitty.conf" || { ((DRY)) || printf '\nshell /usr/bin/fish\n' >> "$CFG/kitty/kitty.conf"; }; fi
  if [[ ! -e "$CFG/xfce4/helpers.rc" ]]; then
    run mkdir -p "$CFG/xfce4"; ((DRY)) || printf 'TerminalEmulator=kitty\n' > "$CFG/xfce4/helpers.rc"
  fi
  # fish là shell đăng nhập mặc định
  if [[ "$(getent passwd "$USER" | cut -d: -f7)" != */fish ]]; then
    c "Đặt fish làm shell mặc định"
    run sudo chsh -s /usr/bin/fish "$USER" || w "chsh thất bại - chạy tay: chsh -s /usr/bin/fish"
  fi
fi

# ---------- trợ lý giọng nói ----------
# Bộ nghe và đọc tiếng Việt nằm trong ~/.local/share/quantum/assistant; thiếu thì trợ lý vẫn gõ chữ được.
if ((VOICE)); then
  if ((!YES && !DRY)); then
    if [[ -t 0 ]]; then
      read -rp "Cài bộ giọng nói cho trợ lý (Super+D, tải khoảng 130 MB)? [Y/n] " ans || ans=n
      [[ "$ans" =~ ^[Nn] ]] && VOICE=0
    else VOICE=0; w "Bỏ qua bộ giọng nói của trợ lý (không có terminal để hỏi): chạy scripts/assistant-setup.sh sau"; fi
  fi
fi
if ((VOICE)); then
  c "Cài bộ giọng nói cho trợ lý"
  run bash "$REPO/scripts/assistant-setup.sh" || w "Cài giọng nói thất bại - chạy lại: $REPO/scripts/assistant-setup.sh"
fi
command -v claude >/dev/null || [[ -x "$BIN/claude" ]] \
  || w "Chưa có lệnh claude: trợ lý (Super+D) cần Claude Code đã đăng nhập để trả lời."

# ---------- màn hình đăng nhập (chỉ khi có --greeter) ----------
if ((GREETER)); then
  dm="$(readlink /etc/systemd/system/display-manager.service 2>/dev/null || true)"
  if [[ -n "$dm" && "$dm" != *greetd* ]]; then
    w "Đang có trình đăng nhập khác ($(basename "$dm")): không thay đổi. Tắt nó trước nếu muốn dùng greetd."
  else
    c "Cài màn hình đăng nhập greetd + tuigreet"
    run "${PAC[@]}" greetd greetd-tuigreet
    conf="$(mktemp)"
    printf '%s\n' '[terminal]' 'vt = 1' '' '[default_session]' \
      'command = "tuigreet --time --remember --asterisks --cmd Hyprland"' 'user = "greeter"' > "$conf"
    if [[ -f /etc/greetd/config.toml ]] && ! cmp -s "$conf" /etc/greetd/config.toml; then
      run sudo cp /etc/greetd/config.toml "/etc/greetd/config.toml.bak-$STAMP"
    fi
    run sudo install -Dm644 "$conf" /etc/greetd/config.toml
    rm -f "$conf"
    run sudo systemctl enable greetd.service || w "Không bật được greetd.service"
  fi
fi

# ---------- kiểm tra cuối ----------
if ! ((DRY)); then
  c "Kiểm tra"
  v="$(Hyprland --version 2>/dev/null | grep -oE 'v?[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1 | tr -d v || true)"
  if [[ -n "$v" ]]; then
    echo "  Hyprland $v"
    [[ "$(printf '%s\n0.55\n' "$v" | sort -V | head -1)" == "0.55" ]] || w "Hyprland < 0.55 không đọc được cấu hình Lua / lệnh 'hyprctl eval' mà shell dùng. Hãy cập nhật (pacman -Syu)."
  fi
  command -v qs >/dev/null && echo "  quickshell: $(qs --version 2>/dev/null | head -1)" || w "Không thấy lệnh qs"
  fc-list | grep -qi 'Material Symbols' && echo "  font Material Symbols: OK" || w "Thiếu font Material Symbols Rounded"
  python3 -B -c 'import ast,glob,sys; [ast.parse(open(f).read()) for f in glob.glob(sys.argv[1]+"/scripts/*.py")]' "$REPO" && echo "  scripts python: OK"
fi

cat <<MSG

Hoàn tất. Cách chạy:
  • Từ TTY (đăng nhập bằng user thường):   Hyprland
  • Đang trong một phiên Hyprland:          qs -c caelestia      (xem log: qs -c caelestia log)
  • Phím tắt mặc định: Super+Space (launcher), Super+A (control center), Super+Tab (overview),
    Super+D (trợ lý giọng nói), Super+L (khoá), Super+I (Personalize), Super+Enter hoặc Ctrl+Alt+T (terminal kitty + fish).
    Xem config/hypr/variable.lua. Bộ gõ Việt: chạy fcitx5-configtool để thêm Unikey.
MSG
