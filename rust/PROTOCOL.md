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
| `sysinfo` | CPU, RAM, swap (byte), tốc độ mạng (byte/giây), ổ đĩa `/` (`disk`: total, used) và lịch sử 30 mẫu; đọc mỗi 1,5 giây. `cpu` và `net` là `null` ở lần đầu | |
| `sysinfo-detail` | `uptime` (giây), `load`, `cpuMhz`, `procs` (5 tiến trình con CPU cao nhất) và `apps` (5 chương trình); đọc mỗi 1,5 giây | |
| `activity` | CPU por núcleo y total, memoria, red, disco, batería y la lista de procesos (pid, nombre, usuario, CPU %, memoria, E/S, app, `start` = hora de inicio); cada 2 s mientras alguien escucha | `term`, `kill` {procs: [{pid, start, name}]}: envía SIGTERM o SIGKILL. Solo toca procesos que siguen siendo los mismos (pid, hora de inicio y nombre) y nunca a quantumd ni a qs. Devuelve `sent` |
| `browser` | Sin datos: solo llamadas para las pestañas de Brave por el puerto de depuración 127.0.0.1:9222. Requiere Brave con `--remote-debugging-port=9222` | `list` → {ok, tabs: [{title, url}], error}; `map` → {ok, labels: {pid: nombre}, error}. `map` abre y cierra una pestaña temporal |
| `settings` | Toàn bộ `settings.json`, cộng giá trị mặc định cho khoá còn thiếu. Đây là bên **duy nhất** ghi file; sửa bằng tay cũng được nhận (inotify) | `get`; `set` {section, key, value}; `setPath` {path, value}; `setMany` {obj}; `setUi` {key, value}; `setPinned` {list}; `setStacks` {list}; `setUsage` {usage} |
| `updates` | `count`, `quantumCount`, `list` ([{name, from, to, quantum}]), `rebootPackages`, `checking`. Kiểm tra lần đầu sau 2 phút kể từ khi có người nghe, rồi mỗi 3 ngày; file báo khởi động lại được đọc mỗi giây | `check`: kiểm tra ngay |
| `weather` | Sin datos: solo llamadas | `get` {city}: `place`, `temp`, `feels`, `high`, `low`, `code`, `day`, `updated` (ms). Ciudad vacía = por IP. Un dato vale 30 min por ciudad; sin red devuelve el último bueno. Escribe `<estado>/quantum/location` |
| `health` | `{unidad o proceso: estado}`: `iwd`, `bluetooth`, `pipewire`, `wireplumber` (estado de systemd, por D-Bus) y `wl-paste --watch` (active/inactive). Solo se envía al cambiar; una unidad sin bus no aparece | |
| `info` | Sin datos: solo llamadas | `about` (texto: os, osver, kernel, host, model, vendor, year, chassis, cpu, cores, gpu, ver, user, session, up); `battery` (cycles, full, design, unit, conservation, conservationPath); `users` ([{name, full, groups}]); `storage` (total, used y tamaño de cada carpeta); `disks` ({lsblk, inodes}); `apps` ({id de .desktop: paquete, flatpak, local o vacío}); `search` {q, apps: [{id, name, genericName, keywords, comment, categories}]} → ids de las apps que encajan, mejor primero |
| `info` | `calc` {q} → texto del resultado (conversión o cálculo) o `null` |
| `info` | `icon_packs` {packs: [{pkg, dir}]} → nombres de paquete de iconos instalados |
| `theme` | Paleta de la interfaz (`dark` y `colors`, con los nombres de services/Theme.qml). Sale de `colors.json` de quantum-theme y del modo y acento de los ajustes; se recalcula al cambiar cualquiera de los dos | |

### `hypr`

Chỉ có lời gọi, gửi thẳng vào socket lệnh của Hyprland (không mở `hyprctl`). `address` là `0x…` (thập lục phân); chỗ ghi `address?` thì bỏ trống nghĩa là cửa sổ đang hoạt động. Lỗi của Hyprland trả về `failed` kèm nguyên văn.

| Hàm | `params` |
|---|---|
| `activate` | `{address, warp?}` |
| `minimize`, `toggle_size`, `close`, `hide_others` | `{address?}` |
| `show_all`, `devices` | — (`devices` trả JSON của `hyprctl devices -j`) |
| `refit` | `{side: top\|bottom\|left\|right, delta}` |
| `set_cursor` | `{theme, size}` |
| `eval`, `dispatch` | `{code}` — Lua nguyên văn, cho phần chưa có hàm riêng |
| `input` | `{mouse, touchpad, keyboard}` — các mục trong settings.json; tên touchpad do daemon tự hỏi |
| `monitor` | `{output, mode, place, scale}` |
| `shader` | `{temperature: K\|null, brightness, contrast, gamma, saturation}` — daemon tự viết file |
| `look` | `{animations, borderSize, opacity, blur}` |
| `double_click` | `{action: fill\|minimize\|none}` |
| `bar_colors` | `{bar, text, idle}` dạng `rgba(rrggbbaa)` |

### `guard`

`{sleepGuard, idle}`: daemon đang giữ inhibitor để khoá trước khi ngủ, và tự theo dõi lúc rảnh. Khi không có chủ đề này shell dùng `scripts/sleep-lock.sh` như cũ.

`record`: `{active, startedAt}` (ms) — `screen-record.sh` ghi pid vào `$XDG_RUNTIME_DIR/screen-record.pid`; daemon theo dõi bằng inotify và pidfd, không hỏi định kỳ.

`backup`: `{running, progress, error, failures, last}`; hàm `run`. Đích và bật/tắt tự động lấy từ settings.json; daemon tự chạy mỗi ngày.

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

## quantumctl và `qs ipc`

`quantumctl call <target> <hàm> [tham số…]`: nếu `<target>` không nằm trong bảng chủ đề ở trên (`proto::TOPICS`) thì quantumctl chạy `qs -c caelestia ipc call …` với nguyên các tham số (đổi cấu hình bằng `QS_CONFIG`). Đường này không cần daemon.
