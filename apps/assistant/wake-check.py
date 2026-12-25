#!/usr/bin/env python3
"""Thử câu gọi bằng giọng của bạn: nói vào micro, xem máy chép ra gì và trợ lý có thức không. Ctrl+C để thoát.

Chạy: ~/.local/share/quantum/assistant/venv/bin/python apps/assistant/wake-check.py
Chỉ chạy trên máy: không ghi âm ra đĩa, không gửi gì đi.
"""
import voiced
from speech import after_wake


def show(text):
    print(f"{'THỨC ' if after_wake(text) is not None else 'bỏ qua'}  {text!r}", flush=True)


voiced.emit = lambda event, **data: None
try:
    engines = voiced.Engines().get()
    print("Đang nghe. Thử nói «Alex ơi», «Này Alex», «Trợ lý ơi»...", flush=True)
    voiced.Ear(engines).wake(show)
except KeyboardInterrupt:
    pass
except voiced.Fail as e:
    raise SystemExit(f"Lỗi: {e.code} {e.detail}")
