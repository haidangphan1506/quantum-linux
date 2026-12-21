# Quantum VPS Dashboard

App Quickshell (cửa sổ riêng) để theo dõi và quản lý một hoặc nhiều VPS từ máy local: service systemd, docker,
tiến trình, firewall (ufw), fail2ban, nginx, cron/timer, hạn chứng chỉ SSL, v.v. Máy từ xa không cần cài gì,
chỉ cần `python3`: `collector.py` được nén và gửi qua stdin của `ssh`, kết quả trả về dạng JSON từng dòng.

## Chạy

```sh
quantum-vps
```

`install.sh` link launcher vào `~/.local/bin/quantum-vps` (cùng file .desktop và icon). Nếu app đang mở, lệnh chỉ đưa
cửa sổ lên trên. Chạy trực tiếp từ repo: `apps/vpsdash/quantum-vps`.

## Danh sách máy: vps.json

Vị trí: `~/.config/quantum/vps.json` (hoặc `$XDG_CONFIG_HOME/quantum/vps.json`). Mở nhanh bằng mục "Mở vps.json" trong app.
Định dạng tối thiểu:

```json
{"hosts":[{"name":"my-vps","host":"user@1.2.3.4","port":22,"key":"~/.ssh/id_ed25519"}]}
```

- `name`, `host` (dạng `user@địa-chỉ`), `port`, `key` (đường dẫn tới private key).
- KHÔNG ghi mật khẩu, token hay nội dung private key vào file: chỉ ghi đường dẫn key.
- Nếu file sai cú pháp, app sao lưu thành `vps.json.bak-<thời điểm>` và không ghi đè file của bạn.

## Yêu cầu

- Đăng nhập SSH bằng key (app chạy `ssh -o BatchMode=yes`: không hỏi mật khẩu). Thử trước: `ssh -i <key> user@host true`.
- Host key lần đầu được chấp nhận tự động (`StrictHostKeyChecking=accept-new`).
- Máy từ xa có `python3`. Lệnh cần root chạy bằng `sudo -n` (không nhập mật khẩu được), nên cần helper hoặc NOPASSWD.

## Helper root (tuỳ chọn)

`quantum-vps-helper` là script chạy root, chỉ chấp nhận một số lệnh cố định (ufw, fail2ban-client, systemctl, nginx -t, kill -TERM),
kiểm tham số chặt, không qua shell. Cài tại `/usr/local/bin/quantum-vps-helper` kèm sudoers NOPASSWD đúng đường dẫn đó.
`install.sh` KHÔNG tự cài (cần sudo). Cách cài:

1. Mở app, vào máy cần cài; lệnh cài nằm trong trường `helper_install` mà collector gửi lên (một lệnh `sh -c ...`,
   cho máy local lẫn máy từ xa).
2. Đọc lệnh, rồi tự chạy trên máy đích. Lệnh kiểm sha256, cài file, ghi sudoers qua file tạm, `visudo -c`, rồi mới `mv`.

Không có helper thì app quay về `sudo -n <lệnh gốc>`, cần cấu hình NOPASSWD riêng.
Kiểm tĩnh không cần root: `apps/vpsdash/quantum-vps-helper --dry-run ufw status verbose`.

## Âm thanh và sự kiện đăng nhập

Trang "Âm thanh & sự kiện" (menu bên trái) bật/tắt và chọn âm cho từng sự kiện: vào VPS, đăng nhập SSH thành công,
đăng nhập từ IP cho phép (ignoreip của fail2ban), đăng nhập thất bại, IP bị ban, gỡ ban. Trang cũng hiện nhật ký sự kiện gần đây.

- Cài đặt lưu tại `~/.config/quantum/vps-alerts.json`. Âm phát bằng `pw-play` từ `assets/sounds` (bộ âm và âm lượng theo cài đặt Quantum).
- Sự kiện đọc từ `journalctl` (sshd, ssh, fail2ban) và từ file log của fail2ban nếu có. User cần quyền đọc log:
  thêm vào nhóm `systemd-journal` (hoặc `adm` với file log). Trang sẽ báo nếu nguồn nào không đọc được.
- Chỉ nghe khi dashboard đang kết nối tới máy đó.

## Terminal

Trang "Terminal" (menu bên trái, nhóm SERVICES) mở một phiên shell tương tác vào máy đang xem: `ssh` tới VPS, hoặc `$SHELL`
với máy local. `term.py` chạy ssh trong một pty thật và tự giả lập VT/xterm (không cần thư viện ngoài), nên `htop`, `vim`,
`nano`, `less`, Ctrl+C, câu hỏi mật khẩu của `sudo` hay passphrase của key đều dùng được như terminal thường.

- Dùng chung ControlMaster với collector: nếu dashboard đang kết nối thì vào ngay, không xác thực lại.
- Phiên mở lần đầu khi vào trang và giữ nguyên khi chuyển trang. Đổi sang máy khác (tab máy, Ctrl+1..9, trang Các máy) thì terminal tự ssh vào máy mới; phiên của máy cũ đóng lại (lệnh đang chạy trong đó nhận SIGHUP).
- Kéo chuột để chọn, nhấp đúp chọn một từ. `Ctrl+Shift+C` sao chép vùng chọn (không chọn thì sao chép toàn bộ), `Ctrl+Shift+V` dán.
- Cuộn chuột hoặc `Shift+PageUp/PageDown` xem lại 5000 dòng gần nhất. Trong chương trình toàn màn hình, cuộn chuột gửi phím mũi tên.
- Khi terminal đang focus, mọi phím (kể cả `Ctrl+B`, `Ctrl+R`, `Esc`) đều gửi cho shell. Chỉ tổ hợp `Ctrl+Shift+…` là của app.
- "Cửa sổ riêng" mở cùng phiên ssh trong app terminal của hệ thống (kitty, foot, alacritty…).

## Phím tắt

- `Ctrl+B`: ẩn/hiện thanh bên.
- `Ctrl+F`: tới ô tìm kiếm.
- `Ctrl+R`: nối lại nhanh, giữ dữ liệu.
- `Ctrl+1` đến `Ctrl+9`: chuyển sang máy thứ 1 đến 9.
- `Esc`: đóng lớp trên cùng (form, hộp thoại, xoá ô tìm).
