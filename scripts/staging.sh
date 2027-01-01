#!/usr/bin/env bash
# Môi trường thử nghiệm (“app ảo”) cho Quantum Shell: một phiên Hyprland lồng trong cửa sổ
# của phiên thật, chạy bản copy của repo riêng, không đụng shell/daemon đang dùng.
#
#   staging.sh sync          chép cây làm việc hiện tại (kể cả chưa commit) vào môi trường thử
#   staging.sh check         kiểm tra cấu hình Hyprland của bản thử (không mở cửa sổ)
#   staging.sh start         sync rồi mở cửa sổ Hyprland thử
#   staging.sh stop          đóng đúng phiên thử đã mở bởi script này
#   staging.sh toggle        mở nếu đang đóng, đóng nếu đang mở (dùng cho menu ứng dụng)
#   staging.sh status        xem phiên thử có đang chạy không
#
# Cách cách ly:
#   - Mã nguồn: $STAGE/src (rsync từ repo, không kéo .git và rust/target).
#   - Cấu hình shell: XDG_CONFIG_HOME=$STAGE/config, nên `qs -c caelestia` trong phiên thử
#     trỏ vào $STAGE/src, không phải ~/.config/quickshell/caelestia.
#   - Daemon/socket/lock: XDG_RUNTIME_DIR=$STAGE/run, nên quantumd thử không tranh với quantumd thật.
#   - Bàn phím: phím Super… do phiên thật bắt trước; gõ vào cửa sổ thử thì phím thử nhận.
# Biến tuỳ chọn: QS_STAGE (thư mục môi trường, mặc định ~/.local/state/quantum-staging).
set -euo pipefail

repo="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
stage="${QS_STAGE:-$HOME/.local/state/quantum-staging}"
src="$stage/src"
cfgdir="$stage/config"
rtdir="$stage/run"
pidfile="$stage/hyprland.pid"
logfile="$stage/hyprland.log"
host_wl="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/${WAYLAND_DISPLAY:-wayland-1}"

die() { echo "Lỗi: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "thiếu lệnh $1"; }

do_sync() {
    need rsync
    mkdir -p "$src"
    rsync -a --delete \
        --exclude '.git/' --exclude 'rust/target/' --exclude '__pycache__/' \
        "$repo/" "$src/"
    echo "Đã sync $repo -> $src"
}

ensure_config() {
    mkdir -p "$cfgdir/quickshell" "$rtdir" "$stage"
    chmod 700 "$rtdir"
    # qs -c caelestia tìm ở $XDG_CONFIG_HOME/quickshell/caelestia
    ln -sfn "$src" "$cfgdir/quickshell/caelestia"
    # systemctl --user là của phiên thật: trong phiên thử thay bằng lệnh giả chỉ ghi log,
    # nếu không autostart sẽ import biến môi trường của bản thử vào systemd thật và khởi động lại quantumd thật.
    mkdir -p "$stage/bin"
    cat >"$stage/bin/systemctl" <<'EOF'
#!/bin/sh
echo "[staging] bỏ qua: systemctl $*" >>"$QS_STAGE_LOG"
exit 0
EOF
    chmod +x "$stage/bin/systemctl"
    # Sao chép cài đặt hiện tại một lần để bản thử có cùng tuỳ chọn (không ghi ngược lại)
    if [ -d "$HOME/.config/quantum" ] && [ ! -e "$cfgdir/quantum" ]; then
        cp -r "$HOME/.config/quantum" "$cfgdir/quantum"
    fi
}

hypr_conf() { echo "$src/config/hypr/hyprland.lua"; }

do_check() {
    [ -d "$src" ] || die "chưa có bản thử; chạy: $0 sync"
    need Hyprland
    env -u HYPRLAND_INSTANCE_SIGNATURE Hyprland -c "$(hypr_conf)" --verify-config
}

running_pid() {
    [ -f "$pidfile" ] || return 1
    local pid; pid=$(cat "$pidfile")
    # chỉ coi là đang chạy nếu tiến trình đó vẫn là Hyprland
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && \
        [ "$(cat /proc/$pid/comm 2>/dev/null)" = "Hyprland" ] && echo "$pid"
}

do_start() {
    need Hyprland
    [ -S "$host_wl" ] || die "không thấy Wayland socket của phiên thật: $host_wl"
    if running_pid >/dev/null; then
        die "bản thử đang chạy (pid $(running_pid)); dùng: $0 stop"
    fi
    do_sync
    ensure_config
    echo "Mở Hyprland thử… log: $logfile"
    # Ghi đè biến môi trường chỉ cho tiến trình này; phiên thật không đổi.
    env -u HYPRLAND_INSTANCE_SIGNATURE \
        WAYLAND_DISPLAY="$host_wl" \
        XDG_RUNTIME_DIR="$rtdir" \
        XDG_CONFIG_HOME="$cfgdir" \
        PATH="$stage/bin:$PATH" \
        QS_STAGE_LOG="$stage/shim.log" \
        QS_STAGING=1 \
        nohup Hyprland -c "$(hypr_conf)" >"$logfile" 2>&1 &
    echo $! >"$pidfile"
    sleep 2
    if running_pid >/dev/null; then
        echo "Đang chạy (pid $(running_pid)). Đóng bằng: $0 stop"
    else
        die "Hyprland thử thoát ngay; xem $logfile"
    fi
}

do_stop() {
    local pid
    if pid=$(running_pid); then
        kill "$pid"
        for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
        kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
        echo "Đã dừng pid $pid"
    else
        echo "Không có bản thử nào đang chạy"
    fi
    rm -f "$pidfile"
}

do_toggle() {
    if running_pid >/dev/null; then do_stop; else do_start; fi
}

do_status() {
    if pid=$(running_pid); then echo "đang chạy (pid $pid), môi trường: $stage"
    else echo "không chạy (môi trường: $stage)"; fi
}

case "${1:-}" in
    sync) do_sync ;;
    check) do_check ;;
    start) do_start ;;
    stop) do_stop ;;
    toggle) do_toggle ;;
    status) do_status ;;
    *) sed -n '2,20p' "$0"; exit 2 ;;
esac
