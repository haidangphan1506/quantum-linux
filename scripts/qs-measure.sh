#!/usr/bin/env bash
# Đo RAM, thread và số tiến trình con của shell Quickshell đang chạy. Chỉ đọc /proc, không tác động
# tới shell.
#   qs-measure.sh [giây=60] [khoảng-lấy-mẫu=5] [pid]
# Ghi một dòng CSV mỗi mẫu ra stdout: thời gian, PSS (MB), RSS (MB), số thread, số tiến trình con.
# Mặc định tìm tiến trình `qs` (hoặc `quickshell`) có cờ -c/--config; truyền pid để chọn tay.
set -euo pipefail

duration="${1:-60}"
interval="${2:-5}"
pid="${3:-}"

if [ -z "$pid" ]; then
    pid="$(pgrep -u "$(id -u)" -f '(^|/)(qs|quickshell)( .*)? (-c|--config) ' | head -n1 || true)"
fi
[ -n "$pid" ] && [ -d "/proc/$pid" ] || { echo "không thấy shell Quickshell đang chạy" >&2; exit 1; }

kb() { awk -v k="$1" '$1 == k":" {print $2; exit}' "/proc/$pid/smaps_rollup" 2>/dev/null || true; }
# RSS và PSS: smaps_rollup là đủ; PSS chia đều phần dùng chung giữa các tiến trình
echo "thoi_gian,pss_mb,rss_mb,thread,tien_trinh_con"
end=$(( $(date +%s) + duration ))
while :; do
    pss=$(kb Pss); rss=$(kb Rss)
    threads=$(ls "/proc/$pid/task" 2>/dev/null | wc -l)
    children=$(pgrep -P "$pid" 2>/dev/null | wc -l)
    printf '%s,%s,%s,%s,%s\n' "$(date +%H:%M:%S)" \
        "$(awk -v v="${pss:-0}" 'BEGIN{printf "%.1f", v/1024}')" \
        "$(awk -v v="${rss:-0}" 'BEGIN{printf "%.1f", v/1024}')" \
        "$threads" "$children"
    [ "$(date +%s)" -ge "$end" ] && break
    sleep "$interval"
done
