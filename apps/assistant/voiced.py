#!/usr/bin/env python3
"""Trợ lý giọng nói của Quantum: micro -> chữ -> Claude -> loa.

services/Assistant.qml mở tiến trình này (qua quantum-assistant) và nói chuyện bằng JSON từng dòng.

Nhận (stdin):
  {"cmd":"listen"}                   mở micro, nghe một câu
  {"cmd":"finish"}                   nói xong rồi: gửi luôn phần đã nghe (chưa nói gì thì thôi)
  {"cmd":"stop"}                     ngừng mọi thứ: nghe, nghĩ, nói
  {"cmd":"text","text":"..."}        hỏi bằng chữ
  {"cmd":"reset"}                    quên cuộc nói chuyện
  {"cmd":"config","model":"sonnet","voice":true,"speed":1.0}
Gửi (stdout), khoá "event":
  state (idle|listening|thinking|speaking), level (0..1), heard, delta, done, error (code, detail)

Âm thanh chỉ ở trong bộ nhớ, không ghi ra đĩa và không gửi đi; chỉ phần chữ được gửi tới Claude.
Claude chạy không có công cụ nào: không đọc file, không chạy lệnh.
"""
import array
import json
import os
import queue
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

from speech import Splitter

HOME = os.path.expanduser("~")
MODELS = os.path.join(os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share", "quantum/assistant/models")
WORKDIR = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "quantum/assistant")
ASR = MODELS + "/sherpa-onnx-zipformer-vi-int8-2025-04-20"
TTS = MODELS + "/vits-piper-vi_VN-vais1000-medium"

RATE = 16000            # micro
WINDOW = 512            # mẫu mỗi lần đưa vào bộ phát hiện tiếng nói (silero cố định 512)
PREROLL = RATE * 3 // 10    # lấy lùi 0,3 s: bộ phát hiện hay cắt mất phụ âm đầu
SILENCE = 0.7           # im chừng này giây là nói xong
WAIT_SPEECH = 7         # mở micro mà không ai nói
MAX_SPEECH = 30
IDLE_QUIT = 600         # nghỉ 10 phút thì thoát, trả lại RAM; lần sau là cuộc nói chuyện mới
CLAUDE_QUIET = 45       # Claude không gửi gì trong chừng này giây
RETRIES = 4             # claude tự thử lại 10 lần (hơn 1 phút); báo mất mạng sớm hơn

PROMPT = (
    "Bạn là trợ lý giọng nói tiếng Việt trên máy tính Linux của người dùng, xưng \"mình\", gọi người dùng là \"bạn\". "
    "Câu trả lời được đọc thành tiếng: nói tự nhiên, 1 đến 3 câu ngắn, chỉ dài hơn khi được yêu cầu. "
    "Không dùng Markdown, danh sách, biểu tượng cảm xúc hay ký hiệu lệnh. Nếu buộc phải đưa lệnh hoặc mã, "
    "đặt nó trong một khối ``` riêng (hiện trên màn hình, không đọc). "
    "Câu của người dùng thường do máy nghe chép lại: thiếu dấu câu, từ tiếng Anh hay bị nghe thành từ khác. "
    "Hãy đoán ý theo ngữ cảnh; không chắc thì hỏi lại một câu ngắn. "
    "Bạn không có công cụ nào: không xem được file, màn hình, pin, giờ giấc và không điều khiển được máy. "
    "Nếu được nhờ việc đó, nói thẳng là chưa làm được."
)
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

    def vad(self):
        cfg = self.so.VadModelConfig()
        cfg.silero_vad.model = MODELS + "/silero_vad.onnx"
        cfg.silero_vad.min_silence_duration = SILENCE
        cfg.silero_vad.max_speech_duration = MAX_SPEECH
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


class Ear:
    """Nghe một câu từ micro."""

    def __init__(self, engines):
        self.engines = engines
        self.cancel = threading.Event()
        self.finish = threading.Event()
        self.proc = None

    def listen(self):
        """Trả về chữ nghe được, "" nếu không có ai nói."""
        if self.engines.ready.is_set():
            self.engines.get()      # chưa cài thì báo ngay, khỏi mở micro
        try:
            self.proc = subprocess.Popen(
                ["parec", "--format=s16le", f"--rate={RATE}", "--channels=1", "--latency-msec=30",
                 "--client-name=Quantum Assistant"],
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except FileNotFoundError:
            raise Fail("no-mic", "parec")
        # parec treo khi không có nguồn âm thanh nào: không có dữ liệu trong 4 giây coi như không có micro
        first = threading.Timer(4, self.proc.kill)
        first.daemon = True
        first.start()
        try:
            return self._run(first)
        finally:
            first.cancel()
            kill(self.proc)

    def _run(self, first):
        chunk = self.proc.stdout.read(WINDOW * 2)
        first.cancel()
        if self.cancel.is_set():
            return ""
        if len(chunk) < WINDOW * 2:
            raise Fail("no-mic")
        e = self.engines.get()      # micro đã thu vào ống trong lúc chờ nạp, không mất lời
        np, vad = e.np, e.vad()
        heard = []                  # mọi khối từ lúc mở micro
        silent = True               # toàn số 0: micro đang bị tắt tiếng
        speech = False
        tick = 0
        total = 0
        limit = WAIT_SPEECH * RATE
        while not self.cancel.is_set() and not self.finish.is_set():
            if len(chunk) < WINDOW * 2:
                raise Fail("no-mic")
            x = np.frombuffer(chunk, dtype="<i2").astype(np.float32) / 32768
            silent = silent and not x.any()
            heard.append(x)
            vad.accept_waveform(x)
            if not vad.empty():
                break
            speech = speech or vad.is_speech_detected()
            total = len(heard) * WINDOW
            if not speech and total > limit:
                break
            tick += 1
            if tick % 2 == 0:       # khoảng 15 lần mỗi giây
                emit("level", v=loudness(chunk))
            chunk = self.proc.stdout.read(WINDOW * 2)
        kill(self.proc)             # đóng micro trước khi nhận dạng
        if self.cancel.is_set():
            return ""
        vad.flush()
        if vad.empty():
            if silent and total > 2 * RATE:
                raise Fail("mic-muted")
            return ""
        start = max(0, vad.front.start - PREROLL)
        end = 0
        while not vad.empty():
            end = vad.front.start + len(vad.front.samples)
            vad.pop()
        return e.transcribe(np.concatenate(heard)[start:end])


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


class Brain:
    """Một tiến trình claude cho cả cuộc nói chuyện, nên câu sau nhớ câu trước."""

    def __init__(self, on_text, on_done, on_error):
        self.on_text, self.on_done, self.on_error = on_text, on_done, on_error
        self.model = "sonnet"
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
            [exe, "-p", "--safe-mode", "--restricted", "--strict-mcp-config", "--tools", "",
             "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
             "--include-partial-messages", "--effort", "low", "--model", self.model, "--system-prompt", PROMPT],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            cwd=WORKDIR, env={**os.environ, "PATH": path})
        threading.Thread(target=self._read, args=(self.proc,), daemon=True).start()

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
                    self.on_text(turn, delta["text"])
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
        self.ear = None
        self.split = Splitter()
        self.used = time.monotonic()
        self.engines = Engines()
        self.mouth = Mouth(self.engines, self._speaking, self._spoken, self._mouth_error)
        self.brain = Brain(self._text, self._done, self._error)
        threading.Thread(target=self._watch, daemon=True).start()

    def _set(self, state):
        self.used = time.monotonic()
        if state != self.state:
            self.state = state
            emit("state", state=state)

    def _watch(self):
        while True:
            time.sleep(5)
            self.brain.check()
            with self.lock:
                if self.state == "idle" and time.monotonic() - self.used > IDLE_QUIT:
                    self.quit()

    def _new_turn(self):
        """Bỏ mọi việc đang làm và bắt đầu lượt mới."""
        self.turn += 1
        if self.ear:
            self.ear.cancel.set()
            if self.ear.proc and self.ear.proc.poll() is None:
                self.ear.proc.kill()
            self.ear = None
        self.mouth.stop(self.turn)
        self.brain.interrupt()
        self.split = Splitter()
        return self.turn

    # ---- lệnh từ shell
    def listen(self):
        with self.lock:
            turn = self._new_turn()
            self.ear = ear = Ear(self.engines)
            self._set("listening")
        threading.Thread(target=self.brain.warm, daemon=True).start()
        threading.Thread(target=self._listen, args=(turn, ear), daemon=True).start()

    def finish(self):
        with self.lock:
            if self.ear:
                self.ear.finish.set()

    def stop(self):
        with self.lock:
            self._new_turn()
            self._set("idle")

    def text(self, text):
        text = text.strip()
        if not text:
            return
        with self.lock:
            turn = self._new_turn()
            self._set("thinking")
        threading.Thread(target=self._ask, args=(turn, text), daemon=True).start()

    def reset(self):
        self.stop()
        self.brain.close()

    def config(self, d):
        if d.get("model") and d["model"] != self.brain.model:
            self.brain.model = str(d["model"])
            self.reset()
        self.mouth.speed = min(2.0, max(0.5, float(d.get("speed", self.mouth.speed))))
        self.voice = bool(d.get("voice", self.voice))

    def quit(self, *_):
        if self.ear:
            self.ear.cancel.set()
        for proc in (self.ear and self.ear.proc, self.mouth.proc, self.brain.proc):
            if proc and proc.poll() is None:
                proc.kill()
        os._exit(0)

    # ---- từng chặng của một lượt (chạy trên luồng riêng)
    def _listen(self, turn, ear):
        try:
            text = ear.listen()
        except Fail as e:
            self._error(turn, e)
            return
        except Exception as e:      # lỗi lạ của bộ nghe: báo ra, đừng kẹt ở «đang nghe»
            self._error(turn, Fail("voice", str(e)))
            return
        with self.lock:
            if turn != self.turn:
                return
            self.ear = None
            if not text:
                self._set("idle")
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
            self._speak(turn, self.split.feed(text))

    def _done(self, turn):
        with self.lock:
            if turn != self.turn:
                return
            emit("done")
            self._speak(turn, self.split.feed("", last=True))
            if self._can_speak():
                self.mouth.end(turn)
            else:
                self._set("idle")

    def _can_speak(self):
        # chưa cài bộ giọng nói thì vẫn trò chuyện bằng chữ, không coi là lỗi
        return self.voice and not self.engines.error

    def _speak(self, turn, sentences):
        if self._can_speak():
            for s in sentences:
                self.mouth.say(turn, s)

    def _speaking(self, turn):
        with self.lock:
            if turn == self.turn:
                self._set("speaking")

    def _spoken(self, turn):
        with self.lock:
            if turn == self.turn:
                self._set("idle")

    def _mouth_error(self, turn, e):
        """Không phát được tiếng: giữ câu trả lời đang hiện, chỉ báo lỗi loa."""
        with self.lock:
            if turn != self.turn or e.code == "no-voice":
                if turn == self.turn:
                    self._set("idle")
                return
            self.mouth.stop(-1)
            emit("error", code=e.code, detail=e.detail)
            self._set("idle")

    def _error(self, turn, e):
        with self.lock:
            if turn != self.turn:
                return
            self.ear = None
            emit("error", code=e.code, detail=e.detail)
            if e.code in SAY and self._can_speak():
                self.mouth.say(turn, SAY[e.code])
                self.mouth.end(turn)
            else:
                self._set("idle")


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
        elif cmd in ("listen", "finish", "stop", "reset"):
            getattr(app, cmd)()
    app.quit()      # shell đóng stdin


if __name__ == "__main__":
    main()
