#!/usr/bin/env python3
"""Máy chủ MCP cho trợ lý: danh sách đầy đủ những gì Claude làm được trên máy.

Claude Code mở file này (xem Brain._open trong voiced.py). Nó không tự làm gì: mỗi lời gọi đi qua socket tới
voiced.py rồi tới services/AssistantActions.qml, nơi kiểm tra lại tham số, hỏi người dùng nếu cần, và thực hiện
bằng các dịch vụ sẵn có của shell. Không có công cụ nào nhận lệnh shell hay đường dẫn.
"""
import json
import os
import socket
import sys

# id các trang trong modules/personalize/Personalize.qml
PAGES = ["general", "system", "appearance", "desktop", "display", "wallpaper", "pet", "assistant", "lock", "wifi",
         "bluetooth", "bandwidth", "notifications", "sounds", "battery", "keyboard", "mouse", "trackpad", "language",
         "datetime", "apps", "login", "storage", "update", "about"]


def tool(name, description, required=(), /, **props):
    return {"name": name, "description": description,
            "inputSchema": {"type": "object", "properties": props, "required": list(required),
                            "additionalProperties": False}}


def enum(*values):
    return {"type": "string", "enum": list(values)}


PERCENT = {"type": "integer", "minimum": 0, "maximum": 100, "description": "Đặt đúng mức này"}
CHANGE = {"type": "integer", "minimum": -100, "maximum": 100, "description": "Tăng (dương) hoặc giảm (âm) so với hiện tại"}

TOOLS = [
    tool("status", "Giờ, ngày, pin, âm lượng, độ sáng, wifi, bluetooth, nhạc đang phát, số thông báo và bản cập nhật."),
    tool("weather", "Thời tiết hôm nay ở chỗ người dùng."),
    tool("volume", "Âm lượng loa. Chỉ đưa một tham số.", percent=PERCENT, change=CHANGE,
         mute={"type": "boolean", "description": "true: tắt tiếng, false: bật lại"}),
    tool("brightness", "Độ sáng màn hình. Chỉ đưa một tham số.", percent=PERCENT, change=CHANGE),
    tool("media", "Điều khiển nhạc hoặc video đang mở. stop: tắt hẳn.", ["action"],
         action=enum("play", "pause", "stop", "next", "previous")),
    tool("play_music", "Tìm trên YouTube và phát tiếng của bài đầu tiên, thay cho bài đang phát do công cụ này mở. "
         "Dùng khi người dùng nhờ mở một bài, ca sĩ hay thể loại, hoặc nhờ phát nhạc mà không có gì đang mở "
         "(khi đó tự chọn từ khoá, vd. nhạc Việt nhẹ nhàng).", ["query"],
         query={"type": "string", "maxLength": 100, "description": "Từ khoá tìm, vd. Nơi này có anh Sơn Tùng"}),
    tool("open_app", "Mở một ứng dụng đã cài. Không thấy thì trả về danh sách ứng dụng để chọn lại.", ["name"],
         name={"type": "string", "maxLength": 60, "description": "Tên ứng dụng, vd. Firefox"}),
    tool("open_panel", "Mở một phần của desktop.", ["panel"],
         panel=enum("control_center", "wifi", "bluetooth", "clipboard", "wallpapers", "launchpad", "overview",
                    "activity_monitor", "store")),
    tool("open_settings", "Mở trang cài đặt.", ["page"], page=enum(*PAGES)),
    tool("switch", "Bật hoặc tắt một chế độ. Tắt wifi, tắt bluetooth và chế độ game cần người dùng bấm xác nhận.",
         ["target", "on"], target=enum("dark_mode", "night_light", "do_not_disturb", "wifi", "bluetooth", "game_mode"),
         on={"type": "boolean"}),
    tool("lock_screen", "Khoá màn hình. Người dùng phải bấm xác nhận."),
]
NAMES = {t["name"] for t in TOOLS}


def call(name, args):
    if name not in NAMES or not isinstance(args, dict):
        return "Không có công cụ này."
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.settimeout(40)
            s.connect(os.environ["QUANTUM_ASSISTANT_SOCKET"])
            s.sendall(json.dumps({"name": name, "args": args}).encode() + b"\n")
            with s.makefile(encoding="utf-8") as f:
                return f.readline().strip() or "Không làm được."
    except (OSError, KeyError) as e:
        return f"Không làm được: {e}"


def main():
    for line in sys.stdin:
        try:
            d = json.loads(line)
        except ValueError:
            continue
        method, rid, params = d.get("method"), d.get("id"), d.get("params") or {}
        if rid is None:
            continue
        reply = {"jsonrpc": "2.0", "id": rid}
        if method == "initialize":
            reply["result"] = {"protocolVersion": params.get("protocolVersion", "2025-06-18"),
                               "capabilities": {"tools": {}}, "serverInfo": {"name": "quantum", "version": "1"}}
        elif method == "tools/list":
            reply["result"] = {"tools": TOOLS}
        elif method == "tools/call":
            text = call(params.get("name"), params.get("arguments") or {})
            reply["result"] = {"content": [{"type": "text", "text": text}]}
        elif method == "ping":
            reply["result"] = {}
        else:
            reply["error"] = {"code": -32601, "message": "method not found"}
        print(json.dumps(reply, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
