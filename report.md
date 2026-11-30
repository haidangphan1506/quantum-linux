   # Báo cáo Quantum VPS (apps/vpsdash)

Cập nhật: 2026-11-29. Nhánh `feat/vps-dashboard`. Chưa commit.

**Tình trạng chung:** hai agent dev bị dừng giữa chừng. Working tree có khoảng +1490/-226 dòng (`collector.py` 1475 dòng, `shell.qml` 2492 dòng) cùng file mới `quantum-vps-helper` (328 dòng). Mới chỉ kiểm tra được `collector.py` và `quantum-vps-helper` biên dịch qua `py_compile`. Chưa chạy app, chưa review, chưa test trên VPS thật. "Có code" nghĩa là tìm thấy mã trong diff (qua grep), chưa chắc đúng.

| ID | Mức | Vấn đề / tính năng | Trạng thái | Việc còn lại | Model gợi ý |
|---|---|---|---|---|---|
| F1 | Cao | Sudoers dùng wildcard, có thể leo quyền | Có code, chưa kiểm chứng | Đã có `quantum-vps-helper` (328 dòng) và `helper_install` trong collector. Còn: đọc kỹ helper, thử cài và chạy thật, xác nhận không còn wildcard. | Opus |
| F2 | Cao | `vps.json` lỗi cú pháp bị ghi đè, mất danh sách máy | Có code, chưa kiểm chứng | Đã có `.bak`, hàng đợi ghi (`cfgPendingSave`), chặn trùng. Còn: thử file hỏng, thử ghi đồng thời. | Sonnet |
| F3 | Cao | `svc`/`kill` dùng `sudo -n` ngay, không khớp snippet | Có code, chưa kiểm chứng | Đã gọi helper trước, fallback `sudo -n` (`collector.py:595-606`). Còn: thử với user thường và có helper. | Opus |
| F4 | Cao | `command()` chạy đồng bộ, giao diện đứng, không có `ts` | Có code, chưa kiểm chứng | Đã có `threading`, giới hạn 3 slot đọc đồng thời, `stale` dựa trên `ts` (`shell.qml:581`). Còn: thử restart service lâu. | Opus |
| F5 | Trung | Regex unit cho `\` và tên bắt đầu bằng `-` | Có code, chưa kiểm chứng | `UNIT` đã bắt đầu bằng `[A-Za-z0-9@]` (`collector.py:39`). Còn: xác nhận mọi lệnh có `--`, viết test regex. | Opus |
| F6 | Trung | Gửi lại toàn bộ services/docker mỗi 2 s | Chưa xác nhận | Có `hashlib` trong collector nhưng chưa đọc logic gửi theo hash và phần gộp (merge) bên QML. | Sonnet |
| F7 | Trung | Polling không dừng khi ẩn cửa sổ | Một phần | Có `proc.write("interval " + pollInterval)` (`shell.qml:586`). Còn: kiểm tra `pollInterval` đổi thật khi minimize hoặc ẩn. | Sonnet |
| F8 | Trung | Code gửi qua `python3 -c` base64, giới hạn 128 KB | Có code, chưa kiểm chứng | Đã nén zlib và gửi qua stdin (`collector.py:67-68`, `:137`). Còn: thử qua SSH thật. | Opus |
| F9 | Trung | `errText` chỉ 1 dòng, bỏ cuộc sau 30 s | Có code, chưa kiểm chứng | Đã có `errLines` (5 dòng), phân loại lỗi, backoff 2→60 s, `retryNow` (`shell.qml:486-533`). Còn: thử mất mạng, suspend/resume. | Sonnet |
| F10 | Trung | Thiếu `ServerAlive*`/`ControlMaster`, key có passphrase | Có code, chưa kiểm chứng | Đã thêm `ServerAliveInterval=15`, `ServerAliveCountMax=3`, `ControlMaster` (`collector.py:88-145`). Còn: hướng dẫn `ssh-agent` trong UI chưa xác nhận. | Opus |
| F11 | Trung | `vps.json` không tự reload | Có code, chưa kiểm chứng | `watchChanges: true` (`shell.qml:61`). Còn: thử sửa file ngoài app. | Sonnet |
| F12 | Trung | Form thêm máy thiếu port/key, không chống trùng, xoá không hỏi | Một phần | Form đã có tên, địa chỉ, port, key và chống trùng (`shell.qml:169`, `:1688-1700`). Chưa xác nhận: hỏi lại khi xoá máy. | Sonnet |
| F13 | Thấp | `nginx -v` không timeout | Có code, chưa kiểm chứng | Dùng `sp([ng, "-v"], 10)` (`collector.py:522`). | Haiku |
| F14 | Thấp | `info.user` chưa lọc khi ghép sudoers | Chưa xác nhận | Cần kiểm tra `helper_install_for` có lọc `^[a-z_][a-z0-9_-]*$` không. | Opus |
| F15 | Thấp | `wl-copy` không kiểm tra, log chưa mask | Có code, chưa kiểm chứng | Đã `command -v wl-copy` (`shell.qml:326`) và `maskSecrets` trước khi copy (`:1728`, `:1871`). | Haiku |
| F16 | Thấp | Số liệu cũ dưới overlay khi mất kết nối | Có code, chưa kiểm chứng | Đã có `stale`, `lastRecv`, `dataAt`. Còn: xem badge "Offline · dữ liệu lúc HH:MM" hiển thị đúng chưa. | Sonnet |
| F17 | Thấp | `STxt` không elide, nặng | Chưa xác nhận | Chưa kiểm tra. | Sonnet |
| F18 | Thấp | `pendLabel` hardcode tiếng Anh | Có code, chưa kiểm chứng | `pendLabel` ở `shell.qml:441`. Cần kiểm tra đã dùng `tr()` chưa. | Haiku |
| A1 | Cao | Cảnh báo ngưỡng + thông báo desktop | Có code, chưa kiểm chứng | `notify-send`, cooldown 10 phút, theo dõi service/docker (`shell.qml:684-698`). Còn: thử vượt ngưỡng thật. | Sonnet |
| A2 | Cao | Offline/dữ liệu cũ, tự nối lại, nối lại sau suspend | Có code, chưa kiểm chứng | Xem F9 và F16. | Sonnet |
| A3 | Cao | Phím tắt Ctrl+F/R/1..N/Esc | Có code, chưa kiểm chứng | Ctrl+B/F/R và Ctrl+1..5 (`shell.qml:834-841`). Còn: kiểm tra Esc và các phím khác. | Sonnet |
| A4 | Trung | Form máy đầy đủ, bảng tổng quan nhiều máy | Một phần | Form xong (xem F12). Bảng tổng quan nhiều máy chưa làm. | Sonnet |
| A5 | Trung | Lịch sử dài hạn (CPU/RAM/mạng) | Có code, chưa kiểm chứng | Collector có `hist_long_add` 1 điểm/phút, QML có `histLong`. Còn: biểu đồ hiển thị chưa xác nhận. | Sonnet |
| A6 | Trung | Log trực tiếp (`-f`) và tìm trong log | Một phần | Có `logsince` (poll theo cursor) và `Ctrl+F`. Còn: kiểm tra live-follow trên UI. | Sonnet |
| A7 | Trung | Docker: stats, compose up/down, pull, xoá | Chưa làm | Collector chỉ có đọc file compose (`COMPOSE_NAME`). Chưa thấy stats, up/down, pull, rm. | Sonnet |
| A8 | Trung | Xác nhận trước stop/kill/disable (đặc biệt `sshd`) | Có code, chưa kiểm chứng | Có `isSshUnit`, `sshWarn`, `warn` cho kill (`shell.qml:446-477`). Còn: thử UI. | Sonnet |
| A9 | Trung | Tab cron/timer, hạn SSL cert | Có code, chưa kiểm chứng | Collector có `timers`, `certs` (tối đa 50, mỗi giờ). QML có `timers`, `certName`. Còn: thử UI. | Sonnet |
| A10 | Trung | Gói chờ cập nhật, SMART/nhiệt độ | Chưa làm | Chưa thấy trong collector. | Sonnet |
| A11 | Thấp | Xuất CSV/JSON, chế độ gọn cửa sổ nhỏ | Chưa làm |  | Sonnet |
| A12 | Thấp | Tách i18n, README, `install.sh` cài helper | Chưa làm | `install.sh:129-131` đã link `quantum-vps`. Chưa thấy cài `quantum-vps-helper` hoặc README. | Haiku |

## Bước tiếp theo
1. Chạy `review` (đọc `quantum-vps-helper`, `collector.py` phần sudo/helper) trước khi cài hay chạy bất cứ gì.
2. Chạy `security` cho helper và `helper_install` (F1, F14).
3. Chạy thử app thật (`touch shell.qml`, xem log qs) rồi thử từng mục "chưa kiểm chứng".
4. Làm các mục "Chưa làm" (A7, A10, A11, A12), mỗi lượt một nhóm nhỏ.
