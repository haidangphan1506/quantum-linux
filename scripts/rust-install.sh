#!/usr/bin/env bash
# Build backend Rust rồi cài vào ~/.local/lib/quantum, bật quantumd (systemd user). Chạy lại sau
# mỗi lần sửa code trong rust/: shell dùng bản đã cài, không dùng bản trong rust/target.
#   scripts/rust-install.sh [--dry-run]
set -euo pipefail
REPO="$(dirname "$(dirname "$(readlink -f "$0")")")"
LIB="$HOME/.local/lib/quantum"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
DRY=0; [[ "${1:-}" == --dry-run ]] && DRY=1
run() { if ((DRY)); then printf '  (dry-run) %s\n' "$*"; else "$@"; fi; }

run cargo build --release --locked --manifest-path "$REPO/rust/Cargo.toml"
run mkdir -p "$LIB" "$HOME/.local/bin" "$UNITS"
for b in quantum-helper quantumd quantumctl; do
  # chép ra file tạm rồi đổi tên: tiến trình đang chạy giữ bản cũ, không lúc nào thiếu file
  run install -m755 "$REPO/rust/target/release/$b" "$LIB/.$b.new"
  run mv -f "$LIB/.$b.new" "$LIB/$b"
done
run ln -sfn "$LIB/quantumctl" "$HOME/.local/bin/quantumctl"
((DRY)) || rm -f "${XDG_RUNTIME_DIR:-/tmp}"/quantum-missing-*

run install -m644 "$REPO/config/systemd/quantumd.service" "$UNITS/quantumd.service"
run systemctl --user daemon-reload
run systemctl --user enable quantumd.service
# đang trong phiên đồ hoạ thì chạy bản mới ngay, không thì để lần đăng nhập sau
if systemctl --user is-active -q graphical-session.target; then run systemctl --user restart quantumd.service; fi
