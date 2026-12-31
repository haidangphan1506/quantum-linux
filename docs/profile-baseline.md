# Đo RAM và CPU gốc của shell (P0-1)

Đo bằng `scripts/qs-measure.sh` trên shell `qs -c caelestia` đang chạy, ngày 31/12/2026.
Chỉ đọc `/proc`, không đổi gì trong shell.

## Mẫu đã đo

| Thời điểm | Thời gian shell đã chạy | PSS (MB) | RSS (MB) | Thread | Tiến trình con |
|---|---|---|---|---|---|
| 21:28:45 | 1 giờ 50 phút | 559,4 | 885,3 | 93 | 2 |
| 21:29:00 | 1 giờ 50 phút | 562,8 | 868,7 | 85 | 2 |
| 21:29:31 | 1 giờ 51 phút | 557,2 | 835,0 | 85 | 2 |
| 21:29:46 | 1 giờ 51 phút | 558,3 | 844,1 | 85 | 2 |

Khoảng 60 giây, lấy mẫu mỗi 5 giây. Trung bình PSS khoảng 559 MB, RSS khoảng 835–885 MB, ổn định.
Số liệu gốc: `scratchpad/qs-baseline.csv` (không nằm trong repo).

Tiến trình con lúc đo:

- `scripts/sleep-lock.sh` (khoá trước khi ngủ)
- `quantum-helper iwd` (theo dõi Wi-Fi)

Cả hai mới được sinh lại khoảng 1 phút 28 giây trước, trong khi shell đã chạy 1 giờ 50 phút, nên
đã có ít nhất một lần chúng bị dừng rồi khởi động lại. Chưa rõ nguyên nhân; cần xem thêm.

## Đã chưa đo

- Lúc mới mở shell (chưa có mẫu nào từ lúc khởi động).
- Sau 1 giờ: mới có mẫu ở 1 giờ 50 phút.
- Khi mở từng panel: cần thao tác giao diện.
- Bật/tắt từng module trong `shell.qml` để tìm phần tốn RAM nhất: cần sửa file và khởi động lại
  shell nhiều lần, ảnh hưởng phiên đang dùng.
- Số tiến trình con sinh ra mỗi phút: script hiện chỉ đếm tiến trình con tại thời điểm lấy mẫu,
  chưa đếm số lần sinh mới.

Vì các phần trên chưa đo, chưa thể xác định 3 phần tốn RAM nhất. Đây là điều kiện để P0-1 xong.

## Ghi chú

- `scripts/qs-profile` chỉ đổi profile Quickshell, không đo gì; không dùng để đo.
- Số liệu RSS/PSS trong bảng so sánh của `tasks.html` (932 MB RSS, 612 MB PSS, 81 thread) là từ
  một lần đo trước đó; mẫu hôm nay là 835–885 MB RSS, 559 MB PSS, 85–93 thread.
