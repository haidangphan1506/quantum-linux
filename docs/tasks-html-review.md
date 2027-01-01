# Review và refactor `tasks.html`

Ngày: 31/12/2026. Phạm vi: mã HTML/CSS/JS của `tasks.html`, làm trước khi thêm hay đổi tính năng.

## Tóm tắt

- Refactor không đổi dữ liệu (93 task, bảng `P`, `R`, `M`, `E`), không đổi nội dung và không thêm tính năng.
- Đầu ra render của bản cũ và bản mới giống nhau trong 8 kịch bản (lọc, tìm kiếm, localStorage, jump theo hash, mở trang rỗng). Chi tiết ở phần "Xác minh".
- Có 1 thay đổi hành vi có chủ đích: trạng thái lạ trong localStorage giờ về "Chưa làm" thay vì để ô chọn trống.
- Các thay đổi chưa commit trong `tasks.html` (trạng thái P0-5, P0-6 là "Xong") được giữ nguyên.

## Kiểm tra dữ liệu

Chạy bằng node trên khối dữ liệu:

| Kiểm tra | Kết quả |
|---|---|
| Số task / ID không trùng | 93 / không trùng |
| Phụ thuộc trỏ tới task không tồn tại | Không có |
| Mỗi task có mục trong `R` và `E` | Đủ |
| Mục `R`/`E`/`M` mồ côi | Không có |
| Task "Xong" mà phụ thuộc chưa xong | Không có |
| Task "Xong" nhưng chưa có đánh giá | Không có |

## Vấn đề đã sửa trong code

| # | Vị trí cũ | Vấn đề | Cách sửa |
|---|---|---|---|
| 1 | `realHtml` | Cắt chuỗi cố định `slice(17,-5)` để bỏ thẻ `<ul>`; sai ngay khi đổi markup | Tách mục bằng hàm `parts()` và `li()`, không cắt chuỗi |
| 2 | `ready()` | `get(byId[d])` gọi với `undefined` nếu phụ thuộc sai, văng TypeError và làm hỏng cả bảng | `isDone()` kiểm tra `!!t`; khi tải, `console.warn` các phụ thuộc không tồn tại |
| 3 | `get()` | Trạng thái lạ trong localStorage đưa thẳng vào `<select>`, ô hiện trống | `stateOf()` chỉ nhận 4 trạng thái hợp lệ, còn lại về "todo" |
| 4 | Tìm kiếm | Ghép `src` với các bước không có khoảng trắng, từ khoá có thể khớp nhầm ranh giới | Ghép từng phần bằng khoảng trắng |
| 5 | `draw()` | Mỗi lần vẽ đều gọi `querySelector` lại cho từng dòng | `ROW` cache tham chiếu DOM một lần khi khởi tạo |
| 6 | Render | Một dòng HTML rất dài, lặp biểu thức `${...}` và `t[...]` khó đọc | Tách `renderTask`, `renderPhase`, `evRow`, `toMarkdown`, `matches` |
| 7 | Tiêu đề phase, id phụ thuộc | Không escape khi chèn vào HTML | Dùng `esc()` nhất quán |
| 8 | `actualHtml` | Đánh dấu "chưa đo" chỉ thay lần đầu trong mỗi mục | Thay mọi lần xuất hiện (`/g`) |
| 9 | CSS | Quy tắc `.gate` không được dùng ở đâu | Xoá |
| 10 | Đặt tên | `status` trùng tên thuộc tính có sẵn của `window` | Đổi thành `stateOf` |

## Không thay đổi

- Dữ liệu `P`, `R`, `M`, `E`, `C`, `VL`, `VO`, `EN` và phần HTML tĩnh (tiêu đề, chú thích, bảng ngoài danh sách task).
- Khoá localStorage `quantum-rust-tasks`, định dạng `st` và hành vi các nút, bộ lọc, mở/đóng, copy Markdown.
- CSS, trừ quy tắc `.gate`.

## Xác minh

- Harness trong `scratchpad` (không thuộc repo): chạy script của bản cũ và bản mới trong DOM giả lập, so sánh `#list`, `#ev`, `#sum`, `#mt`, trạng thái từng dòng (class, hidden, select, ô kết quả) và từng phase.
- 8 kịch bản: trạng thái mặc định; localStorage có nhiều trạng thái; tìm kiếm; lọc "cần kết quả"; lọc "làm được ngay"; lọc cỡ; lọc đánh giá; jump tới task đang bị lọc ẩn. Kết quả giống nhau.
- Kịch bản localStorage có giá trị lạ (`"zzz"`): bản cũ giữ `zzz`, bản mới về `todo`. Đây là thay đổi có chủ đích (mục 3).
- Cú pháp JS được kiểm bằng `new Function`.

**Chưa xác minh:** mở trong trình duyệt thật (bố cục responsive, nút copy qua clipboard, lưu localStorage qua nhiều lần tải lại). Nên mở file một lần để kiểm tra nhanh.

## Phát hiện trong dữ liệu (không tự sửa)

Các mục này là nội dung, cần bạn quyết định:

1. **P1-3 đang "Xong" nhưng tiêu chí chưa đủ.** Bước "báo trạng thái mất kết nối" chưa có UI nào hiển thị (ghi chú ở cột Đánh giá). Gợi ý: để "Đang làm" đến khi có trạng thái mất kết nối, hoặc sửa bước đó.
2. **P0-0 đang "Xong" nhưng `claude-usage` chưa đo** (cột Thực tế ghi "chưa đo"). Tiêu chí "chạy được" thì đã đạt; nếu muốn có số đo đầy đủ thì để "Đang làm".
3. **Đã sửa:** mục "Độ khớp với Python" ghi `activity` 7,8 MB thay vì 16,7 MB; đã đổi thành 7,9 MB thay vì 16,9 MB, khớp số đo ở P0-0.
4. **Đã sửa:** phần "Thứ tự nên bắt đầu" ghi rõ P0-0 đã xong trước khi liệt kê P0-1 → ...

Các quyết định về trạng thái:

1. **Đã đổi:** P1-3 từ "Xong" sang "Đang làm", vì bước "báo trạng thái mất kết nối" chưa có UI. Tiêu chí "Kill quantumd thì shell không treo và tự nối lại" đã đạt.
2. **Đã quyết định:** P0-0 giữ "Xong". Tiêu chí "Bốn lệnh con build và chạy được" đã đạt; `claude-usage` chưa đo được ghi chú ở cột Thực tế, đo ở task riêng nếu cần.

## Đề xuất bước tiếp theo (chưa làm)

- Tách dữ liệu `P`, `R`, `M`, `E` ra file `tasks-data.js` riêng. Lợi: sửa số liệu không phải kéo qua 200 dòng JS. Rủi ro: trang phải mở qua một file phụ; hiện trang chạy được khi mở trực tiếp, cần giữ như vậy nếu muốn.
- Gộp `P`/`R`/`M`/`E` theo từng task để tránh phải sửa 4 chỗ khi thêm một task. Đây là đổi định dạng dữ liệu, nên làm khi đã thống nhất.
