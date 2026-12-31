# Giao thức quantumd (phiên bản 1)

`quantumd` là daemon dữ liệu của Quantum Shell. Mỗi phiên người dùng có đúng một tiến trình, không bao giờ chạy bằng root.

- **Socket:** `$XDG_RUNTIME_DIR/quantumd.sock`, kiểu stream, quyền 0600. Đặt `QUANTUMD_SOCKET` để đổi đường dẫn khi thử.
- **Định dạng:** mỗi dòng là một object JSON UTF-8, kết thúc bằng `\n`.
- **Phiên bản:** mọi dòng ở cả hai chiều đều có `"v": 1`. Số này chỉ tăng khi thay đổi làm hỏng client cũ. Thêm trường mới thì không tăng, nên hai bên phải bỏ qua trường lạ.

Kiểu dữ liệu nằm ở `crates/quantum-core/src/proto.rs`. Phía QML dùng `services/Daemon.qml` và `services/DaemonTopic.qml`.

## Client gửi

| type | Trường | Ý nghĩa |
|---|---|---|
| `subscribe` | `topic` | Nhận trạng thái của một chủ đề. Đăng ký lại chủ đề đang có thì không có tác dụng. |
| `unsubscribe` | `topic` | Thôi nhận. |
| `call` | `id`, `topic`, `method`, `params` | Gọi một hàm. `id` là số nguyên không âm do client chọn; `params` có thể bỏ. Không cần đăng ký trước. |

## Daemon gửi

| type | Trường | Ý nghĩa |
|---|---|---|
| `hello` | `server` | Dòng đầu tiên của mỗi kết nối, kèm phiên bản chương trình. |
| `event` | `topic`, `data` | **Toàn bộ** trạng thái của chủ đề, không phải phần chênh lệch. |
| `result` | `id`, `data` | Kết quả của `call`. Có thể về khác thứ tự gọi. |
| `error` | `code`, `message`, và `id` hoặc `topic` nếu có | Xem bảng dưới. `message` chỉ để ghi log. |

Vừa đăng ký xong, client nhận một `event` ngay khi có dữ liệu. Sau đó chỉ có `event` khi trạng thái thay đổi. Đăng ký và huỷ thành công thì không có dòng xác nhận.

| code | Khi nào |
|---|---|
| `bad-request` | Không phải JSON, thiếu trường, `type` lạ, hoặc dòng dài quá 1 MiB (trường hợp cuối sẽ đóng kết nối). |
| `bad-version` | Thiếu `v` hoặc `v` khác 1. |
| `unknown-topic`, `unknown-method`, `bad-params` | Chủ đề, hàm hoặc tham số không hợp lệ. |
| `busy` | Quá 16 lời gọi cùng lúc trên một kết nối, hoặc quá 64 client. |
| `failed` | Module lỗi khi xử lý lời gọi. |
| `stopped` | Module ngừng giữa chừng. Đăng ký đã mất; muốn nhận tiếp thì đăng ký lại. |

## Chủ đề hiện có

| topic | Dữ liệu | Hàm |
|---|---|---|
| `daemon` | `version`, `pid` | `uptime` (giây) |
| `claude-usage` | Phiên, giới hạn và token cho đồng hồ Claude; xem lại mỗi 20 giây | |
| `agenthq` | Dự án, phiên và agent cho Claude Agent HQ; xem lại mỗi 2 giây | |
| `sysinfo` | CPU, RAM, swap (byte), tốc độ mạng (byte/giây) và lịch sử 30 mẫu; đọc mỗi 1,5 giây. `cpu` và `net` là `null` ở lần đầu | |
| `sysinfo-detail` | `uptime` (giây), `load`, `cpuMhz`; đọc mỗi 1,5 giây | |

## Vòng đời module

Module chạy trong thread riêng, bắt đầu khi có người đăng ký đầu tiên và dừng khi người cuối cùng rời đi (kể cả do mất kết nối). Client không đọc kịp, để dồn quá 256 dòng, sẽ bị ngắt.

Module chỉ đọc và gửi đều đặn: thêm một dòng vào `crates/quantumd/src/modules.rs`. Module có hàm gọi: cài trait `Module` trong `crates/quantumd/src/hub.rs` rồi `hub.add(...)` trong `main.rs`. Trong `run`, dùng `feed.publish` để gửi trạng thái và `feed.wait` để chờ; `wait` trả `false` thì thoát.

## Ví dụ

```
< {"v":1,"type":"hello","server":"0.1.0"}
> {"v":1,"type":"subscribe","topic":"daemon"}
< {"v":1,"type":"event","topic":"daemon","data":{"version":"0.1.0","pid":4242}}
> {"v":1,"type":"call","id":1,"topic":"daemon","method":"uptime"}
< {"v":1,"type":"result","id":1,"data":37}
```

Thử bằng tay: `quantumctl watch daemon`, `quantumctl call daemon uptime`.
