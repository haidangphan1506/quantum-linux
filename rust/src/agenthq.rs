//! Datos de Claude Agent HQ (antes apps/agenthq/scan.py, mismo JSON de salida).
//! Lee ~/.claude/projects/<proyecto>/<sesión>.jsonl y sus subagentes, sin hooks.
//!
//!   quantum-helper agenthq            un JSON y termina
//!   quantum-helper agenthq --watch    lee de forma incremental, una línea cada vez que cambia algo
//!   quantum-helper agenthq --pretty   un JSON sangrado
//!
//! A diferencia de la versión en Python, de cada tool_use solo se guarda lo que se muestra
//! (no el contenido completo de los archivos escritos), de ahí el ahorro de memoria.

use chrono::{Local, TimeZone};
use indexmap::{IndexMap, IndexSet};
use regex::Regex;
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::LazyLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const LIVE_SECS: f64 = 120.0;
const WAIT_SECS: f64 = 12.0;
const MAX_TASKS: usize = 400;
const MAX_REQ: usize = 150;
const DAYS: u32 = 14;
const ACTS: usize = 8;
const LONG_TOOLS: [&str; 6] = ["Agent", "Task", "Monitor", "TaskOutput", "WebFetch", "WebSearch"];
const COUNTS: [&str; 6] = ["pending", "running", "blocked", "done", "failed", "stopped"];
const FILE_TOOLS: [&str; 4] = ["Edit", "Write", "NotebookEdit", "MultiEdit"];

macro_rules! regex {
    ($name:ident, $re:expr) => {
        static $name: LazyLock<Regex> = LazyLock::new(|| Regex::new($re).unwrap());
    };
}
regex!(CMD_NAME, r"(?s)<command-name>(.*?)</command-name>");
regex!(CMD_ARGS, r"(?s)<command-args>(.*?)</command-args>");
regex!(PASTED, r"(?s)<pasted_content[^>]*>.*?</pasted_content>");
regex!(REMINDER, r"(?s)<system-reminder>.*?</system-reminder>");
regex!(URL_PREFIX, r"^https?://(www\.)?");
regex!(TOOL_USE_ID, r"<tool-use-id>(.*?)</tool-use-id>");
regex!(SLASH_CMD, r"^/[\w:-]+( |$)");
regex!(TASK_NUM, r"#(\d+)");
static MODEL_VERSIONS: LazyLock<Vec<(&str, Regex)>> = LazyLock::new(|| {
    ["opus", "sonnet", "haiku", "fable"]
        .into_iter()
        .map(|k| (k, Regex::new(&format!(r"{k}[-_ ]?(\d+)[-.](\d+)")).unwrap()))
        .collect()
});

// ------------------------------------------------------------------ utilidades

/// "Verdadero" como en Python: ni null, ni false, ni 0, ni vacío.
fn truthy(v: &Value) -> bool {
    match v {
        Value::Null => false,
        Value::Bool(b) => *b,
        Value::Number(n) => n.as_f64() != Some(0.0),
        Value::String(s) => !s.is_empty(),
        Value::Array(a) => !a.is_empty(),
        Value::Object(o) => !o.is_empty(),
    }
}

/// El valor de `key` como texto ("" si falta o no es texto).
fn text<'a>(v: &'a Value, key: &str) -> &'a str {
    v.get(key).and_then(Value::as_str).unwrap_or("")
}

fn int(v: &Value, key: &str) -> u64 {
    v.get(key).and_then(Value::as_u64).unwrap_or(0)
}

fn plain(v: &Value) -> String {
    match v {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

fn clip(s: &str, n: usize) -> String {
    let joined = s.split_whitespace().collect::<Vec<_>>().join(" ");
    if joined.chars().count() <= n {
        return joined;
    }
    let mut out: String = joined.chars().take(n - 1).collect();
    out.push('…');
    out
}

fn ts_of(s: &str) -> f64 {
    chrono::DateTime::parse_from_rfc3339(s).map_or(0.0, |d| d.timestamp_micros() as f64 / 1e6)
}

fn day_of(ts: f64) -> String {
    Local
        .timestamp_opt(ts.floor() as i64, 0)
        .single()
        .map_or_else(String::new, |d| d.format("%Y-%m-%d").to_string())
}

fn now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64())
}

fn short_model(model: &str) -> String {
    let m = model.to_lowercase();
    if m.starts_with('<') {
        return String::new();
    }
    for (name, version) in MODEL_VERSIONS.iter() {
        if m.contains(name) {
            return version
                .captures(&m)
                .map_or_else(|| name.to_string(), |c| format!("{name} {}.{}", &c[1], &c[2]));
        }
    }
    if m.is_empty() {
        "?".into()
    } else {
        m
    }
}

/// Texto de un mensaje del usuario; None si es el resultado de una herramienta.
fn prompt_text(content: &Value) -> Option<String> {
    let joined;
    let t = match content {
        Value::Array(blocks) => {
            if blocks.iter().any(|b| text(b, "type") == "tool_result") {
                return None;
            }
            joined = blocks
                .iter()
                .filter(|b| text(b, "type") == "text")
                .map(|b| text(b, "text"))
                .collect::<Vec<_>>()
                .join(" ");
            joined.as_str()
        }
        Value::String(s) => s.as_str(),
        _ => return None,
    };
    if let Some(name) = CMD_NAME.captures(t) {
        let args = CMD_ARGS.captures(t).map_or(String::new(), |a| a[1].trim().to_string());
        return Some(format!("{} {args}", name[1].trim()).trim().to_string());
    }
    let t = PASTED.replace_all(t, " [dán] ");
    Some(REMINDER.replace_all(&t, " ").trim().to_string())
}

fn last_two(path: &str) -> String {
    let parts: Vec<&str> = path.split('/').collect();
    parts[parts.len().saturating_sub(2)..].join("/")
}

/// Resumen de una llamada a herramienta en una línea.
fn tool_sum(name: &str, input: &Value) -> String {
    let g = |k: &str| input.get(k).filter(|v| truthy(v)).map(plain);
    let fp = g("file_path").or_else(|| g("notebook_path")).or_else(|| g("path"));
    let s = match name {
        "Bash" | "PowerShell" | "bash" => g("description").or_else(|| g("command")),
        "Read" | "Edit" | "Write" | "NotebookEdit" | "MultiEdit" if fp.is_some() => {
            fp.map(|f| last_two(f.trim_end_matches('/')))
        }
        "Grep" | "Glob" => Some(
            g("pattern").unwrap_or_default()
                + &fp.map_or(String::new(), |f| format!(" trong {}", last_two(&f))),
        ),
        "WebFetch" => Some(URL_PREFIX.replace(&g("url").unwrap_or_default(), "").into_owned()),
        "WebSearch" => g("query"),
        "Agent" | "Task" => Some(format!(
            "{}: {}",
            g("subagent_type").unwrap_or_else(|| "agent".into()),
            g("description").unwrap_or_default()
        )),
        "TodoWrite" => {
            let todos = input.get("todos").and_then(Value::as_array).map_or(&[][..], Vec::as_slice);
            match todos.iter().find(|t| text(t, "status") == "in_progress") {
                Some(t) => Some(
                    [text(t, "activeForm"), text(t, "content")]
                        .into_iter()
                        .find(|s| !s.is_empty())
                        .unwrap_or("")
                        .to_string(),
                ),
                None => Some(format!("{} todo", todos.len())),
            }
        }
        "TaskCreate" => g("subject"),
        "TaskUpdate" => Some(format!(
            "#{} → {}",
            input.get("taskId").map_or("None".into(), plain),
            g("status").unwrap_or_else(|| "cập nhật".into())
        )),
        "AskUserQuestion" => input.pointer("/questions/0/question").map(plain),
        "Skill" => g("skill"),
        _ => input
            .as_object()
            .and_then(|o| o.values().filter_map(Value::as_str).find(|s| !s.trim().is_empty()))
            .map(str::to_string),
    };
    clip(&s.unwrap_or_default(), 90)
}

#[derive(Clone, Copy, Default)]
struct Tok([u64; 4]); // entrada, salida, lectura de caché, escritura de caché

impl Tok {
    fn add(&mut self, other: &[u64; 4]) {
        for (a, b) in self.0.iter_mut().zip(other) {
            *a += b;
        }
    }
    fn total(&self) -> u64 {
        self.0.iter().sum()
    }
    fn json(&self) -> Value {
        json!({"in": self.0[0], "out": self.0[1], "cacheRead": self.0[2], "cacheWrite": self.0[3], "total": self.total()})
    }
}

// ------------------------------------------------------------------ transcripción

struct Usage {
    tok: [u64; 4],
    model: String,
    day: String,
    turn: i64,
}

impl Usage {
    fn total(&self) -> u64 {
        self.tok.iter().sum()
    }
}

/// Datos de un tool_use Agent/Task con prompt (los únicos que se muestran como subagente).
struct AgentCall {
    title: String,
    detail: String,
    kind: String,
    model: String,
    background: bool,
}

struct ToolCall {
    name: String,
    ts: f64,
    turn: i64,
    agent: Option<AgentCall>,
}

struct ToolResult {
    err: bool,
    ts: f64,
    tur: Value, // solo los campos usados de toolUseResult
    text: String,
}

struct Turn {
    ts: f64,
    text: String,
    end: f64,
    dur: f64,
    stopped: bool,
    tools: IndexMap<String, u64>,
    files: Vec<String>,
    cmd: bool,
}

struct Act {
    id: String,
    tool: String,
    text: String,
    ts: f64,
}

#[derive(Default, PartialEq, Clone, Copy)]
enum Kind {
    #[default]
    None,
    AssistantEnd,
    AssistantTool,
    User,
    Result,
}

#[derive(Default)]
struct Transcript {
    path: PathBuf,
    offset: u64,
    ino: Option<u64>,
    rest: Vec<u8>,
    mtime: f64,
    sid: String,
    cwd: String,
    branch: String,
    title: String,
    last_prompt: String,
    model: String,
    first: f64,
    last: f64,
    cost: f64,
    usage: IndexMap<String, Usage>,
    turns: Vec<Turn>,
    tools: IndexMap<String, ToolCall>,
    results: HashMap<String, ToolResult>,
    notified: HashSet<String>,
    todos: Vec<Value>,
    task_ev: Vec<(String, String, Value)>,
    last_kind: Kind,
    perm: String,
    last_entry: f64,
    acts: Vec<Act>,
    last_text: String,
}

fn keep(input: &Value, keys: &[&str]) -> Value {
    let mut out = Map::new();
    for k in keys {
        if let Some(v) = input.get(*k) {
            out.insert((*k).to_string(), v.clone());
        }
    }
    Value::Object(out)
}

fn set_if_text(target: &mut String, v: &Value, key: &str) {
    let s = text(v, key);
    if !s.is_empty() {
        *target = s.to_string();
    }
}

impl Transcript {
    fn new(path: &Path) -> Self {
        let name = path.file_name().map_or_else(Default::default, |n| n.to_string_lossy().into_owned());
        Transcript {
            path: path.to_path_buf(),
            sid: name.strip_suffix(".jsonl").unwrap_or(&name).to_string(),
            ..Default::default()
        }
    }

    fn refresh(&mut self) -> bool {
        let Ok(st) = fs::metadata(&self.path) else { return false };
        if self.ino.is_some_and(|ino| st.ino() != ino || st.len() < self.offset) {
            *self = Transcript::new(&self.path.clone()); // reemplazado o recortado
        }
        self.ino = Some(st.ino());
        self.mtime = st.mtime() as f64 + st.mtime_nsec() as f64 / 1e9;
        if st.len() == self.offset {
            return false;
        }
        let mut data = std::mem::take(&mut self.rest);
        let before = data.len();
        let read = fs::File::open(&self.path).and_then(|mut f| {
            f.seek(SeekFrom::Start(self.offset))?;
            f.read_to_end(&mut data)
        });
        if read.is_err() {
            data.truncate(before);
            self.rest = data;
            return false;
        }
        self.offset += (data.len() - before) as u64;
        let complete = data.iter().rposition(|&b| b == b'\n').map_or(0, |i| i + 1);
        for line in data[..complete].split(|&b| b == b'\n') {
            if let Ok(entry) = serde_json::from_slice::<Value>(line) {
                self.feed(&entry);
            }
        }
        self.rest = data[complete..].to_vec();
        true
    }

    fn feed(&mut self, d: &Value) {
        let kind = text(d, "type");
        let ts = ts_of(text(d, "timestamp"));
        if ts != 0.0 {
            if self.first == 0.0 {
                self.first = ts;
            }
            self.last = self.last.max(ts);
        }
        if self.cwd.is_empty() {
            set_if_text(&mut self.cwd, d, "cwd");
        }
        set_if_text(&mut self.branch, d, "gitBranch");
        match kind {
            "ai-title" => set_if_text(&mut self.title, d, "aiTitle"),
            "last-prompt" => set_if_text(&mut self.last_prompt, d, "lastPrompt"),
            "permission-mode" => set_if_text(&mut self.perm, d, "permissionMode"),
            "cost-state" => {
                if let Some(c) = d.get("totalCostUSD") {
                    self.cost = c.as_f64().unwrap_or(0.0);
                }
            }
            "system" if text(d, "subtype") == "turn_duration" => {
                if let Some(turn) = self.turns.last_mut() {
                    turn.dur = d.get("durationMs").and_then(Value::as_f64).unwrap_or(0.0) / 1000.0;
                    turn.end = ts;
                }
            }
            "assistant" => self.on_assistant(d, ts),
            "user" => self.on_user(d, ts),
            _ => {}
        }
    }

    fn on_assistant(&mut self, d: &Value, ts: f64) {
        let Some(m) = d.get("message") else { return };
        let model = text(m, "model");
        if !model.is_empty() && !model.starts_with('<') {
            self.model = model.to_string();
        }
        let mid = [text(m, "id"), text(d, "uuid")].into_iter().find(|s| !s.is_empty());
        if let (Some(u), Some(mid)) = (m.get("usage").filter(|u| truthy(u)), mid) {
            let (day, turn) = match self.usage.get(mid) {
                Some(prev) => (prev.day.clone(), prev.turn),
                None => (day_of(if ts != 0.0 { ts } else { now() }), self.turns.len() as i64 - 1),
            };
            let tok = [
                int(u, "input_tokens"),
                int(u, "output_tokens"),
                int(u, "cache_read_input_tokens"),
                int(u, "cache_creation_input_tokens"),
            ];
            self.usage.insert(mid.to_string(), Usage { tok, model: model.to_string(), day, turn });
        }
        if ts != 0.0 {
            self.last_entry = ts;
        }
        let mut has_tool = false;
        for b in m.get("content").and_then(Value::as_array).into_iter().flatten() {
            if text(b, "type") == "text" && !text(b, "text").trim().is_empty() {
                self.last_text = clip(text(b, "text"), 240);
            }
            if text(b, "type") != "tool_use" {
                continue;
            }
            has_tool = true;
            let (name, id) = (text(b, "name"), text(b, "id"));
            let input = b.get("input").cloned().unwrap_or_else(|| json!({}));
            let turn = self.turns.len() as i64 - 1;
            let agent = (matches!(name, "Agent" | "Task") && input.get("prompt").is_some()).then(|| {
                let prompt = text(&input, "prompt");
                let description = text(&input, "description");
                let kind = text(&input, "subagent_type");
                AgentCall {
                    title: clip(if description.is_empty() { prompt } else { description }, 90),
                    detail: clip(prompt, 700),
                    kind: if kind.is_empty() { "general-purpose".into() } else { kind.into() },
                    model: text(&input, "model").into(),
                    background: input.get("run_in_background") == Some(&Value::Bool(true)),
                }
            });
            self.tools.insert(id.into(), ToolCall { name: name.into(), ts, turn, agent });
            self.acts.push(Act { id: id.into(), tool: name.into(), text: tool_sum(name, &input), ts });
            if self.acts.len() > ACTS {
                self.acts.remove(0);
            }
            if let Some(tn) = self.turns.last_mut() {
                *tn.tools.entry(name.into()).or_insert(0) += 1;
                let fp = [text(&input, "file_path"), text(&input, "notebook_path")]
                    .into_iter()
                    .find(|s| !s.is_empty());
                if let Some(fp) = fp.filter(|_| FILE_TOOLS.contains(&name)) {
                    if !tn.files.iter().any(|f| f == fp) {
                        tn.files.push(fp.into());
                    }
                }
            }
            match name {
                "TodoWrite" => {
                    self.todos = input.get("todos").and_then(Value::as_array).cloned().unwrap_or_default();
                }
                "TaskCreate" | "TaskUpdate" => {
                    let kept = keep(&input, &["taskId", "subject", "description", "owner", "status", "addBlockedBy"]);
                    self.task_ev.push((id.into(), name.into(), kept));
                }
                _ => {}
            }
        }
        self.last_kind = if has_tool { Kind::AssistantTool } else { Kind::AssistantEnd };
    }

    fn on_user(&mut self, d: &Value, ts: f64) {
        let content = d.get("message").and_then(|m| m.get("content")).unwrap_or(&Value::Null);
        if ts != 0.0 {
            self.last_entry = ts;
        }
        if let Value::Array(blocks) = content {
            let mut has_result = false;
            for b in blocks.iter().filter(|b| text(b, "type") == "tool_result") {
                has_result = true;
                let tur = d.get("toolUseResult").map_or(json!({}), |t| {
                    keep(t, &["status", "totalTokens", "usage", "totalToolUseCount", "resolvedModel", "handbackReport"])
                });
                let body = match b.get("content") {
                    Some(Value::String(s)) => s.clone(),
                    Some(Value::Array(parts)) => {
                        parts.iter().filter(|p| p.is_object()).map(|p| text(p, "text")).collect::<Vec<_>>().join(" ")
                    }
                    _ => String::new(),
                };
                self.results.insert(
                    text(b, "tool_use_id").into(),
                    ToolResult {
                        err: b.get("is_error").is_some_and(truthy),
                        ts,
                        tur,
                        text: body.chars().take(300).collect(),
                    },
                );
                self.last_kind = Kind::Result;
            }
            if has_result {
                return;
            }
        }
        let origin = d.get("origin").and_then(|o| o.get("kind")).and_then(Value::as_str);
        let Some(txt) = prompt_text(content) else { return };
        if origin == Some("task-notification") || txt.starts_with("<task-notification>") {
            for c in TOOL_USE_ID.captures_iter(&txt) {
                self.notified.insert(c[1].to_string());
            }
            return;
        }
        if txt.starts_with("[Request interrupted") {
            if let Some(turn) = self.turns.last_mut() {
                turn.stopped = true;
                if turn.end == 0.0 {
                    turn.end = ts;
                }
            }
            return;
        }
        if d.get("isMeta").is_some_and(truthy)
            || d.get("isSidechain").is_some_and(truthy)
            || !matches!(origin, None | Some("human"))
            || txt.is_empty()
            || txt.starts_with('<')
            || txt.starts_with("[Image: source")
        {
            return;
        }
        if let Some(turn) = self.turns.last_mut() {
            if turn.end == 0.0 {
                turn.end = ts;
            }
        }
        let cmd = SLASH_CMD.is_match(&txt) && content.to_string().contains("<command-name>");
        self.turns.push(Turn {
            ts,
            text: clip(&txt, 900),
            end: 0.0,
            dur: 0.0,
            stopped: false,
            tools: IndexMap::new(),
            files: Vec::new(),
            cmd,
        });
        self.last_kind = Kind::User;
    }

    fn tokens(&self) -> Tok {
        let mut t = Tok::default();
        for u in self.usage.values() {
            t.add(&u.tok);
        }
        t
    }

    /// Acciones recientes, la última primero.
    fn activity(&self, live: bool) -> Vec<Value> {
        self.acts
            .iter()
            .rev()
            .map(|a| {
                let st = match self.results.get(&a.id) {
                    Some(r) if r.err => "err",
                    Some(_) => "ok",
                    None if live => "run",
                    None => "stop",
                };
                json!({"tool": a.tool, "text": a.text, "ts": a.ts, "st": st})
            })
            .collect()
    }
}

// ------------------------------------------------------------------ escáner

struct Project<'a> {
    sessions: Vec<&'a Transcript>,
    tok: Tok,
    cost: f64,
    models: IndexMap<String, u64>,
    daily: IndexMap<String, (u64, u64)>,
    tasks: Vec<Value>,
    agents: Vec<Value>,
    requests: Vec<Value>,
    last: f64,
}

struct Scanner {
    home: String,
    claude: PathBuf,
    assistant: String,
    files: IndexMap<PathBuf, Transcript>,
    metas: HashMap<PathBuf, (SystemTime, Value)>,
}

/// Entradas no ocultas de un directorio, en el orden del sistema (como glob de Python).
fn list(dir: &Path) -> Vec<PathBuf> {
    fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| !e.file_name().to_string_lossy().starts_with('.'))
        .map(|e| e.path())
        .collect()
}

fn is_jsonl(p: &Path) -> bool {
    p.extension().is_some_and(|x| x == "jsonl")
}

fn file_name(p: &Path) -> String {
    p.file_name().map_or_else(String::new, |n| n.to_string_lossy().into_owned())
}

fn count(map: &mut IndexMap<&'static str, u64>, item: &Value) {
    let status = text(item, "status");
    if let Some(key) = COUNTS.iter().find(|k| **k == status) {
        *map.entry(key).or_insert(0) += 1;
    }
}

fn zero_counts() -> IndexMap<&'static str, u64> {
    COUNTS.iter().map(|k| (*k, 0)).collect()
}

fn number(v: &Value, key: &str) -> f64 {
    v.get(key).and_then(Value::as_f64).unwrap_or(0.0)
}

impl Scanner {
    fn new() -> Self {
        let env = |k: &str| std::env::var(k).ok().filter(|v| !v.is_empty());
        let home = env("HOME").unwrap_or_default();
        let claude = env("CLAUDE_CONFIG_DIR").map_or_else(|| Path::new(&home).join(".claude"), PathBuf::from);
        let state = env("XDG_STATE_HOME").map_or_else(|| Path::new(&home).join(".local/state"), PathBuf::from);
        Scanner {
            assistant: state.join("quantum/assistant").to_string_lossy().into_owned(),
            home,
            claude,
            files: IndexMap::new(),
            metas: HashMap::new(),
        }
    }

    fn meta(&mut self, path: PathBuf) -> Value {
        let Ok(mtime) = fs::metadata(&path).and_then(|m| m.modified()) else { return json!({}) };
        if let Some((t, v)) = self.metas.get(&path) {
            if *t == mtime {
                return v.clone();
            }
        }
        let v: Value = fs::read(&path)
            .ok()
            .and_then(|d| serde_json::from_slice(&d).ok())
            .unwrap_or_else(|| json!({}));
        self.metas.insert(path, (mtime, v.clone()));
        v
    }

    fn refresh(&mut self) -> bool {
        let projects: Vec<PathBuf> = list(&self.claude.join("projects"));
        let mut paths = Vec::new();
        for p in &projects {
            paths.extend(list(p).into_iter().filter(|f| is_jsonl(f)));
        }
        for p in &projects {
            for session in list(p) {
                paths.extend(list(&session.join("subagents")).into_iter().filter(|f| is_jsonl(f)));
            }
        }
        let mut changed = false;
        for p in &paths {
            let tr = self.files.entry(p.clone()).or_insert_with(|| {
                changed = true;
                Transcript::new(p)
            });
            changed |= tr.refresh();
        }
        let seen: HashSet<&PathBuf> = paths.iter().collect();
        let before = self.files.len();
        self.files.retain(|p, _| seen.contains(p));
        changed || self.files.len() != before
    }

    /// cwd de los procesos claude en marcha (~/.claude/sessions/<pid>.json).
    fn live_cwds(&self) -> HashMap<String, usize> {
        let mut out = HashMap::new();
        for p in list(&self.claude.join("sessions")) {
            let name = file_name(&p);
            let Some(pid) = name.strip_suffix(".json") else { continue };
            if pid.is_empty() || !pid.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            if let Ok(cwd) = fs::read_link(format!("/proc/{pid}/cwd")) {
                *out.entry(cwd.to_string_lossy().into_owned()).or_insert(0) += 1;
            }
        }
        out
    }

    fn build(&mut self) -> Value {
        let now = now();
        let today = day_of(now);
        let days: Vec<String> = (0..DAYS).rev().map(|i| day_of(now - 86400.0 * f64::from(i))).collect();
        let live = self.live_cwds();

        // session id -> [(transcripción del subagente, meta)]
        let sub_paths: Vec<PathBuf> = self
            .files
            .keys()
            .filter(|p| p.parent().is_some_and(|d| file_name(d) == "subagents"))
            .cloned()
            .collect();
        let sub_metas: Vec<Value> = sub_paths
            .iter()
            .map(|p| {
                let s = p.to_string_lossy();
                let base = s.strip_suffix(".jsonl").unwrap_or(&s);
                self.meta(PathBuf::from(format!("{base}.meta.json")))
            })
            .collect();
        let mut subs: HashMap<String, Vec<(&Transcript, Value)>> = HashMap::new();
        for (p, meta) in sub_paths.iter().zip(sub_metas) {
            let sid = p.parent().and_then(Path::parent).map_or_else(String::new, file_name);
            subs.entry(sid).or_default().push((&self.files[p], meta));
        }
        let mut mains: IndexMap<&str, &Transcript> = IndexMap::new();
        for (p, tr) in &self.files {
            if !p.parent().is_some_and(|d| file_name(d) == "subagents") {
                mains.insert(&tr.sid, tr);
            }
        }

        let mut projects: IndexMap<String, Project> = IndexMap::new();
        for tr in mains.values().copied() {
            if tr.usage.is_empty() && tr.turns.is_empty() {
                continue;
            }
            let cwd = if tr.cwd.is_empty() {
                let dir = tr.path.parent().map_or_else(String::new, file_name);
                format!("/{}", dir.trim_start_matches('-').replace('-', "/"))
            } else {
                tr.cwd.clone()
            };
            if cwd == self.assistant {
                continue;
            }
            projects
                .entry(cwd)
                .or_insert_with(|| Project {
                    sessions: Vec::new(),
                    tok: Tok::default(),
                    cost: 0.0,
                    models: IndexMap::new(),
                    daily: days.iter().map(|d| (d.clone(), (0, 0))).collect(),
                    tasks: Vec::new(),
                    agents: Vec::new(),
                    requests: Vec::new(),
                    last: 0.0,
                })
                .sessions
                .push(tr);
        }

        // nombre de oficina = última carpeta; si se repite se añade la carpeta superior
        let mut names: IndexMap<String, String> = projects
            .keys()
            .map(|cwd| {
                let trimmed = cwd.trim_end_matches('/');
                let base = trimmed.rsplit('/').next().filter(|b| !b.is_empty()).unwrap_or("/");
                let name = if trimmed == self.home { "~" } else { base };
                (cwd.clone(), name.to_string())
            })
            .collect();
        let mut seen = HashSet::new();
        let dup: HashSet<String> = names.values().filter(|n| !seen.insert(n.as_str())).cloned().collect();
        for (cwd, name) in &mut names {
            if dup.contains(name) {
                *name = last_two(cwd.trim_end_matches('/'));
            }
        }

        let mut out_projects: Vec<(f64, Value)> = Vec::new();
        let mut g_tok = Tok::default();
        let mut g_cost = 0.0;
        let mut g_counts = zero_counts();
        let (mut g_today, mut g_live, mut g_sessions) = (0u64, 0u64, 0usize);

        for (cwd, mut pr) in projects {
            pr.sessions.sort_by(|a, b| b.mtime.total_cmp(&a.mtime));
            let n_live = live.get(&cwd).copied().unwrap_or(0);
            let mut sess_out: Vec<Value> = Vec::new();
            for (idx, tr) in pr.sessions.clone().into_iter().enumerate() {
                let age = now - tr.mtime;
                let is_live = (idx < n_live && age < 6.0 * 3600.0) || age < LIVE_SECS;
                let pend: Vec<&str> = tr
                    .tools
                    .iter()
                    .filter(|(id, t)| !tr.results.contains_key(*id) && t.ts >= tr.last_entry - 1.0)
                    .map(|(_, t)| t.name.as_str())
                    .collect();
                let has_pend = !pend.is_empty();
                let auto = matches!(tr.perm.as_str(), "auto" | "bypassPermissions");
                let long = pend
                    .iter()
                    .any(|n| LONG_TOOLS.contains(n) || (matches!(*n, "Bash" | "PowerShell") && auto));
                let state = if !is_live {
                    "offline"
                } else if tr.last_kind == Kind::AssistantTool && has_pend && age > WAIT_SECS && !long {
                    "waiting"
                } else if tr.last_kind == Kind::AssistantEnd && age > 3.0 {
                    "idle"
                } else if age < 90.0 || has_pend {
                    "working"
                } else {
                    "idle"
                };
                g_live += u64::from(is_live);
                let s_tok = tr.tokens();
                let mut models: IndexMap<String, u64> = IndexMap::new();
                // suma una respuesta a los totales por modelo, por día y de hoy
                let mut tally = |u: &Usage, with_out: bool, pr: &mut Project, models: &mut IndexMap<String, u64>| {
                    let k = short_model(&u.model);
                    if !k.is_empty() {
                        *models.entry(k).or_insert(0) += u.total();
                    }
                    if let Some(d) = pr.daily.get_mut(&u.day) {
                        d.0 += u.total();
                        if with_out {
                            d.1 += u.tok[1];
                        }
                    }
                    if u.day == today {
                        g_today += u.total();
                    }
                };
                for u in tr.usage.values() {
                    tally(u, true, &mut pr, &mut models);
                }
                let waiting_tool = if state == "waiting" { pend.last().copied().unwrap_or("") } else { "" };
                let title = [&tr.title, &tr.last_prompt]
                    .into_iter()
                    .find(|s| !s.is_empty())
                    .map(String::as_str)
                    .or_else(|| tr.turns.last().map(|t| t.text.as_str()))
                    .unwrap_or("");
                let acts = tr.activity(is_live);
                let doing = |a: &Value| json!({"tool": a["tool"], "text": a["text"], "ts": a["ts"]});
                let current_doing = match state {
                    "waiting" => acts.iter().find(|a| a["st"] == "run").or(acts.first()).map(doing),
                    "working" => acts.first().map(doing),
                    _ => None,
                };
                let shown = if is_live || idx == 0 { acts.len() } else { acts.len().min(3) };
                let cur = tr.turns.last();
                let mut sess = json!({
                    "id": tr.sid, "title": clip(title, 90), "model": short_model(&tr.model), "start": tr.first,
                    "last": if tr.last > 0.0 { tr.last } else { tr.mtime }, "mtime": tr.mtime, "live": is_live,
                    "state": state, "branch": tr.branch, "waitingTool": waiting_tool, "cost": tr.cost,
                    "requests": tr.turns.len(), "activity": acts[..shown],
                    "current": cur.map_or_else(String::new, |t| clip(&t.text, 220)),
                    "currentTs": cur.map_or(json!(0), |t| json!(t.ts)),
                    "lastText": tr.last_text, "doing": current_doing,
                });

                // ---- subagentes de la sesión
                let mut by_tool: IndexMap<Option<String>, (&Transcript, &Value)> = IndexMap::new();
                for (st, m) in subs.get(&tr.sid).into_iter().flatten() {
                    by_tool.insert(m.get("toolUseId").and_then(Value::as_str).map(str::to_string), (*st, m));
                }
                let mut sub_tok = Tok::default();
                let mut agents: Vec<Value> = Vec::new();
                for (tid, call) in &tr.tools {
                    let Some(info) = &call.agent else { continue };
                    let res = tr.results.get(tid);
                    let none = json!({});
                    let tur = res.map_or(&none, |r| &r.tur);
                    let sub = by_tool.shift_remove(&Some(tid.clone()));
                    let st = sub.map(|s| s.0);
                    let meta = sub.map_or(&none, |s| s.1);
                    let a_tok = st.map_or_else(Tok::default, Transcript::tokens);
                    let tur_status = tur.get("status").filter(|v| !v.is_null()).map(plain);
                    let launched = tur_status.as_deref() == Some("async_launched");
                    let finished = meta.get("finished");
                    let finished_default = finished.map_or(true, truthy);
                    let status = match res {
                        Some(r) if r.err => "failed",
                        Some(_)
                            if matches!(tur_status.as_deref(), None | Some("completed"))
                                && !(tur_status.is_none() && st.is_some() && !finished_default) =>
                        {
                            "done"
                        }
                        Some(_) if launched => {
                            if finished.is_some_and(truthy) || tr.notified.contains(tid) {
                                "done"
                            } else if is_live && st.is_some_and(|s| now - s.mtime < 600.0) {
                                "running"
                            } else {
                                "stopped"
                            }
                        }
                        Some(_) if finished_default => "done",
                        Some(_) => "running",
                        None if is_live => "running",
                        None => "stopped",
                    };
                    let mut end = match (res, st) {
                        (Some(r), _) if status != "running" => r.ts,
                        (_, Some(s)) if status != "running" => s.last,
                        _ => 0.0,
                    };
                    if let Some(s) = st.filter(|_| status == "done" && launched) {
                        end = s.last;
                    }
                    let a_total = match a_tok.total() {
                        0 => int(tur, "totalTokens"),
                        n => n,
                    };
                    let model = [
                        text(tur, "resolvedModel"),
                        text(meta, "pickedEffortModel"),
                        st.map_or("", |s| s.model.as_str()),
                        info.model.as_str(),
                    ]
                    .into_iter()
                    .find(|s| !s.is_empty())
                    .unwrap_or("");
                    let report = match tur.get("handbackReport") {
                        Some(h) if h.is_object() => h.get("text").map_or_else(String::new, plain),
                        _ => res.map_or_else(String::new, |r| r.text.clone()),
                    };
                    let out_tok = match a_tok.0[1] {
                        0 => tur.get("usage").map_or(0, |u| int(u, "output_tokens")),
                        n => n,
                    };
                    let tools = match int(tur, "totalToolUseCount") {
                        0 => st.map_or(0, |s| s.tools.len() as u64),
                        n => n,
                    };
                    let activity = st.map_or_else(Vec::new, |s| {
                        let mut a = s.activity(status == "running");
                        a.truncate(5);
                        a
                    });
                    let agent_doing = st
                        .and_then(|s| s.acts.last())
                        .filter(|_| status == "running")
                        .map(|a| json!({"tool": a.tool, "text": a.text, "ts": a.ts}));
                    agents.push(json!({
                        "id": tid, "kind": "agent", "title": info.title, "detail": info.detail, "type": info.kind,
                        "model": short_model(model), "status": status, "ts": call.ts, "end": end,
                        "tokens": a_total, "out": out_tok, "tools": tools, "bg": launched || info.background,
                        "session": tr.sid, "result": clip(&report, 500), "activity": activity, "doing": agent_doing,
                    }));
                    sub_tok.add(&a_tok.0);
                    for u in st.into_iter().flat_map(|s| s.usage.values()) {
                        tally(u, true, &mut pr, &mut models);
                    }
                }
                // subagentes sin tool_use asociado (forks, sesiones antiguas): también cuentan
                for (st, meta) in by_tool.values() {
                    let a_tok = st.tokens();
                    sub_tok.add(&a_tok.0);
                    for u in st.usage.values() {
                        tally(u, false, &mut pr, &mut models);
                    }
                    let title = [text(meta, "description"), text(meta, "agentType")]
                        .into_iter()
                        .find(|s| !s.is_empty())
                        .unwrap_or(&st.sid);
                    let kind = Some(text(meta, "agentType")).filter(|s| !s.is_empty()).unwrap_or("?");
                    let done = meta.get("finished").map_or(true, truthy) || !is_live;
                    agents.push(json!({
                        "id": st.sid, "kind": "agent", "title": clip(title, 90), "detail": "", "type": kind,
                        "model": short_model(&st.model), "status": if done { "done" } else { "running" },
                        "ts": st.first, "end": st.last, "tokens": a_tok.total(), "out": a_tok.0[1],
                        "tools": st.tools.len(), "bg": false, "session": tr.sid, "result": "",
                    }));
                }

                // ---- peticiones del usuario (cada prompt = un encargo)
                let mut turn_tok: HashMap<i64, u64> = HashMap::new();
                for u in tr.usage.values() {
                    *turn_tok.entry(u.turn).or_insert(0) += u.total();
                }
                let mut agents_per_turn: HashMap<i64, u64> = HashMap::new();
                for a in &agents {
                    if let Some(t) = tr.tools.get(text(a, "id")) {
                        *agents_per_turn.entry(t.turn).or_insert(0) += 1;
                    }
                }
                let mut s_counts = zero_counts();
                for (i, tn) in tr.turns.iter().enumerate() {
                    let last = i + 1 == tr.turns.len();
                    let status = if tn.stopped {
                        "stopped"
                    } else if last && state == "waiting" {
                        "blocked"
                    } else if last && state == "working" {
                        "running"
                    } else if last && tn.end == 0.0 && !is_live && tr.last_kind != Kind::AssistantEnd {
                        "stopped"
                    } else {
                        "done"
                    };
                    let mut top: Vec<(&String, &u64)> = tn.tools.iter().collect();
                    top.sort_by(|a, b| b.1.cmp(a.1));
                    let tools: Map<String, Value> = top.into_iter().take(6).map(|(k, v)| (k.clone(), json!(v))).collect();
                    let request = json!({
                        "id": format!("{}:{i}", tr.sid), "kind": if tn.cmd { "command" } else { "request" },
                        "title": clip(&tn.text, 110), "tools": tools, "nTools": tn.tools.values().sum::<u64>(),
                        "files": tn.files[..tn.files.len().min(12)], "detail": tn.text, "status": status,
                        "ts": tn.ts, "end": tn.end, "dur": tn.dur,
                        "tokens": turn_tok.get(&(i as i64)).copied().unwrap_or(0),
                        "agents": agents_per_turn.get(&(i as i64)).copied().unwrap_or(0),
                        "session": tr.sid, "model": short_model(&tr.model),
                    });
                    if !tn.cmd {
                        count(&mut s_counts, &request);
                    }
                    pr.requests.push(request);
                }

                // ---- todo (TodoWrite) y tareas (TaskCreate/TaskUpdate)
                let mapped = |s: &str| match s {
                    "in_progress" => "running",
                    "completed" => "done",
                    _ => "pending",
                };
                let mut tasks: Vec<Value> = Vec::new();
                for (j, td) in tr.todos.iter().enumerate() {
                    let mut stt = mapped(text(td, "status"));
                    if stt != "done" && !is_live {
                        stt = "stopped";
                    }
                    let detail = [text(td, "activeForm"), text(td, "content")].into_iter().find(|s| !s.is_empty());
                    tasks.push(json!({
                        "id": format!("{}:todo{j}", tr.sid), "kind": "todo", "title": clip(text(td, "content"), 110),
                        "detail": clip(detail.unwrap_or(""), 300), "status": stt, "ts": tr.last, "session": tr.sid,
                    }));
                }
                struct Task {
                    subject: String,
                    description: String,
                    status: String,
                    blocked_by: IndexSet<String>,
                    owner: String,
                    ts: f64,
                }
                let mut tk: IndexMap<String, Task> = IndexMap::new();
                let mut seq = 0;
                for (tid, name, input) in &tr.task_ev {
                    let res = tr.results.get(tid);
                    if res.is_some_and(|r| r.err) {
                        continue;
                    }
                    let ts = tr.tools.get(tid).map_or(0.0, |t| t.ts);
                    if name == "TaskCreate" {
                        seq += 1;
                        let key = res
                            .and_then(|r| TASK_NUM.captures(&r.text))
                            .map_or_else(|| seq.to_string(), |c| c[1].to_string());
                        tk.insert(
                            key,
                            Task {
                                subject: text(input, "subject").into(),
                                description: text(input, "description").into(),
                                status: "pending".into(),
                                blocked_by: IndexSet::new(),
                                owner: text(input, "owner").into(),
                                ts,
                            },
                        );
                    } else {
                        let key = input.get("taskId").filter(|v| truthy(v)).map_or_else(String::new, plain);
                        let t = tk.entry(key.clone()).or_insert_with(|| Task {
                            subject: format!("Task #{key}"),
                            description: String::new(),
                            status: "pending".into(),
                            blocked_by: IndexSet::new(),
                            owner: String::new(),
                            ts,
                        });
                        set_if_text(&mut t.subject, input, "subject");
                        set_if_text(&mut t.description, input, "description");
                        set_if_text(&mut t.owner, input, "owner");
                        set_if_text(&mut t.status, input, "status");
                        for b in input.get("addBlockedBy").and_then(Value::as_array).into_iter().flatten() {
                            t.blocked_by.insert(plain(b));
                        }
                    }
                }
                for (k, t) in &tk {
                    if t.status == "deleted" {
                        continue;
                    }
                    let mut stt = mapped(&t.status);
                    let blockers: Vec<String> = t
                        .blocked_by
                        .iter()
                        .filter(|b| tk.get(*b).is_some_and(|x| x.status != "completed" && x.status != "deleted"))
                        .map(|b| format!("#{b}"))
                        .collect();
                    if stt == "pending" && !blockers.is_empty() {
                        stt = "blocked";
                    }
                    if stt == "running" && !is_live {
                        stt = "stopped";
                    }
                    tasks.push(json!({
                        "id": format!("{}:task{k}", tr.sid), "kind": "task",
                        "title": clip(&format!("#{k} {}", t.subject), 110), "detail": clip(&t.description, 600),
                        "status": stt, "ts": t.ts, "blockedBy": blockers, "owner": t.owner, "session": tr.sid,
                    }));
                }
                if state == "waiting" {
                    tasks.push(json!({
                        "id": format!("{}:wait", tr.sid), "kind": "permission",
                        "title": format!("Chờ duyệt: {waiting_tool}"),
                        "detail": "Claude đang chờ bạn cho phép dùng tool này trong terminal.",
                        "status": "blocked", "ts": tr.last_entry, "session": tr.sid,
                    }));
                }

                let mut total = s_tok;
                total.add(&sub_tok.0);
                sess["tokens"] = total.json();
                sess["turnTok"] = json!(turn_tok.get(&(tr.turns.len() as i64 - 1)).copied().unwrap_or(0));
                sess["agents"] = json!(agents.len());
                for item in tasks.iter().chain(&agents) {
                    count(&mut s_counts, item);
                }
                sess["counts"] = json!(s_counts);
                for (k, v) in models {
                    *pr.models.entry(k).or_insert(0) += v;
                }
                pr.tok.add(&total.0);
                pr.cost += tr.cost;
                pr.tasks.append(&mut tasks);
                pr.agents.append(&mut agents);
                pr.last = pr.last.max(tr.mtime);
                sess_out.push(sess);
            }

            let mut counts = zero_counts();
            let own_requests = pr.requests.iter().filter(|r| r["kind"] == "request");
            for item in pr.tasks.iter().chain(&pr.agents).chain(own_requests) {
                count(&mut counts, item);
            }
            for (k, v) in &counts {
                *g_counts.entry(k).or_insert(0) += v;
            }
            let pstate = ["waiting", "working", "idle"]
                .into_iter()
                .find(|s| sess_out.iter().any(|x| x["state"] == *s))
                .unwrap_or("offline");
            let order = |v: &Value| match text(v, "status") {
                "blocked" => 0,
                "running" => 1,
                "pending" => 2,
                "failed" => 3,
                "stopped" => 4,
                "done" => 5,
                _ => 9,
            };
            let by_status = |a: &Value, b: &Value| {
                order(a).cmp(&order(b)).then_with(|| number(b, "ts").total_cmp(&number(a, "ts")))
            };
            pr.tasks.sort_by(by_status);
            pr.agents.sort_by(by_status);
            pr.requests.sort_by(|a, b| number(b, "ts").total_cmp(&number(a, "ts")));
            g_tok.add(&pr.tok.0);
            g_cost += pr.cost;
            g_sessions += sess_out.len();

            let doing = sess_out.iter().find(|s| !s["doing"].is_null()).map(|s| {
                let mut d = s["doing"].clone();
                d["session"] = s["id"].clone();
                d
            });
            let (n_requests, n_agents) = (pr.requests.len(), pr.agents.len());
            pr.tasks.truncate(MAX_TASKS);
            pr.agents.truncate(MAX_TASKS);
            pr.requests.truncate(MAX_REQ);
            let mut models: Vec<(String, u64)> = pr.models.into_iter().collect();
            models.sort_by(|a, b| b.1.cmp(&a.1));
            let models: Map<String, Value> = models.into_iter().map(|(k, v)| (k, json!(v))).collect();
            let daily: Vec<Value> = days
                .iter()
                .map(|d| {
                    let (total, out) = pr.daily[d.as_str()];
                    json!({"day": d, "total": total, "out": out})
                })
                .collect();
            let any_live = sess_out.iter().any(|s| s["live"] == true);
            out_projects.push((
                pr.last,
                json!({
                    "key": cwd, "cwd": cwd, "name": names[&cwd], "doing": doing,
                    "short": if self.home.is_empty() { cwd.clone() } else { cwd.replacen(&self.home, "~", 1) },
                    "state": pstate, "live": any_live, "last": pr.last, "tokens": pr.tok.json(),
                    "cost": round4(pr.cost), "models": models, "daily": daily, "counts": counts,
                    "sessions": sess_out, "tasks": pr.tasks, "agents": pr.agents, "requests": pr.requests,
                    "nRequests": n_requests, "nAgents": n_agents,
                }),
            ));
        }
        out_projects.sort_by(|a, b| b.0.total_cmp(&a.0));
        let n_projects = out_projects.len();
        json!({
            "generated": now, "days": days,
            "totals": {"tokens": g_tok.json(), "cost": round4(g_cost), "today": g_today, "projects": n_projects,
                       "sessions": g_sessions, "live": g_live, "counts": g_counts},
            "projects": out_projects.into_iter().map(|p| p.1).collect::<Vec<_>>(),
        })
    }
}

fn round4(v: f64) -> f64 {
    (v * 1e4).round() / 1e4
}

pub fn run(args: &[String]) {
    let mut scanner = Scanner::new();
    let mut out = std::io::stdout().lock();
    if !args.iter().any(|a| a == "--watch") {
        scanner.refresh();
        let data = scanner.build();
        let body = if args.iter().any(|a| a == "--pretty") {
            serde_json::to_string_pretty(&data)
        } else {
            serde_json::to_string(&data)
        };
        let _ = writeln!(out, "{}", body.unwrap_or_default());
        return;
    }
    let interval = std::env::var("AGENTHQ_INTERVAL")
        .ok()
        .and_then(|v| v.parse().ok())
        .and_then(|v| Duration::try_from_secs_f64(v).ok())
        .unwrap_or(Duration::from_secs(2));
    let parent = std::os::unix::process::parent_id();
    let mut last = String::new();
    let mut tick = 0u64;
    loop {
        if std::os::unix::process::parent_id() != parent {
            return; // la app se cerró: no dejar el proceso huérfano
        }
        let changed = scanner.refresh();
        tick += 1;
        // aunque no cambie nada se rehace cada ~10 s: el estado depende del tiempo
        if changed || tick % 5 == 0 || last.is_empty() {
            let mut data = scanner.build();
            let generated = data["generated"].take();
            let body = data.to_string();
            if body != last {
                data["generated"] = generated;
                if writeln!(out, "{data}").and_then(|()| out.flush()).is_err() {
                    return;
                }
                last = body;
            }
        }
        std::thread::sleep(interval);
    }
}
