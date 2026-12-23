#!/usr/bin/env python3
"""Activity Monitor: name of each Brave/Chromium tab and extension, by renderer PID.

Reads the local debugging port (127.0.0.1:9222, started with --remote-debugging-port):
  1. opens chrome://process-internals in a temporary background tab (closed when done);
  2. its "Frame Trees" table links each tab (WebContents) to the process_id of its frames;
  3. process_id == the renderer process's --renderer-client-id -> system PID.
Modes: "map" (default) runs steps 1-3 and opens a temporary tab only in that mode;
"list" reads /json/list and opens nothing. Output: one JSON line."""
import base64, json, os, re, socket, struct, sys, time, urllib.request

PORT = 9222
PROFILE_DIR = os.path.expanduser("~/.config/BraveSoftware/Brave-Browser/Default")
EXT_DIR = os.path.join(PROFILE_DIR, "Extensions")

# visible text of the whole page (shadow DOM included), without CSS
WALK = r"""(function(){const out=[];function walk(n){if(n.shadowRoot)walk(n.shadowRoot);for(const c of Array.from(n.childNodes||[])){if(c.nodeType===3){const t=c.textContent.trim();if(t)out.push(t)}else if(c.nodeType===1)walk(c)}}walk(document);return out.join(' | ')})()"""


class Reader:
    def __init__(self, sock, initial=b""):
        self.s, self.buf = sock, initial

    def read(self, n):
        while len(self.buf) < n:
            chunk = self.s.recv(65536)
            if not chunk:
                raise OSError("connection closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out


class CDP:
    """Minimal WebSocket client (stdlib) for the CDP protocol."""

    def __init__(self, url):
        m = re.match(r"ws://([^/:]+):(\d+)(/.*)?$", url)
        host, port, path = m.group(1), int(m.group(2)), m.group(3) or "/"
        self.s = socket.create_connection((host, port), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(("GET %s HTTP/1.1\r\nHost: %s:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (path, host, port, key)).encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.s.recv(4096)
            if not chunk:
                raise OSError("handshake incompleto")
            buf += chunk
        head, _, rest = buf.partition(b"\r\n\r\n")
        if b" 101 " not in head.split(b"\r\n")[0]:
            raise OSError("handshake rechazado")
        self.r = Reader(self.s, rest)
        self.n = 0

    def _send(self, text):
        data = text.encode()
        mask = os.urandom(4)
        n = len(data)
        if n < 126:
            hdr = struct.pack("!BB", 0x81, 0x80 | n)
        elif n < 65536:
            hdr = struct.pack("!BBH", 0x81, 0x80 | 126, n)
        else:
            hdr = struct.pack("!BBQ", 0x81, 0x80 | 127, n)
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def _recv(self):
        msg = b""
        while True:
            b1, b2 = self.r.read(2)
            fin, op, n = b1 & 0x80, b1 & 0x0F, b2 & 0x7F
            if n == 126:
                n = struct.unpack("!H", self.r.read(2))[0]
            elif n == 127:
                n = struct.unpack("!Q", self.r.read(8))[0]
            payload = self.r.read(n)          # the server does not mask
            if op == 0x8:
                raise OSError("CDP closed the connection")
            if op in (0x0, 0x1):
                msg += payload
                if fin:
                    return msg.decode("utf-8", "replace")

    def call(self, method, params=None, session=None):
        self.n += 1
        req = {"id": self.n, "method": method, "params": params or {}}
        if session:
            req["sessionId"] = session
        self._send(json.dumps(req))
        while True:
            m = json.loads(self._recv())
            if m.get("id") == self.n:
                if "error" in m:
                    raise RuntimeError(json.dumps(m["error"]))
                return m.get("result", {})

    def close(self):
        try:
            self.s.close()
        except OSError:
            pass


def page_text(cdp):
    """Requests the process table in a temporary background tab and closes it when done."""
    tid = cdp.call("Target.createTarget", {"url": "chrome://process-internals/", "background": True})["targetId"]
    try:
        sess = cdp.call("Target.attachToTarget", {"targetId": tid, "flatten": True})["sessionId"]
        text, deadline = "", time.time() + 12
        while time.time() < deadline:
            time.sleep(1)
            try:
                r = cdp.call("Runtime.evaluate", {"expression": WALK, "returnByValue": True}, session=sess)
                text = (r.get("result") or {}).get("value") or ""
            except RuntimeError:
                continue
            if "WebContents:" in text:
                break
        return text
    finally:
        try:
            cdp.call("Target.closeTarget", {"targetId": tid})
        except (RuntimeError, OSError):
            pass


def renderer_pids():
    """renderer-client-id -> system PID (read from /proc)."""
    out = {}
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open("/proc/%s/cmdline" % pid, "rb") as f:
                args = f.read().decode("utf-8", "replace").replace("\0", " ").split()
        except OSError:
            continue
        if "--type=renderer" not in args:
            continue
        for a in args:
            if a.startswith("--renderer-client-id="):
                out[int(a.split("=", 1)[1])] = int(pid)
    return out


def ext_name(ext_id):
    """Readable name of an extension: the profile's Preferences, or its manifest.json (resolves __MSG_…__)."""
    try:
        with open(os.path.join(PROFILE_DIR, "Preferences"), encoding="utf-8") as f:
            name = json.load(f)["extensions"]["settings"][ext_id]["manifest"]["name"]
        if name and not name.startswith("__MSG_"):
            return name
    except (OSError, ValueError, KeyError, TypeError):
        pass
    base = os.path.join(EXT_DIR, ext_id)
    try:
        versions = sorted(os.listdir(base))
    except OSError:
        return ext_id
    for v in reversed(versions):
        try:
            with open(os.path.join(base, v, "manifest.json"), encoding="utf-8") as f:
                man = json.load(f)
        except (OSError, ValueError):
            continue
        name = man.get("name", ext_id)
        m = re.match(r"__MSG_(.+)__$", name)
        if not m:
            return name
        for loc in (man.get("default_locale", "en"), "en"):
            try:
                with open(os.path.join(base, v, "_locales", loc, "messages.json"), encoding="utf-8") as f:
                    msgs = json.load(f)
            except (OSError, ValueError):
                continue
            for k, val in msgs.items():
                if k.lower() == m.group(1).lower():
                    return val.get("message", ext_id)
        return ext_id
    return ext_id


def labels_from(text, clients):
    """Links each WebContents (tab) to the PIDs of its frames."""
    cleaned = " | ".join(s for s in text.split(" | ") if "{" not in s and "}" not in s)
    if "Frame Trees" in cleaned:
        cleaned = cleaned[cleaned.index("Frame Trees"):]
    labels = {}
    for seg in cleaned.split("WebContents: ")[1:]:
        title = re.split(r", \d+ active frames?", seg)[0].strip()
        if title.startswith("Process Model Internals"):
            continue                          # our own temporary tab
        frames = re.findall(r"Frame\[(\d+):(\d+)\]:[^|]*\| url: (\S+)", seg)
        for cid, _routing, url in frames:
            pid = clients.get(int(cid))
            if pid is None or pid in labels:
                continue
            if title.startswith("chrome-extension://") or url.startswith("chrome-extension://"):
                ext_id = (url if url.startswith("chrome-extension://") else title)[len("chrome-extension://"):].split("/")[0]
                labels[pid] = ext_name(ext_id)
            else:
                labels[pid] = title
    return labels


def list_tabs():
    """Open tabs (title and URL) from /json/list: read-only, opens no tab."""
    try:
        data = json.loads(urllib.request.urlopen("http://127.0.0.1:%d/json/list" % PORT, timeout=3).read())
    except (OSError, ValueError) as e:
        return {"ok": False, "tabs": [], "error": str(e)}
    tabs = [{"title": t.get("title", ""), "url": t.get("url", "")} for t in data
            if t.get("type") == "page" and not t.get("url", "").startswith(("chrome://", "devtools://"))]
    return {"ok": True, "tabs": tabs, "error": ""}


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "map"
    if mode == "list":
        print(json.dumps(list_tabs(), ensure_ascii=False))
        return
    try:
        meta = json.loads(urllib.request.urlopen("http://127.0.0.1:%d/json/version" % PORT, timeout=3).read())
        cdp = CDP(meta["webSocketDebuggerUrl"])
        try:
            text = page_text(cdp)
        finally:
            cdp.close()
    except (OSError, ValueError, KeyError, RuntimeError) as e:
        print(json.dumps({"ok": False, "labels": {}, "error": str(e)}))
        return
    labels = labels_from(text, renderer_pids())
    print(json.dumps({"ok": True, "labels": {str(k): v for k, v in labels.items()}, "error": ""}, ensure_ascii=False))


if __name__ == "__main__":
    main()
