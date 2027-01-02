#!/usr/bin/env bash
# Cài lại Motty (SSH client) như đang dùng: build từ source, patch nút đèn giao thông sang trái,
# launcher chạy qua XWayland. Không chứa host, mật khẩu hay cấu hình trong ~/.config/motty.
#   scripts/motty-setup.sh [--dry-run]
# Nâng bản: MOTTY_REF=v0.5.25 VIVA_REF=<commit> scripts/motty-setup.sh
set -euo pipefail
REPO="$(dirname "$(dirname "$(readlink -f "$0")")")"
# Motty không ghim phiên bản Viva, nên ghim ở đây cặp đã build được
MOTTY_REF="${MOTTY_REF:-v0.5.24}"
VIVA_REF="${VIVA_REF:-4f2a4f50ba5b0a009f1b69efd04be12c9d45087e}"
SRC="${XDG_CACHE_HOME:-$HOME/.cache}/quantum/motty-build"
BIN="$HOME/.local/bin/motty"
SHARE="$HOME/.local/share"
DRY=0; [[ "${1:-}" == --dry-run ]] && DRY=1
run() { if ((DRY)); then printf '  (dry-run) %s\n' "$*"; else "$@"; fi; }

command -v git >/dev/null && command -v go >/dev/null || run sudo pacman -S --needed git go

fetch() { # fetch <thư mục> <url> <ref>
  [[ -d "$1/.git" ]] || run git clone -q "$2" "$1"
  run git -C "$1" fetch -q --tags origin
  run git -C "$1" checkout -q --force "$3"
}
run mkdir -p "$SRC"
fetch "$SRC/motty" https://github.com/t8y2/motty "$MOTTY_REF"
fetch "$SRC/viva" https://github.com/vivaui/viva "$VIVA_REF"   # go.mod của motty trỏ tới ../viva
# patch không còn khớp (sau khi nâng bản) thì dừng ở đây, binary đang dùng giữ nguyên
run git -C "$SRC/viva" apply "$REPO/assets/motty/viva-traffic-lights-left.patch"

run env CGO_ENABLED=0 go build -C "$SRC/motty" -trimpath -ldflags="-s -w" -o "$SRC/motty.bin" ./cmd/motty
run mkdir -p "$HOME/.local/bin" "$SHARE/applications" "$SHARE/icons/hicolor/256x256/apps"
# chép ra file tạm rồi đổi tên: Motty đang chạy vẫn giữ bản cũ
run install -m755 "$SRC/motty.bin" "$BIN.new"
run mv -f "$BIN.new" "$BIN"
run install -m644 "$SRC/motty/assets/icon.png" "$SHARE/icons/hicolor/256x256/apps/motty.png"
if ((DRY)); then
  echo "  (dry-run) ghi $SHARE/applications/motty.desktop"
else
  sed "s|@HOME@|$HOME|g" "$REPO/assets/motty/motty.desktop" > "$SHARE/applications/motty.desktop"
fi
echo "Xong. Thoát Motty từ tray rồi mở lại. Tắt Settings → Updates → Check automatically để bản patch không bị ghi đè."
