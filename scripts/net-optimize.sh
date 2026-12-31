#!/usr/bin/env bash
# Tối ưu mạng cho Quantum Linux. Chạy: sudo scripts/net-optimize.sh [--aspm]
#   --aspm  tắt ASPM L1/L1.1 của card Realtek rtw89 (bớt giật/rớt wifi, tốn pin hơn chút; cần reboot)
# Chạy lại nhiều lần không sao (idempotent).
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Chạy bằng sudo" >&2; exit 1; }
c() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

c "TCP: BBR + bộ đệm lớn hơn"
echo tcp_bbr > /etc/modules-load.d/quantum-bbr.conf
modprobe tcp_bbr
cat > /etc/sysctl.d/90-quantum-net.conf <<'EOF'
# BBR chịu mất gói trên wifi tốt hơn cubic nhiều; fq lo pacing cho các card không bị netprio shape
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
# bộ đệm TCP tới 16 MiB (mặc định gửi chỉ 4 MiB)
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 131072 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
# không reset cửa sổ sau khi kết nối nghỉ (keep-alive HTTP/2, SSH, websocket)
net.ipv4.tcp_slow_start_after_idle = 0
# tự dò MTU khi gặp “lỗ đen” ICMP (hay gặp ở wifi công cộng / VPN)
net.ipv4.tcp_mtu_probing = 1
# TCP Fast Open cả chiều client lẫn server
net.ipv4.tcp_fastopen = 3
net.core.netdev_max_backlog = 4096
EOF
sysctl -q --system

c "Wifi: tắt power-save (iwd)"
# Power-save làm ping giật và tốc độ dao động trên rtw89
if grep -qs '^PowerSaveDisable' /etc/iwd/main.conf; then
  echo "đã có PowerSaveDisable trong /etc/iwd/main.conf"
elif grep -qs '^\[DriverQuirks\]' /etc/iwd/main.conf; then
  sed -i '/^\[DriverQuirks\]/a PowerSaveDisable=*' /etc/iwd/main.conf
else
  mkdir -p /etc/iwd
  printf '\n[DriverQuirks]\nPowerSaveDisable=*\n' >> /etc/iwd/main.conf
fi

c "Bỏ trình quản lý mạng trùng lặp (iwd + systemd-networkd lo hết) — có hiệu lực sau reboot"
# NetworkManager/wpa_supplicant chạy cùng iwd → giành nhau wlan0, 2 IP, 2 default route.
# KHÔNG dừng ngay để không rớt mạng; chỉ tắt khi iwd và systemd-networkd đã bật.
if systemctl is-enabled -q iwd.service && systemctl is-enabled -q systemd-networkd.service; then
  systemctl disable -q NetworkManager.service wpa_supplicant.service 2>/dev/null || true
else
  echo "Bỏ qua: iwd hoặc systemd-networkd chưa bật (chạy install.sh trước)." >&2
fi

if [ "${1:-}" = "--aspm" ]; then
  c "rtw89: tắt ASPM L1 (áp dụng sau reboot)"
  echo "options rtw89_pci disable_aspm_l1=y disable_aspm_l1ss=y" > /etc/modprobe.d/quantum-rtw89.conf
fi

# netprio (nếu có): cài bản mới (đo tốc độ bằng 4 luồng song song)
U=${SUDO_USER:-}
NP="$(getent passwd "$U" 2>/dev/null | cut -d: -f6)/.local/share/netprio/install.sh"
if [ -n "$U" ] && [ -x "$NP" ]; then
  # không tự chạy: đây là root, còn file đó user (và mọi tiến trình của user) sửa được
  c "Có netprio: xem lại rồi tự cập nhật bằng: sudo $NP"
fi

c "Kết quả"
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc
echo
echo "Khởi động lại máy để áp dụng (power-save, bỏ NetworkManager/wpa_supplicant)."
