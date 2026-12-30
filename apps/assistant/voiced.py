#!/usr/bin/env python3
"""Trợ lý giọng nói của Quantum: micro -> chữ -> Claude -> loa.

services/Assistant.qml mở tiến trình này (qua quantum-assistant) và nói chuyện bằng JSON từng dòng.

Nhận (stdin):
  {"cmd":"listen"}                   mở micro, nghe một câu (đầu cuộc nói chuyện thì chào trước)
  {"cmd":"finish"}                   nói xong rồi: gửi luôn phần đã nghe (chưa nói gì thì thôi)
  {"cmd":"stop"}                     ngừng mọi thứ: nghe, nghĩ, nói
  {"cmd":"text","text":"..."}        hỏi bằng chữ
  {"cmd":"reset"}                    quên cuộc nói chuyện
  {"cmd":"config","model":"sonnet","voice":true,"speed":1.0,"wake":false,"barge":true,"follow":true,"actions":true,
   "botName":"Alex","userName":"Hải"}
  {"cmd":"result","id":1,"text":"..."}     kết quả của event action
  {"cmd":"say","text":"..."}         đọc thêm một câu trong lượt đang chạy
Gửi (stdout), khoá "event":
  state (idle|listening|thinking|speaking), level (0..1), heard, delta, done, error (code, detail),
  mic (open: micro đang mở hay không, tính cả lúc chờ gọi tên),
  action (id, name, args: Claude nhờ shell làm một việc), action-cancel (id)

Rảnh tay:
  wake   lúc nghỉ, micro mở và chờ câu «Trợ lý ơi». Mọi lời khác bị bỏ ngay trên máy: không ghi, không gửi.
  barge  lúc trợ lý đang nói, nghe qua micro đã khử vọng (echo.conf) để người dùng chen ngang được.
  follow trả lời xong một câu được nói bằng giọng thì nghe tiếp; không ai nói thì nghỉ.

Âm thanh chỉ ở trong bộ nhớ, không ghi ra đĩa và không gửi đi; chỉ phần chữ được gửi tới Claude.
Claude không đọc được file và không chạy được lệnh. Bật "actions" thì có thêm danh sách cố định trong actions.py.
"""
import array
import collections
import json
import os
import queue
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time

from speech import Splitter, after_wake, is_stop

HOME = os.path.expanduser("~")
APP = os.path.dirname(os.path.realpath(__file__))
MODELS = os.path.join(os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share", "quantum/assistant/models")
WORKDIR = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "quantum/assistant")
ASR = MODELS + "/sherpa-onnx-zipformer-vi-int8-2025-04-20"
TTS = MODELS + "/vits-piper-vi_VN-vais1000-medium"

RATE = 16000            # micro
WINDOW = 512            # mẫu mỗi lần đưa vào bộ phát hiện tiếng nói (silero cố định 512)
PREROLL = RATE * 3 // 10    # lấy lùi 0,3 s: bộ phát hiện hay cắt mất phụ âm đầu
SILENCE = 1.2           # im chừng này giây là nói xong; thấp quá thì ngừng nghĩ một nhịp đã bị cắt câu
WAIT_SPEECH = 7         # mở micro mà không ai nói
MAX_SPEECH = 30
IDLE_QUIT = 600         # nghỉ 10 phút thì thoát, trả lại RAM; lần sau là cuộc nói chuyện mới
ACTION_WAIT = 35        # shell phải trả lời, kể cả lúc chờ người dùng bấm xác nhận
CLAUDE_QUIET = 45       # Claude không gửi gì trong chừng này giây
BARGE = 5               # số khối (32 ms) có tiếng người liên tiếp thì coi là chen ngang, không phải tiếng động
BARGE_PREROLL = RATE * 8 // 10  # lúc hai bên cùng nói, đầu câu nhỏ và nhận ra muộn hơn: lấy lùi nhiều hơn
ECHO_LEARN = 1.2        # giây đầu bộ khử vọng còn đang học tiếng loa: chưa nhận chen ngang
ECHO_MIC = "quantum_assistant_mic"
RETRIES = 4             # claude tự thử lại 10 lần (hơn 1 phút); báo mất mạng sớm hơn

PROMPT = (
    "Bạn là trợ lý giọng nói tiếng Việt trên máy tính Linux của người dùng, xưng \"mình\". "
    "Giọng ấm áp, điềm đạm và thân thiện, như một người bạn đáng tin cạnh bên; không khô cứng, cũng không vồn vã. "
    "Câu trả lời được đọc thành tiếng: nói tự nhiên, 1 đến 3 câu ngắn, chỉ dài hơn khi được yêu cầu. "
    "Khi báo nhiều thông tin (giờ, pin, wifi, thông báo, thời tiết...), tách thành từng ý nhỏ, mỗi ý một câu ngắn "
    "riêng, nghỉ một nhịp giữa các ý; không nối cả chuỗi bằng dấu phẩy hay chữ \"và\" thành một hơi dài. "
    "Không dùng Markdown, danh sách, biểu tượng cảm xúc hay ký hiệu lệnh. Nếu buộc phải đưa lệnh hoặc mã, "
    "đặt nó trong một khối ``` riêng (hiện trên màn hình, không đọc). "
    "Câu của người dùng thường do máy nghe chép lại: thiếu dấu câu, từ tiếng Anh hay bị nghe thành từ khác. "
    "Hãy đoán ý theo ngữ cảnh; không chắc thì hỏi lại một câu ngắn. "
)
NO_ACTIONS = (
    "Bạn không có công cụ nào: không xem được file, màn hình, pin, giờ giấc và không điều khiển được máy. "
    "Nếu được nhờ việc đó, nói thẳng là chưa làm được."
)
ACTIONS = (
    "Bạn có một số công cụ để xem tình trạng máy và điều khiển desktop. Chỉ dùng khi người dùng nhờ rõ ràng, và gọi luôn, "
    "không nói trước là sắp làm. Làm xong thì báo lại bằng một câu rất ngắn theo đúng kết quả công cụ trả về; "
    "nếu kết quả là không được hoặc bị từ chối thì nói thật, đừng thử cách khác. Muốn biết giờ, ngày, pin thì dùng công cụ status. "
    "Ngoài các công cụ này bạn không xem được file hay màn hình, không chạy lệnh, không xoá gì và không tắt máy được: "
    "được nhờ thì nói thẳng là không làm được."
)


def persona(bot, user):
    """Tên trợ lý và tên người dùng: nằm trong system prompt nên cuộc nói chuyện mới vẫn nhớ."""
    who = f"Tên bạn là {bot}. " if bot else ""
    if not user:
        return who + "Gọi người dùng là \"bạn\". "
    return who + f"Người dùng tên là {user}: gọi là {user} hoặc \"bạn\", đừng câu nào cũng nhắc tên. "


def greeting(bot, user):
    ask = f"mình là {bot}. Mình" if bot else "mình"
    return f"Chào {user or 'bạn'}, {ask} giúp gì được cho bạn?"


SAY = {
    "offline": "Mình mất mạng rồi, bạn kiểm tra kết nối nhé.",
    "limit": "Claude đã hết lượt dùng, bạn chờ một lúc nữa nhé.",
    "no-login": "Bạn cần đăng nhập Claude trước đã.",
    "no-claude": "Máy chưa có lệnh Claude.",
}


class Fail(Exception):
    def __init__(self, code, detail=""):
        super().__init__(code)
        self.code = code
        self.detail = detail


out_lock = threading.Lock()


def emit(event, **data):
    line = json.dumps({"event": event, **data}, ensure_ascii=False)
    with out_lock:
        try:
            print(line, flush=True)
        except (BrokenPipeError, ValueError):
            os._exit(0)     # shell đã tắt


def kill(proc):
    if proc and proc.poll() is None:
        proc.kill()
    if proc:
        proc.wait()


def loudness(raw):
    """Độ to 0..1 của một khối s16le."""
    s = array.array("h", raw[:len(raw) // 2 * 2])
    if not s:
        return 0.0
    rms = (sum(x * x for x in s) / len(s)) ** 0.5
    return round(min(1.0, rms / 6000), 2)


class Engines:
    """Bộ nghe, bộ đọc: nạp nền một lần (khoảng 2 giây), ai cần thì chờ."""

    def __init__(self):
        self.ready = threading.Event()
        self.error = None
        self.so = self.np = self.asr = self.tts = None
        threading.Thread(target=self._load, daemon=True).start()

    def _load(self):
        try:
            import numpy as np
            import sherpa_onnx as so
            for need in (ASR, TTS, MODELS + "/silero_vad.onnx"):
                if not os.path.exists(need):
                    raise FileNotFoundError(need)
            self.np, self.so = np, so
            self.asr = so.OfflineRecognizer.from_transducer(
                encoder=ASR + "/encoder-epoch-12-avg-8.int8.onnx",
                decoder=ASR + "/decoder-epoch-12-avg-8.onnx",
                joiner=ASR + "/joiner-epoch-12-avg-8.int8.onnx",
                tokens=ASR + "/tokens.txt", num_threads=2)
            vits = so.OfflineTtsVitsModelConfig(
                model=TTS + "/vi_VN-vais1000-medium.onnx", tokens=TTS + "/tokens.txt",
                data_dir=TTS + "/espeak-ng-data")
            self.tts = so.OfflineTts(so.OfflineTtsConfig(
                model=so.OfflineTtsModelConfig(vits=vits, num_threads=2)))
        except Exception as e:      # thiếu gói, thiếu model, model hỏng: đều là «chưa cài xong»
            self.error = Fail("no-voice", str(e))
        self.ready.set()

    def get(self):
        self.ready.wait()
        if self.error:
            raise self.error
        return self

    def vad(self, barge=False):
        cfg = self.so.VadModelConfig()
        cfg.silero_vad.model = MODELS + "/silero_vad.onnx"
        cfg.silero_vad.min_silence_duration = SILENCE
        cfg.silero_vad.max_speech_duration = MAX_SPEECH
        if barge:       # tiếng người còn lại sau khử vọng yếu hơn; thấp hơn 0,3 thì bắt nhầm tiếng loa sót
            cfg.silero_vad.threshold = 0.3
            cfg.silero_vad.min_speech_duration = 0.1
        cfg.sample_rate = RATE
        return self.so.VoiceActivityDetector(cfg, buffer_size_in_seconds=MAX_SPEECH + 10)

    def transcribe(self, samples):
        if len(samples) < RATE // 5:    # dưới 0,2 s thì model báo lỗi, mà cũng chẳng thành lời
            return ""
        st = self.asr.create_stream()
        st.accept_waveform(RATE, samples)
        self.asr.decode_stream(st)
        text = st.result.text.strip().lower()
        return text[:1].upper() + text[1:]

    def pcm(self, sentence, speed):
        a = self.tts.generate(sentence, sid=0, speed=speed)
        x = self.np.clip(self.np.asarray(a.samples, dtype=self.np.float32), -1, 1)
        return (x * 32767).astype("<i2").tobytes(), a.sample_rate


class EchoCancel:
    """Micro ảo đã trừ tiếng loa. Chỉ chạy trong lúc trợ lý nói, vì nó giữ micro mở."""

    def __init__(self):
        self.proc = None

    def start(self):
        if self.proc and self.proc.poll() is None:
            return
        try:
            self.proc = subprocess.Popen(
                ["pipewire", "-c", APP + "/echo.conf"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError:         # không dùng PipeWire: chỉ ngắt bằng phím
            self.proc = None

    def wait(self, cancel):
        """Chờ micro ảo xuất hiện; False nếu máy không khử vọng được."""
        end = time.monotonic() + 3
        while self.proc and self.proc.poll() is None and time.monotonic() < end and not cancel.is_set():
            try:
                out = subprocess.run(["pactl", "list", "short", "sources"], capture_output=True, text=True,
                                     timeout=2).stdout
            except (OSError, subprocess.TimeoutExpired):
                return False
            if ECHO_MIC in out:
                return True
            time.sleep(0.05)
        return False

    def stop(self):
        kill(self.proc)
        self.proc = None


mic_lock = threading.Lock()
mics = set()


def mic(ear, on):
    """Báo micro mở hay đóng; hai lượt nối nhau thì có lúc hai Ear cùng mở."""
    with mic_lock:
        before = bool(mics)
        (mics.add if on else mics.discard)(ear)
        if bool(mics) != before:
            emit("mic", open=on)


class Ear:
    """Một lần mở micro. listen(): nghe một câu; wake(): nghe mãi, trả từng đoạn cho on_text."""

    def __init__(self, engines, source=None):
        self.engines = engines
        self.source = source
        self.cancel = threading.Event()
        self.finish = threading.Event()
        self.go = threading.Event()     # đang chờ chen ngang thì chuyển sang nghe hẳn
        self.live = False
        self.proc = None

    def close(self):
        self.cancel.set()
        if self.proc and self.proc.poll() is None:
            self.proc.kill()

    def _open(self):
        if self.engines.ready.is_set():
            self.engines.get()      # chưa cài thì báo ngay, khỏi mở micro
        try:
            self.proc = subprocess.Popen(
                ["parec", "--format=s16le", f"--rate={RATE}", "--channels=1", "--latency-msec=30",
                 "--client-name=Quantum Assistant"] + (["-d", self.source] if self.source else []),
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except FileNotFoundError:
            raise Fail("no-mic", "parec")
        if self.cancel.is_set():
            kill(self.proc)
            return b""
        # parec treo khi không có nguồn âm thanh nào: không có dữ liệu trong 4 giây coi như không có micro
        first = threading.Timer(4, self.proc.kill)
        first.daemon = True
        first.start()
        chunk = self._read()
        first.cancel()
        if len(chunk) < WINDOW * 2 and not self.cancel.is_set():
            raise Fail("no-mic")
        self.live = True
        mic(self, True)
        return chunk

    def _read(self):
        return self.proc.stdout.read(WINDOW * 2)

    def _shut(self):
        kill(self.proc)
        self.live = False
        mic(self, False)

    def listen(self, on_barge=None):
        """Trả về chữ nghe được, "" nếu không có ai nói.

        on_barge: chờ không giới hạn; gọi hàm này ngay khi chắc là có người chen ngang, rồi nghe tiếp hết câu.
        """
        try:
            return self._listen(on_barge, self._open())
        finally:
            self._shut()

    def _listen(self, on_barge, chunk):
        if self.cancel.is_set():
            return ""
        e = self.engines.get()      # micro đã thu vào ống trong lúc chờ nạp, không mất lời
        np, vad = e.np, e.vad(on_barge is not None)
        preroll = BARGE_PREROLL if on_barge else PREROLL
        heard = Tape(np)
        silent = True               # toàn số 0: micro đang bị tắt tiếng
        speech = False
        tick = run = since = 0
        while not self.cancel.is_set() and not self.finish.is_set():
            if len(chunk) < WINDOW * 2:
                raise Fail("no-mic")
            x = heard.add(chunk)
            silent = silent and not x.any()
            # chưa học xong thì đưa vào toàn im lặng, để tiếng loa sót không dính sang sau
            learned = not on_barge or heard.total > ECHO_LEARN * RATE
            vad.accept_waveform(x if learned else np.zeros_like(x))
            if on_barge:
                run = run + 1 if vad.is_speech_detected() else 0
                if run >= BARGE or self.go.is_set():
                    on_barge()
                    on_barge = None
                    speech = run > 0
                    since = heard.total
                else:
                    while not vad.empty():      # tiếng động ngắn
                        vad.pop()
                    if not run:
                        heard.trim(3 * RATE)
            else:
                if not vad.empty():
                    break
                speech = speech or vad.is_speech_detected()
                if not speech and heard.total - since > WAIT_SPEECH * RATE:
                    break
                tick += 1
                if tick % 2 == 0:       # khoảng 15 lần mỗi giây
                    emit("level", v=loudness(chunk))
            chunk = self._read()
        kill(self.proc)             # đóng micro trước khi nhận dạng
        if self.cancel.is_set():
            return ""
        vad.flush()
        if vad.empty():
            if silent and heard.total > 2 * RATE:
                raise Fail("mic-muted")
            return ""
        start = vad.front.start
        end = 0
        while not vad.empty():
            end = vad.front.start + len(vad.front.samples)
            vad.pop()
        return e.transcribe(heard.cut(start - preroll, end))

    def wake(self, on_text):
        try:
            chunk = self._open()
            if self.cancel.is_set():
                return
            e = self.engines.get()
            vad, heard = e.vad(), Tape(e.np)
            while not self.cancel.is_set():
                if len(chunk) < WINDOW * 2:
                    raise Fail("no-mic")
                vad.accept_waveform(heard.add(chunk))
                while not vad.empty() and not self.cancel.is_set():
                    seg = vad.front
                    start, size = seg.start, len(seg.samples)
                    vad.pop()
                    on_text(e.transcribe(heard.cut(start - PREROLL, start + size)))
                if not vad.is_speech_detected():
                    heard.trim(3 * RATE)
                chunk = self._read()
        finally:
            self._shut()


class Tape:
    """Âm thanh gần đây trong RAM, tra theo vị trí tính từ lúc mở micro (như vị trí của VAD)."""

    def __init__(self, np):
        self.np = np
        self.blocks = collections.deque()
        self.base = 0       # vị trí của khối đầu còn giữ
        self.total = 0

    def add(self, chunk):
        x = self.np.frombuffer(chunk, dtype="<i2").astype(self.np.float32) / 32768
        self.blocks.append(x)
        self.total += len(x)
        return x

    def trim(self, keep):
        while self.total - self.base > keep:
            self.base += len(self.blocks.popleft())

    def cut(self, start, end):
        x = self.np.concatenate(self.blocks)
        return x[max(0, start - self.base):max(0, end - self.base)]


class Mouth:
    """Đọc từng câu: một luồng tạo tiếng câu sau trong lúc luồng kia đang phát câu trước."""

    def __init__(self, engines, on_start, on_end, on_error):
        self.engines = engines
        self.on_start, self.on_end, self.on_error = on_start, on_end, on_error
        self.speed = 1.0
        self.turn = 0
        self.proc = None
        self.owner = 0      # lượt đang giữ tiến trình pacat
        self.lock = threading.Lock()
        self.texts = queue.Queue()
        self.sounds = queue.Queue(maxsize=3)
        threading.Thread(target=self._synth, daemon=True).start()
        threading.Thread(target=self._play, daemon=True).start()

    def say(self, turn, sentence):
        self.texts.put((turn, sentence))

    def end(self, turn):
        self.texts.put((turn, None))

    def stop(self, turn):
        """Im ngay; mọi câu của lượt cũ bị bỏ."""
        with self.lock:
            self.turn = turn
            if self.proc:
                self.proc.kill()

    def _synth(self):
        while True:
            turn, sentence = self.texts.get()
            if turn != self.turn:
                continue
            item = None
            if sentence is not None:
                try:
                    item = self.engines.get().pcm(sentence, self.speed)
                except Fail as e:
                    self.on_error(turn, e)
                    continue
                except Exception as e:
                    self.on_error(turn, Fail("voice", str(e)))
                    continue
                if not item[0]:
                    continue
            self.sounds.put((turn, item))

    def _open(self, turn, rate):
        with self.lock:
            if turn != self.turn:
                return False
            self.owner = turn
            self.proc = subprocess.Popen(
                ["pacat", "--playback", "--raw", "--format=s16le", f"--rate={rate}", "--channels=1",
                 "--latency-msec=60", "--client-name=Quantum Assistant"],
                stdin=subprocess.PIPE, stderr=subprocess.DEVNULL)
        return True

    def _close(self):
        with self.lock:
            kill(self.proc)
            try:
                if self.proc:
                    self.proc.stdin.close()
            except OSError:     # phần chưa kịp ghi khi bị ngắt
                pass
            self.proc = None

    def _play(self):
        ahead = 0.0     # thời điểm phát hết phần đã ghi
        while True:
            turn, item = self.sounds.get()
            try:
                if turn != self.turn:
                    continue
                if self.proc and self.owner != turn:    # của lượt đã bị ngắt
                    self._close()
                    ahead = 0.0
                if item is None:
                    if self.proc:
                        self.proc.stdin.close()
                        # pacat đóng chậm tuỳ máy chủ âm thanh: tự tính lúc phát xong, chừa 0,4 s cho loa Bluetooth
                        try:
                            self.proc.wait(timeout=max(0, ahead - time.monotonic()) + 0.4)
                        except subprocess.TimeoutExpired:
                            pass
                    if turn == self.turn:
                        self.on_end(turn)
                    continue
                pcm, rate = item
                if not self.proc:
                    if not self._open(turn, rate):
                        continue
                    self.on_start(turn)
                step = rate // 15 * 2
                for i in range(0, len(pcm), step):
                    if turn != self.turn:
                        break
                    part = pcm[i:i + step]
                    now = time.monotonic()
                    ahead = max(ahead, now) + len(part) / 2 / rate
                    self.proc.stdin.write(part)
                    self.proc.stdin.flush()
                    emit("level", v=loudness(part))
                    # chỉ ghi trước 0,15 s để độ to khớp với tiếng đang phát
                    time.sleep(max(0, ahead - time.monotonic() - 0.15))
            except FileNotFoundError:
                self.on_error(turn, Fail("no-speaker", "pacat"))
            except (OSError, ValueError) as e:
                if turn == self.turn:       # không phải do mình ngắt
                    self.on_error(turn, Fail("no-speaker", str(e)))
            finally:
                if self.proc and (item is None or turn != self.turn or self.proc.poll() is not None):
                    self._close()
                    ahead = 0.0


def classify(text):
    t = (text or "").lower()
    if re.search(r"log ?in|logged|authenticat|api key|oauth|401", t):
        return "no-login"
    if re.search(r"limit|quota|429", t):
        return "limit"
    if re.search(r"connect|network|enotfound|econn|fetch failed|timed? ?out|offline", t):
        return "offline"
    return "claude"


class Bridge:
    """Chuyển lời gọi công cụ từ actions.py sang shell và đợi kết quả."""

    def __init__(self, allowed, on_music):
        self.allowed = allowed      # có đang trong một lượt không
        self.on_music = on_music    # nhạc vừa bắt đầu phát
        self.lock = threading.Lock()
        self.waiting = {}
        self.count = 0
        self.dir = tempfile.mkdtemp(prefix="quantum-assistant-", dir=os.environ.get("XDG_RUNTIME_DIR"))   # quyền 0700
        self.path = self.dir + "/actions"
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.bind(self.path)
        self.sock.listen(4)
        threading.Thread(target=self._serve, daemon=True).start()

    def _serve(self):
        while True:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self._one, args=(conn,), daemon=True).start()

    def _one(self, conn):
        try:
            with conn, conn.makefile("rw", encoding="utf-8") as f:
                d = json.loads(f.readline())
                f.write(self._run(str(d["name"]), d["args"]).replace("\n", " ") + "\n")
        except (OSError, ValueError, KeyError):
            pass

    def _run(self, name, args):
        box = queue.Queue()
        with self.lock:
            if not self.allowed():
                return "Người dùng đã ngắt."
            self.count += 1
            rid = self.count
            self.waiting[rid] = box
        emit("action", id=rid, name=name, args=args)
        try:
            text = box.get(timeout=ACTION_WAIT)
            if name == "play_music" and text.startswith("Đang") or name == "media" and args.get("action") == "play":
                self.on_music()
            return text
        except queue.Empty:
            emit("action-cancel", id=rid)
            return "Không làm được: hết giờ chờ."
        finally:
            with self.lock:
                self.waiting.pop(rid, None)

    def result(self, rid, text):
        with self.lock:
            box = self.waiting.get(rid)
        if box:
            box.put(text)

    def cancel(self):
        with self.lock:
            boxes = list(self.waiting.items())
        for rid, box in boxes:
            emit("action-cancel", id=rid)
            box.put("Người dùng đã ngắt.")

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)


class Brain:
    """Một tiến trình claude cho cả cuộc nói chuyện, nên câu sau nhớ câu trước."""

    def __init__(self, on_text, on_done, on_error):
        self.on_text, self.on_done, self.on_error = on_text, on_done, on_error
        self.model = "sonnet"
        self.names = ("", "")       # (tên trợ lý, tên người dùng)
        self.actions = None         # đường dẫn socket của Bridge, None là không cho điều khiển máy
        self.more = False           # tin nhắn vừa xong dừng để gọi công cụ, còn phần sau
        self.proc = None
        self.turn = None            # lượt đang chờ trả lời
        self.free = threading.Event()
        self.free.set()
        self.last = 0.0
        self.lock = threading.RLock()

    def _open(self):
        path = HOME + "/.local/bin:" + os.environ.get("PATH", "")
        exe = shutil.which("claude", path=path)
        if not exe:
            raise Fail("no-claude")
        os.makedirs(WORKDIR, exist_ok=True)
        self.proc = subprocess.Popen(
            [exe, "-p", *self._limits(), "--restricted", "--strict-mcp-config", "--tools", "",
             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
             "--include-partial-messages", "--effort", "low", "--model", self.model,
             "--system-prompt", PROMPT + persona(*self.names) + (ACTIONS if self.actions else NO_ACTIONS)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            cwd=WORKDIR, env={**os.environ, "PATH": path})
        threading.Thread(target=self._read, args=(self.proc,), daemon=True).start()

    def _limits(self):
        if not self.actions:
            return ["--safe-mode"]
        # --safe-mode tắt luôn MCP. Các cờ này vẫn chặn cài đặt, plugin và MCP riêng của người dùng.
        server = {"command": sys.executable, "args": ["-B", os.path.join(APP, "actions.py")],
                  "env": {"QUANTUM_ASSISTANT_SOCKET": self.actions}}
        return ["--setting-sources", "", "--disable-slash-commands", "--allowedTools", "mcp__quantum",
                "--mcp-config", json.dumps({"mcpServers": {"quantum": server}})]

    def _send(self, obj):
        self.proc.stdin.write(json.dumps(obj, ensure_ascii=False) + "\n")
        self.proc.stdin.flush()

    def warm(self):
        """Mở sẵn trong lúc người dùng còn đang nói. Có lỗi thì để ask() báo."""
        with self.lock:
            if not self.proc or self.proc.poll() is not None:
                try:
                    self._open()
                except (Fail, OSError):
                    self.proc = None

    def ask(self, turn, text):
        if not self.free.wait(3):   # lượt trước không chịu dừng
            self.close()
        with self.lock:
            if not self.proc or self.proc.poll() is not None:
                self._open()
            self.turn = turn
            self.free.clear()
            self.last = time.monotonic()
            try:
                self._send({"type": "user", "message": {"role": "user", "content": text}})
            except OSError as e:
                self.close()
                raise Fail("claude", str(e))

    def interrupt(self):
        with self.lock:
            if self.free.is_set() or not self.proc:
                return
            self.turn = None
            try:
                self._send({"type": "control_request", "request_id": str(time.monotonic()),
                            "request": {"subtype": "interrupt"}})
            except OSError:
                self.close()

    def close(self):
        with self.lock:
            proc, self.proc, self.turn = self.proc, None, None
            self.free.set()
        kill(proc)

    def _fail(self, proc, code, detail):
        with self.lock:
            if proc is not self.proc:
                return
            turn = self.turn
            self.close()
        if turn is not None:
            self.on_error(turn, Fail(code, detail))

    def check(self):
        """Gọi định kỳ: Claude im quá lâu."""
        with self.lock:
            stuck = not self.free.is_set() and time.monotonic() - self.last > CLAUDE_QUIET
            proc = self.proc
        if stuck:
            self._fail(proc, "offline", "timeout")

    def _read(self, proc):
        errs = []
        wrote = False       # tin nhắn đang nhận đã có chữ nào chưa
        t = threading.Thread(target=lambda: errs.extend(proc.stderr), daemon=True)
        t.start()
        for line in proc.stdout:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if proc is not self.proc:
                return
            self.last = time.monotonic()
            kind = d.get("type")
            if kind == "stream_event":
                ev = d.get("event") or {}
                delta = ev.get("delta") or {}
                turn = self.turn
                if delta.get("type") == "text_delta" and turn is not None:
                    wrote = True
                    self.on_text(turn, delta["text"])
                elif ev.get("type") == "message_start":
                    wrote = False
                elif ev.get("type") == "message_delta":
                    self.more = delta.get("stop_reason") == "tool_use"
                elif ev.get("type") == "message_stop" and self.more:
                    if turn is not None and wrote:
                        self.on_text(turn, "\n")    # đọc luôn câu đã viết trước khi gọi công cụ
                elif ev.get("type") == "message_stop" and turn is not None:
                    # chữ đã đủ; "result" còn đến sau hơn một giây, không chờ để đọc câu cuối
                    self.turn = None
                    self.on_done(turn)
            elif kind == "system" and d.get("subtype") == "api_retry" and d.get("attempt", 0) >= RETRIES:
                status = d.get("error_status")
                code = "offline" if status is None else classify(str(status) + " " + str(d.get("error")))
                self._fail(proc, code, str(d.get("error")))
                return
            elif kind == "result":
                with self.lock:
                    turn, self.turn = self.turn, None
                    self.free.set()
                if turn is None:        # lượt đã bị ngắt
                    continue
                if d.get("is_error"):
                    text = str(d.get("result") or d.get("errors") or "")
                    self.on_error(turn, Fail(classify(text), text[:300]))
                else:
                    self.on_done(turn)
        t.join(1)
        text = "".join(errs).strip()
        self._fail(proc, classify(text), text[-300:])


class Assistant:
    def __init__(self):
        self.lock = threading.RLock()
        self.turn = 0
        self.state = "idle"
        self.voice = True
        self.wake = False           # chờ gọi «Trợ lý ơi» lúc nghỉ
        self.barge = True           # cho chen ngang bằng giọng
        self.hands = False          # lượt này bắt đầu bằng giọng gọi hoặc chen ngang, không phải bằng phím
        self.asked = False          # câu trả lời kết thúc bằng câu hỏi
        self.follow = True          # trả lời xong thì nghe tiếp
        self.spoke = False          # lượt này người dùng nói bằng giọng, không phải gõ
        self.greeted = False        # đã chào trong cuộc nói chuyện này
        self.hello = None           # lượt đang đọc câu chào
        self.ear = None
        self.echo = EchoCancel()
        self.split = Splitter()
        self.used = time.monotonic()
        self.engines = Engines()
        self.mouth = Mouth(self.engines, self._speaking, self._spoken, self._mouth_error)
        self.brain = Brain(self._text, self._done, self._error)
        self.bridge = Bridge(lambda: self.brain.turn is not None, self._music)
        threading.Thread(target=self._watch, daemon=True).start()

    def _set(self, state):
        self.used = time.monotonic()
        if state != self.state:
            self.state = state
            emit("state", state=state)

    def _idle(self):
        """Hết việc: tắt khử vọng, và nếu đang bật gọi tên thì quay lại chờ."""
        self._close_ear()
        self.hands = False
        self._set("idle")
        threading.Thread(target=self._stop_echo, args=(self.turn,), daemon=True).start()
        if self.wake:
            self.ear = ear = Ear(self.engines)
            threading.Thread(target=self._wait_wake, args=(ear,), daemon=True).start()

    def _stop_echo(self, turn):
        with self.lock:
            if turn == self.turn and self.state == "idle":
                self.echo.stop()

    def _close_ear(self):
        if self.ear:
            self.ear.close()
            self.ear = None

    def _watch(self):
        while True:
            time.sleep(5)
            self.brain.check()
            with self.lock:
                if self.state != "idle" or time.monotonic() - self.used < IDLE_QUIT:
                    continue
                if not self.wake:
                    self.quit()
                elif self.brain.proc:       # còn phải chờ gọi tên: chỉ quên cuộc nói chuyện cũ
                    self.brain.close()
                    self.greeted = False
                    emit("forgot")

    def _new_turn(self):
        """Bỏ mọi việc đang làm và bắt đầu lượt mới."""
        self.turn += 1
        self._close_ear()
        self.asked = self.spoke = False
        self.mouth.stop(self.turn)
        self.brain.interrupt()
        self.bridge.cancel()
        self.split = Splitter()
        return self.turn

    # ---- lệnh từ shell
    def listen(self, hands=False):
        with self.lock:
            turn = self._new_turn()
            self.hands = hands
            self.ear = ear = Ear(self.engines)
            self._set("listening")
        threading.Thread(target=self.brain.warm, daemon=True).start()
        threading.Thread(target=self._listen, args=(turn, ear), daemon=True).start()

    def start(self):
        """Người dùng bấm phím hay nút micro: đầu cuộc nói chuyện thì chào rồi mới nghe."""
        with self.lock:
            # chưa cài bộ giọng nói thì listen() báo lỗi kèm nút cài
            if not self.greeted and not self.engines.error:
                self._hello(self._new_turn())
                return
        self.listen()

    def _hello(self, turn):
        """Đọc câu mở đầu rồi nghe (gọi trong self.lock)."""
        bot, user = self.brain.names
        line = (f"{bot or 'Mình'} nghe đây." if self.greeted else greeting(bot, user))
        self.greeted = True
        self.hello = turn
        self.hands = self.asked = True      # đọc xong thì _next() mở micro
        emit("delta", text=line)
        emit("done")
        if self._can_speak():
            self.mouth.say(turn, line)
            self.mouth.end(turn)
        else:
            self.listen(hands=True)

    def finish(self):
        with self.lock:
            if self.ear and self.state == "listening":
                self.ear.finish.set()

    def stop(self):
        with self.lock:
            self._new_turn()
            self._idle()

    def text(self, text, hands=False):
        text = text.strip()
        if not text:
            return
        with self.lock:
            turn = self._new_turn()
            self.greeted = True
            self.hands = self.spoke = hands     # hands ở đây là câu nói liền sau tên gọi
            self._set("thinking")
        threading.Thread(target=self._ask, args=(turn, text), daemon=True).start()

    def reset(self):
        self.stop()
        self.brain.close()
        self.greeted = False

    def config(self, d):
        model = str(d.get("model") or self.brain.model)
        actions = self.bridge.path if d.get("actions", bool(self.brain.actions)) else None
        names = tuple(" ".join(str(d.get(key, old)).split())[:40]
                      for key, old in zip(("botName", "userName"), self.brain.names))
        if (model, actions, names) != (self.brain.model, self.brain.actions, self.brain.names):
            self.brain.model, self.brain.actions, self.brain.names = model, actions, names
            self.reset()
        self.mouth.speed = min(2.0, max(0.5, float(d.get("speed", self.mouth.speed))))
        self.voice = bool(d.get("voice", self.voice))
        self.barge = bool(d.get("barge", self.barge))
        self.follow = bool(d.get("follow", self.follow))
        with self.lock:
            wake = bool(d.get("wake", self.wake))
            if wake != self.wake:
                self.wake = wake
                self.used = time.monotonic()
                if self.state == "idle":
                    self._idle()

    def say(self, text):
        with self.lock:
            if self.state != "idle":
                self._speak(self.turn, [text])

    def quit(self, *_):
        self.bridge.close()
        if self.ear:
            self.ear.cancel.set()
        for proc in (self.ear and self.ear.proc, self.mouth.proc, self.brain.proc, self.echo.proc):
            if proc and proc.poll() is None:
                proc.kill()
        os._exit(0)

    # ---- từng chặng của một lượt (chạy trên luồng riêng)
    def _wait_wake(self, ear):
        """Chờ gọi tên. Micro mất giữa chừng (rút tai nghe) thì thử lại mãi, không làm phiền."""
        while not ear.cancel.is_set():
            try:
                ear.wake(lambda text: self._called(ear, text))
            except Fail as e:
                if e.code == "no-voice":
                    with self.lock:
                        if ear is self.ear:
                            self.ear = None
                            self.wake = False
                            emit("error", code=e.code, detail=e.detail)
                    return
            except Exception as e:
                print("wake:", repr(e), file=sys.stderr, flush=True)
            ear.cancel.wait(5)

    def _called(self, ear, text):
        rest = after_wake(text)
        if rest is None:
            return
        with self.lock:
            if ear is not self.ear:
                return
            if is_stop(rest):
                return
            if rest:
                emit("heard", text=rest)
                self.text(rest, hands=True)
                return
            # chỉ gọi tên: chào (hoặc đáp một tiếng) rồi nghe
            turn = self._new_turn()
            emit("called")
            self._hello(turn)

    def _wait_barge(self, turn, ear):
        try:
            if not self.echo.wait(ear.cancel):
                return
            now = []
            cut_in = False          # chen giữa lúc đang đọc, không phải đáp sau khi đọc xong

            def barged():
                nonlocal cut_in
                with self.lock:
                    if ear is not self.ear or turn != self.turn or self.state != "speaking":
                        ear.close()
                        return
                    cut_in = not ear.go.is_set()
                    self.ear = None         # giữ micro này mở qua lượt mới
                    now.append(self._new_turn())
                    self.ear = ear
                    self.hands = True
                    self._set("listening")
            text = ear.listen(barged)
        except Exception as e:      # không chen ngang được thì vẫn còn phím
            if not isinstance(e, Fail):
                print("barge:", repr(e), file=sys.stderr, flush=True)
            text = ""
        if now:
            # câu quá ngắn («dừng lại đi») hay bị nghe méo vì loa còn đang nói: đừng đem hỏi Claude, cứ im
            # và nghe tiếp. Muốn dừng thì không nói gì thêm, muốn hỏi thì nhắc lại lúc đã yên.
            if cut_in and len(text.split()) <= 3 and not is_stop(text) and after_wake(text) is None:
                with self.lock:
                    if now[0] == self.turn:
                        self.listen(hands=True)
            else:
                self._heard(now[0], text)

    def _listen(self, turn, ear):
        try:
            text = ear.listen()
        except Fail as e:
            self._error(turn, e)
            return
        except Exception as e:      # lỗi lạ của bộ nghe: báo ra, đừng kẹt ở «đang nghe»
            self._error(turn, Fail("voice", str(e)))
            return
        self._heard(turn, text)

    def _heard(self, turn, text):
        with self.lock:
            if turn != self.turn:
                return
            self.ear = None
            self.spoke = self.greeted = True
            rest = after_wake(text)     # «Trợ lý ơi» nói cả lúc micro đã mở thì bỏ phần gọi
            text = text if rest is None else rest
            if not text or is_stop(text):
                self._idle()
                return
            emit("heard", text=text)
            self._set("thinking")
        self._ask(turn, text)

    def _ask(self, turn, text):
        try:
            self.brain.ask(turn, text)
        except Fail as e:
            self._error(turn, e)
        except OSError as e:
            self._error(turn, Fail("claude", str(e)))

    def _text(self, turn, text):
        with self.lock:
            if turn != self.turn:
                return
            self.used = time.monotonic()
            emit("delta", text=text)
            self.asked = text.rstrip().endswith("?") if text.strip() else self.asked
            self._speak(turn, self.split.feed(text))

    def _music(self):
        """Loa đang hát thì trả lời xong là nghỉ: mở micro nữa sẽ nghe lời bài hát và gửi cho Claude."""
        with self.lock:
            self.spoke = self.hands = False

    def _done(self, turn):
        with self.lock:
            if turn != self.turn:
                return
            emit("done")
            self._speak(turn, self.split.feed("", last=True))
            if self._can_speak():
                self.mouth.end(turn)
            else:
                self._next()

    def _can_speak(self):
        # chưa cài bộ giọng nói thì vẫn trò chuyện bằng chữ, không coi là lỗi
        return self.voice and not self.engines.error

    def _speak(self, turn, sentences):
        if self._can_speak():
            for s in sentences:
                self.mouth.say(turn, s)

    def _speaking(self, turn):
        with self.lock:
            if turn != self.turn:
                return
            self._set("speaking")
            if self.barge:
                self.echo.start()
                self.ear = ear = Ear(self.engines, ECHO_MIC)
                threading.Thread(target=self._wait_barge, args=(turn, ear), daemon=True).start()

    def _spoken(self, turn):
        with self.lock:
            if turn == self.turn:
                self._next()

    def _next(self):
        """Trả lời xong: nghe tiếp hay nghỉ."""
        # hội thoại liên tục, hoặc đang rảnh tay mà trợ lý vừa hỏi lại (khỏi gọi tên lần nữa)
        if not (self.follow and self.spoke or self.hands and self.asked):
            self._idle()
        elif self.ear and self.ear.live:
            self.ear.go.set()       # micro khử vọng đang mở sẵn: dùng tiếp, không hụt chữ đầu
        else:
            self.listen(hands=True)

    def _mouth_error(self, turn, e):
        """Không phát được tiếng: giữ câu trả lời đang hiện, chỉ báo lỗi loa."""
        with self.lock:
            if turn != self.turn or e.code == "no-voice":
                if turn == self.turn == self.hello:     # bấm để nói mà chưa cài giọng: phải cho biết
                    emit("error", code=e.code, detail=e.detail)
                if turn == self.turn:
                    self._idle()
                return
            self.mouth.stop(-1)
            emit("error", code=e.code, detail=e.detail)
            self._idle()

    def _error(self, turn, e):
        with self.lock:
            if turn != self.turn:
                return
            self._close_ear()
            self.asked = self.spoke = False     # báo lỗi xong thì nghỉ, không nghe tiếp
            emit("error", code=e.code, detail=e.detail)
            if e.code in SAY and self._can_speak():
                self.mouth.say(turn, SAY[e.code])
                self.mouth.end(turn)
            else:
                self._idle()


def main():
    app = Assistant()
    signal.signal(signal.SIGTERM, app.quit)
    signal.signal(signal.SIGINT, app.quit)
    for line in sys.stdin:
        try:
            d = json.loads(line)
            cmd = d.get("cmd")
        except (ValueError, AttributeError):
            continue
        if cmd == "text":
            app.text(str(d.get("text", "")))
        elif cmd == "config":
            app.config(d)
        elif cmd == "result":
            app.bridge.result(d.get("id"), str(d.get("text", "")))
        elif cmd == "say":
            app.say(str(d.get("text", "")))
        elif cmd == "listen":
            app.start()
        elif cmd in ("finish", "stop", "reset"):
            getattr(app, cmd)()
    app.quit()      # shell đóng stdin


if __name__ == "__main__":
    main()
