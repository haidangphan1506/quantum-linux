//! Pestañas de Brave y Chromium por el puerto de depuración local (127.0.0.1:9222, lanzado con
//! --remote-debugging-port). Antes apps/activitymonitor/browser_tabs.py.
//!
//!   list: lee /json/list; solo lectura, no abre ninguna pestaña.
//!   map:  abre chrome://process-internals en una pestaña de fondo temporal, lee su tabla «Frame
//!         Trees» (cada pestaña y los process_id de sus frames) y la cierra siempre al terminar.
//!         process_id == --renderer-client-id del proceso renderer → PID del sistema.
//!
//! Solo se conecta a 127.0.0.1: el host de /json/version no se usa, y la ruta del WebSocket tiene que
//! empezar por /devtools/.

use crate::proc::sys;
use quantum_core::paths;
use regex::Regex;
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::sync::LazyLock;
use std::thread;
use std::time::{Duration, Instant};

const PORT: u16 = 9222;
const TIMEOUT: Duration = Duration::from_secs(3);
/// Texto visible de toda la página, incluido shadow DOM, sin CSS.
const WALK: &str = r#"(function(){const out=[];function walk(n){if(n.shadowRoot)walk(n.shadowRoot);for(const c of Array.from(n.childNodes||[])){if(c.nodeType===3){const t=c.textContent.trim();if(t)out.push(t)}else if(c.nodeType===1)walk(c)}}walk(document);return out.join(' | ')})()"#;

static FRAME_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"Frame\[(\d+):(\d+)\]:[^|]*\| url: (\S+)").unwrap());
static ACTIVE_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r", \d+ active frames?").unwrap());
static MSG_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^__MSG_(.+)__$").unwrap());

fn addr() -> SocketAddr {
    SocketAddr::from(([127, 0, 0, 1], PORT))
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    hay.windows(needle.len()).position(|w| w == needle)
}

/// Bytes aleatorios de /dev/urandom (claves y máscaras de WebSocket).
fn random<const N: usize>() -> Result<[u8; N], String> {
    let mut out = [0u8; N];
    fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut out)).map_err(|e| e.to_string())?;
    Ok(out)
}

fn base64(data: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
        for i in 0..4 {
            if i <= chunk.len() {
                out.push(T[(n >> (18 - 6 * i) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

/// Cuerpo de una respuesta HTTP 200 del puerto de depuración. Lee según Content-Length o por
/// trozos: Brave no cierra la conexión después de responder, así que no se puede leer hasta el final.
fn http_get(path: &str) -> Result<Vec<u8>, String> {
    let mut s = TcpStream::connect_timeout(&addr(), TIMEOUT).map_err(|e| e.to_string())?;
    s.set_read_timeout(Some(TIMEOUT)).ok();
    s.set_write_timeout(Some(TIMEOUT)).ok();
    write!(s, "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{PORT}\r\nConnection: close\r\n\r\n")
        .map_err(|e| e.to_string())?;
    let mut raw = Vec::new();
    let split = loop {
        if let Some(pos) = find(&raw, b"\r\n\r\n") {
            break pos;
        }
        fill(&mut s, &mut raw)?;
    };
    let head = String::from_utf8_lossy(&raw[..split]).into_owned();
    if !head.lines().next().is_some_and(|l| l.contains(" 200 ")) {
        return Err(format!("HTTP: {}", head.lines().next().unwrap_or("")));
    }
    let mut body = raw.split_off(split + 4);
    let lower = head.to_ascii_lowercase();
    if lower.contains("transfer-encoding: chunked") {
        while !body.ends_with(b"0\r\n\r\n") {
            fill(&mut s, &mut body)?;
        }
        return Ok(dechunk(&body));
    }
    match lower.lines().find_map(|l| l.strip_prefix("content-length:")).and_then(|v| v.trim().parse::<usize>().ok()) {
        Some(len) => {
            while body.len() < len {
                fill(&mut s, &mut body)?;
            }
            body.truncate(len);
            Ok(body)
        }
        None => {
            // sin longitud: lo que llegue hasta que el servidor cierre o se agote el tiempo
            while fill(&mut s, &mut body).is_ok() {}
            Ok(body)
        }
    }
}

/// Lee lo que haya en el socket y lo añade a `into`; error si se cierra antes.
fn fill(s: &mut TcpStream, into: &mut Vec<u8>) -> Result<(), String> {
    let mut chunk = [0u8; 8192];
    let n = s.read(&mut chunk).map_err(|e| e.to_string())?;
    if n == 0 {
        return Err("respuesta HTTP incompleta".into());
    }
    into.extend_from_slice(&chunk[..n]);
    Ok(())
}

fn dechunk(mut b: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    while let Some(pos) = find(b, b"\r\n") {
        let size = std::str::from_utf8(&b[..pos])
            .ok()
            .and_then(|s| usize::from_str_radix(s.split(';').next().unwrap_or("").trim(), 16).ok())
            .unwrap_or(0);
        if size == 0 {
            break;
        }
        b = &b[pos + 2..];
        let take = size.min(b.len());
        out.extend_from_slice(&b[..take]);
        b = b.get(take + 2..).unwrap_or(&[]);
    }
    out
}

/// Error de una llamada CDP: el navegador respondió con error (se puede reintentar) o la conexión
/// falló (no se puede seguir).
#[derive(Debug)]
enum CdpError {
    Remote(String),
    Io(String),
}

/// Cliente WebSocket mínimo para CDP: solo texto, sin extensiones.
struct Cdp {
    s: TcpStream,
    buf: Vec<u8>,
    n: u64,
}

impl Cdp {
    fn connect(path: &str) -> Result<Self, String> {
        if !path.starts_with("/devtools/") {
            return Err("ruta de WebSocket inesperada".into());
        }
        let mut s = TcpStream::connect_timeout(&addr(), TIMEOUT).map_err(|e| e.to_string())?;
        s.set_read_timeout(Some(Duration::from_secs(10))).ok();
        s.set_write_timeout(Some(TIMEOUT)).ok();
        let key = base64(&random::<16>()?);
        write!(
            s,
            "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{PORT}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\
             Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        )
        .map_err(|e| e.to_string())?;
        let mut buf = Vec::new();
        let split = loop {
            if let Some(pos) = find(&buf, b"\r\n\r\n") {
                break pos;
            }
            let mut chunk = [0u8; 4096];
            let n = s.read(&mut chunk).map_err(|e| e.to_string())?;
            if n == 0 {
                return Err("handshake incompleto".into());
            }
            buf.extend_from_slice(&chunk[..n]);
        };
        let status = String::from_utf8_lossy(&buf[..split]).lines().next().unwrap_or("").to_string();
        if !status.contains(" 101 ") {
            return Err("handshake rechazado".into());
        }
        Ok(Self { s, buf: buf[split + 4..].to_vec(), n: 0 })
    }

    fn take(&mut self, n: usize) -> Result<Vec<u8>, CdpError> {
        while self.buf.len() < n {
            let mut chunk = [0u8; 65536];
            let got = self.s.read(&mut chunk).map_err(|e| CdpError::Io(e.to_string()))?;
            if got == 0 {
                return Err(CdpError::Io("conexión cerrada".into()));
            }
            self.buf.extend_from_slice(&chunk[..got]);
        }
        Ok(self.buf.drain(..n).collect())
    }

    fn send(&mut self, text: &str) -> Result<(), CdpError> {
        let data = text.as_bytes();
        let n = data.len();
        let mut frame = Vec::with_capacity(n + 14);
        frame.push(0x81);
        if n < 126 {
            frame.push(0x80 | n as u8);
        } else if n < 65536 {
            frame.push(0x80 | 126);
            frame.extend_from_slice(&(n as u16).to_be_bytes());
        } else {
            frame.push(0x80 | 127);
            frame.extend_from_slice(&(n as u64).to_be_bytes());
        }
        let mask = random::<4>().map_err(CdpError::Io)?;
        frame.extend_from_slice(&mask);
        frame.extend(data.iter().enumerate().map(|(i, b)| b ^ mask[i % 4]));
        self.s.write_all(&frame).map_err(|e| CdpError::Io(e.to_string()))
    }

    fn recv(&mut self) -> Result<String, CdpError> {
        let mut msg = Vec::new();
        loop {
            let head = self.take(2)?;
            let (fin, op) = (head[0] & 0x80 != 0, head[0] & 0x0F);
            let mut n = usize::from(head[1] & 0x7F);
            if n == 126 {
                n = usize::from(u16::from_be_bytes(self.take(2)?.try_into().unwrap_or([0; 2])));
            } else if n == 127 {
                n = usize::try_from(u64::from_be_bytes(self.take(8)?.try_into().unwrap_or([0; 8]))).unwrap_or(0);
            }
            let payload = self.take(n)?; // el servidor no enmascara
            if op == 0x8 {
                return Err(CdpError::Io("CDP cerró la conexión".into()));
            }
            if op == 0x0 || op == 0x1 {
                msg.extend_from_slice(&payload);
                if fin {
                    return Ok(String::from_utf8_lossy(&msg).into_owned());
                }
            }
        }
    }

    fn call(&mut self, method: &str, params: Value, session: Option<&str>) -> Result<Value, CdpError> {
        self.n += 1;
        let mut req = json!({"id": self.n, "method": method, "params": params});
        if let Some(s) = session {
            req["sessionId"] = json!(s);
        }
        self.send(&req.to_string())?;
        loop {
            let m: Value = serde_json::from_str(&self.recv()?).map_err(|e| CdpError::Io(e.to_string()))?;
            if m["id"] == json!(self.n) {
                if let Some(err) = m.get("error") {
                    return Err(CdpError::Remote(err.to_string()));
                }
                return Ok(m.get("result").cloned().unwrap_or_else(|| json!({})));
            }
        }
    }
}

/// Pide la tabla de procesos en una pestaña de fondo temporal. La pestaña se cierra pase lo que pase.
fn page_text(cdp: &mut Cdp) -> Result<String, CdpError> {
    let created =
        cdp.call("Target.createTarget", json!({"url": "chrome://process-internals/", "background": true}), None)?;
    let tid = created["targetId"].as_str().unwrap_or("").to_string();
    let text = read_frame_tree(cdp, &tid);
    let _ = cdp.call("Target.closeTarget", json!({"targetId": tid}), None);
    text
}

fn read_frame_tree(cdp: &mut Cdp, tid: &str) -> Result<String, CdpError> {
    let attached = cdp.call("Target.attachToTarget", json!({"targetId": tid, "flatten": true}), None)?;
    let sess = attached["sessionId"].as_str().unwrap_or("").to_string();
    let deadline = Instant::now() + Duration::from_secs(12);
    let mut text = String::new();
    while Instant::now() < deadline {
        thread::sleep(Duration::from_secs(1));
        match cdp.call("Runtime.evaluate", json!({"expression": WALK, "returnByValue": true}), Some(&sess)) {
            Ok(r) => text = r["result"]["value"].as_str().unwrap_or("").to_string(),
            Err(CdpError::Remote(_)) => continue,
            Err(e) => return Err(e),
        }
        if text.contains("WebContents:") {
            break;
        }
    }
    Ok(text)
}

/// Pestaña/PID de renderer: renderer-client-id → PID del sistema, leído de /proc.
fn renderer_pids() -> HashMap<u64, i64> {
    let mut out = HashMap::new();
    let Ok(dir) = fs::read_dir(sys("/proc")) else { return out };
    for entry in dir.flatten() {
        let Ok(pid) = entry.file_name().to_string_lossy().parse::<i64>() else { continue };
        let raw = fs::read(sys(&format!("/proc/{pid}/cmdline"))).unwrap_or_default();
        let text = String::from_utf8_lossy(&raw).replace('\0', " ");
        let args: Vec<&str> = text.split_whitespace().collect();
        if !args.contains(&"--type=renderer") {
            continue;
        }
        for a in args {
            if let Some(id) = a.strip_prefix("--renderer-client-id=").and_then(|v| v.parse::<u64>().ok()) {
                out.insert(id, pid);
            }
        }
    }
    out
}

fn profile_dir() -> std::path::PathBuf {
    paths::home().join(".config/BraveSoftware/Brave-Browser/Default")
}

/// Nombre legible de una extensión: Preferences del perfil, o su manifest.json (resuelve __MSG_…__).
fn ext_name(ext_id: &str) -> String {
    let profile = profile_dir();
    let from_prefs = fs::read_to_string(profile.join("Preferences"))
        .ok()
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .and_then(|v| v["extensions"]["settings"][ext_id]["manifest"]["name"].as_str().map(str::to_string))
        .filter(|n| !n.is_empty() && !n.starts_with("__MSG_"));
    if let Some(name) = from_prefs {
        return name;
    }
    let base = profile.join("Extensions").join(ext_id);
    let Ok(read) = fs::read_dir(&base) else { return ext_id.to_string() };
    let mut versions: Vec<String> = read.flatten().filter_map(|e| e.file_name().into_string().ok()).collect();
    versions.sort();
    for v in versions.iter().rev() {
        let dir = base.join(v);
        let Some(man) =
            fs::read_to_string(dir.join("manifest.json")).ok().and_then(|t| serde_json::from_str::<Value>(&t).ok())
        else {
            continue;
        };
        let name = man["name"].as_str().unwrap_or(ext_id).to_string();
        let Some(m) = MSG_RE.captures(&name) else { return name };
        let key = m[1].to_lowercase();
        let default_locale = man["default_locale"].as_str().unwrap_or("en").to_string();
        for loc in [default_locale.as_str(), "en"] {
            let Some(msgs) = fs::read_to_string(dir.join("_locales").join(loc).join("messages.json"))
                .ok()
                .and_then(|t| serde_json::from_str::<Map<String, Value>>(&t).ok())
            else {
                continue;
            };
            if let Some((_, val)) = msgs.iter().find(|(k, _)| k.to_lowercase() == key) {
                return val["message"].as_str().unwrap_or(ext_id).to_string();
            }
        }
        return ext_id.to_string();
    }
    ext_id.to_string()
}

/// Enlaza cada pestaña (WebContents) con los PIDs de sus frames. Nombre de pestaña o de extensión.
fn labels_from(text: &str, clients: &HashMap<u64, i64>) -> Map<String, Value> {
    let kept: Vec<&str> = text.split(" | ").filter(|s| !s.contains('{') && !s.contains('}')).collect();
    let mut cleaned = kept.join(" | ");
    if let Some(i) = cleaned.find("Frame Trees") {
        cleaned = cleaned[i..].to_string();
    }
    let mut labels: HashMap<i64, String> = HashMap::new();
    for seg in cleaned.split("WebContents: ").skip(1) {
        let title = ACTIVE_RE.split(seg).next().unwrap_or("").trim().to_string();
        if title.starts_with("Process Model Internals") {
            continue; // nuestra propia pestaña temporal
        }
        for f in FRAME_RE.captures_iter(seg) {
            let Ok(cid) = f[1].parse::<u64>() else { continue };
            let url = &f[3];
            let Some(&pid) = clients.get(&cid) else { continue };
            if labels.contains_key(&pid) {
                continue;
            }
            const EXT: &str = "chrome-extension://";
            let label = if title.starts_with(EXT) || url.starts_with(EXT) {
                let src = if url.starts_with(EXT) { url } else { title.as_str() };
                let id = src[EXT.len()..].split('/').next().unwrap_or("");
                ext_name(id)
            } else {
                title.clone()
            };
            labels.insert(pid, label);
        }
    }
    labels.into_iter().map(|(pid, name)| (pid.to_string(), json!(name))).collect()
}

/// Pestañas abiertas; `{ok, tabs, error}`.
pub fn list_tabs() -> Value {
    let tabs =
        http_get("/json/list").and_then(|body| serde_json::from_slice::<Value>(&body).map_err(|e| e.to_string()));
    match tabs {
        Ok(Value::Array(items)) => {
            let tabs: Vec<Value> = items
                .iter()
                .filter(|t| t["type"] == "page")
                .filter(|t| {
                    let url = t["url"].as_str().unwrap_or("");
                    !url.starts_with("chrome://") && !url.starts_with("devtools://")
                })
                .map(|t| json!({"title": t["title"].as_str().unwrap_or(""), "url": t["url"].as_str().unwrap_or("")}))
                .collect();
            json!({"ok": true, "tabs": tabs, "error": ""})
        }
        Ok(_) => json!({"ok": false, "tabs": [], "error": "respuesta inesperada"}),
        Err(e) => json!({"ok": false, "tabs": [], "error": e}),
    }
}

/// PID → nombre de pestaña o extensión, con una pestaña temporal; `{ok, labels, error}`.
pub fn map_tabs() -> Value {
    let run = || -> Result<Map<String, Value>, String> {
        let meta: Value = serde_json::from_slice(&http_get("/json/version")?).map_err(|e| e.to_string())?;
        let ws = meta["webSocketDebuggerUrl"].as_str().unwrap_or("");
        let path = ws.find("/devtools/").map_or("", |i| &ws[i..]);
        let mut cdp = Cdp::connect(path)?;
        let text = page_text(&mut cdp).map_err(|e| match e {
            CdpError::Remote(m) | CdpError::Io(m) => m,
        })?;
        Ok(labels_from(&text, &renderer_pids()))
    };
    match run() {
        Ok(labels) => json!({"ok": true, "labels": labels, "error": ""}),
        Err(e) => json!({"ok": false, "labels": {}, "error": e}),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_rfc4648() {
        assert_eq!(base64(b""), "");
        assert_eq!(base64(b"f"), "Zg==");
        assert_eq!(base64(b"fo"), "Zm8=");
        assert_eq!(base64(b"foo"), "Zm9v");
        assert_eq!(base64(b"foobar"), "Zm9vYmFy");
    }

    #[test]
    fn dechunks_a_body() {
        assert_eq!(dechunk(b"4\r\nWiki\r\n5;ext=1\r\npedia\r\n0\r\n\r\n"), b"Wikipedia");
    }

    #[test]
    fn links_tabs_to_renderer_pids() {
        // una pestaña normal con dos frames (uno en el renderer 7) y la pestaña temporal, que se ignora
        let text = "Frame Trees | WebContents: Docs, 1 active frame | Frame[7:1]: x | url: https://docs.example/ \
                    | Frame[9:1]: y | url: https://other.example/ | WebContents: Process Model Internals, 1 active frame \
                    | Frame[12:1]: z | url: chrome://process-internals/";
        let clients = HashMap::from([(7u64, 4242i64), (9, 4242), (12, 5555)]);
        let labels = labels_from(text, &clients);
        assert_eq!(labels.len(), 1);
        assert_eq!(labels["4242"], "Docs");
    }

    #[test]
    fn drops_segments_with_braces_like_the_python_version() {
        // el trozo con llaves se descarta entero, así que el frame que le sigue queda sin pestaña
        let text = "WebContents: Sin llaves {x: 1} | Frame[3:1]: q | url: https://a.example/";
        let clients = HashMap::from([(3u64, 10i64)]);
        assert!(labels_from(text, &clients).is_empty());
    }
}
