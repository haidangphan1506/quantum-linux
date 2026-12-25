"""Xử lý lời nói dạng chữ: nhận câu gọi tên, và cắt câu trả lời thành từng câu đọc được."""
import re
import unicodedata

# «ơi» là bắt buộc khi gọi thẳng, để «trợ lý giám đốc…» trên TV không đánh thức. Có thể nằm giữa đoạn,
# vì tiếng TV hay dính liền phía trước. Các dạng «ý», «lí», «nay» là lỗi nghe đã gặp.
# Bộ nghe chỉ biết tiếng Việt nên chép «Alex» theo nhiều cách. Thêm cách mới: chạy wake-check.py để xem máy nghe ra gì.
ALEX = r"(?:alex|alec|alick|a ?(?:lếch|léc|lết|lích|leck))"
NAME = rf"(?:trợ (?:lý|lí|ý)|{ALEX})"
CALL = re.compile(rf"\b{NAME} (?:ơi|ới|ời)\b[\s,.!?]*|^(?:này|nay) {NAME}\b[\s,.!?]*", re.I)
STOP = re.compile(r"(?:thôi|dừng|dừng lại|ngừng|ngừng lại|im|im đi|im lặng|được rồi|thôi được rồi|không cần nữa)"
                  r"(?: (?:đi|nhé|nha|bạn|được rồi|cảm ơn))*", re.I)


def after_wake(text):
    """Phần nói sau câu gọi ("" nếu chỉ gọi tên); None nếu không gọi trợ lý."""
    text = unicodedata.normalize("NFC", text)
    found = list(CALL.finditer(text))
    if not found:
        return None
    rest = text[found[-1].end():].strip()
    return rest[:1].upper() + rest[1:]


def is_stop(text):
    return bool(STOP.fullmatch(text.strip(" .,!")))


END = re.compile(r"(?<=[.!?…:;])\s+|\n+")
FENCE = "```"
CODE_NOTE = "Đoạn mã mình để trên màn hình."
EMOJI = re.compile("[\U0001F000-\U0001FAFF\u2600-\u27BF\uFE0F\u200D]")


def clean(text):
    """Bỏ Markdown và ký hiệu; trả "" nếu không còn gì để đọc."""
    text = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", text)
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"https?://\S+", "đường liên kết", text)
    text = re.sub(r"^\s*(#{1,6}|>|[-*+•]|\d+[.)])\s+", "", text)
    text = re.sub(r"\*\*|__|[*`|]", "", text)
    text = EMOJI.sub("", text)
    text = re.sub(r"(?<=\d)\s*%", " phần trăm", text)
    text = re.sub(r"\s*°\s*C\b", " độ xê", text)
    text = text.replace("&", " và ").replace("°", " độ")
    text = re.sub(r"\s+", " ", text).strip()
    return text if re.search(r"[^\W\d]|^\d+[^.)]*$", text) else ""


class Splitter:
    """Nhận chữ chảy về, trả ra từng câu trọn vẹn. Khối mã được thay bằng một câu báo."""

    def __init__(self):
        self.buf = ""
        self.code = False

    def feed(self, text, last=False):
        self.buf += text
        out = []
        while True:
            at = self.buf.find(FENCE)
            if self.code:
                if at < 0:
                    # giữ hai ký tự cuối: dấu đóng có thể bị cắt giữa hai mẩu
                    self.buf = "" if last else self.buf[-2:]
                    break
                self.buf = self.buf[at + 3:]
                self.code = False
                continue
            if at < 0:
                out += self._cut(last)
                break
            rest = self.buf[at + 3:]
            self.buf = self.buf[:at]
            out += self._cut(True)
            out.append(CODE_NOTE)
            self.buf = rest
            self.code = True
        return [s for s in map(clean, out) if s]

    def _cut(self, last):
        parts = END.split(self.buf)
        if last:
            self.buf = ""
            return parts
        self.buf = parts.pop()
        return parts
