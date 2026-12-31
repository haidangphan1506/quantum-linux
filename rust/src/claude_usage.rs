//! Uso de Claude Code para la barra (antes scripts/claude-usage.py). Salida: un objeto JSON con
//! la sesión más reciente, los límites de 5 h / 7 días y los tokens sumados de ~/.claude/projects.

use chrono::{DateTime, Datelike, Local, TimeZone};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::io::{BufRead, BufReader, Seek, SeekFrom};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const API_TTL: f64 = 600.0; // s entre consultas a la API
const WEEK_START_DAY: i64 = 2; // miércoles (lunes = 0)
const RESET_HOUR: u32 = 4; // hora local del reinicio diario
const BLOCK: f64 = 5.0 * 3600.0;
const WEEK: f64 = 7.0 * 86400.0;
const CACHE_TTL_5M: i64 = 300;
const CACHE_TTL_1H: i64 = 3600;

#[derive(Serialize, Deserialize, Clone)]
struct Entry {
    ts: f64,
    model: String,
    input: u64,
    output: u64,
    cache_write: u64,
    cache_read: u64,
    ttl: i64,
    tok: u64,
}

/// Lo ya leído de un registro; mismo formato que la caché de la versión en Python.
#[derive(Serialize, Deserialize)]
struct Record {
    ino: u64,
    pos: u64,
    msgs: HashMap<String, Entry>,
}

#[derive(Serialize, Default, Clone)]
struct Totals {
    tokens: u64,
    msgs: u64,
    input: u64,
    output: u64,
    cache_write: u64,
    cache_read: u64,
}

impl Totals {
    fn add(&mut self, e: &Entry) {
        self.tokens += e.tok;
        self.msgs += 1;
        self.input += e.input;
        self.output += e.output;
        self.cache_write += e.cache_write;
        self.cache_read += e.cache_read;
    }
}

#[derive(Default)]
struct Models(BTreeMap<String, (u64, u64)>);

impl Models {
    fn add(&mut self, name: &str, tokens: u64) {
        let m = self.0.entry(name.to_string()).or_default();
        m.0 += tokens;
        m.1 += 1;
    }

    fn sorted(self) -> Vec<Value> {
        let mut v: Vec<_> = self.0.into_iter().collect();
        v.sort_by_key(|(_, (tokens, _))| std::cmp::Reverse(*tokens));
        v.into_iter()
            .map(|(model, (tokens, msgs))| json!({"model": model, "tokens": tokens, "msgs": msgs}))
            .collect()
    }
}

struct Paths {
    projects: PathBuf,
    state: PathBuf,
    creds: PathBuf,
}

fn parse_ts(s: &str) -> Option<f64> {
    DateTime::parse_from_rfc3339(s)
        .ok()
        .map(|d| d.timestamp_micros() as f64 / 1e6)
}

fn num(v: &Value, key: &str) -> f64 {
    v.get(key).and_then(Value::as_f64).unwrap_or(0.0)
}

fn read_json(path: &Path) -> Option<Value> {
    serde_json::from_slice(&fs::read(path).ok()?).ok()
}

fn write_atomic<T: Serialize>(dir: &Path, name: &str, value: &T) {
    let tmp = dir.join(format!("{name}.{}.tmp", std::process::id()));
    let ok = fs::create_dir_all(dir).is_ok()
        && serde_json::to_vec(value).is_ok_and(|data| fs::write(&tmp, data).is_ok())
        && fs::rename(&tmp, dir.join(name)).is_ok();
    if !ok {
        let _ = fs::remove_file(&tmp);
    }
}

fn find_logs(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        // igual que glob de Python: se ignoran los nombres ocultos
        if entry.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        let path = entry.path();
        if path.is_dir() {
            find_logs(&path, out);
        } else if path.extension().is_some_and(|x| x == "jsonl") {
            out.push(path);
        }
    }
}

fn entry_from_line(raw: &[u8], since: f64) -> Option<(Option<String>, Entry)> {
    let o: Value = serde_json::from_str(&String::from_utf8_lossy(raw)).ok()?;
    let m = o.get("message")?;
    let u = m.get("usage")?.as_object().filter(|u| !u.is_empty())?;
    let ts = parse_ts(o.get("timestamp")?.as_str()?)?;
    if ts < since {
        return None;
    }
    let n = |k: &str| u.get(k).and_then(Value::as_u64).unwrap_or(0);
    let long = u
        .get("cache_creation")
        .is_some_and(|c| num(c, "ephemeral_1h_input_tokens") != 0.0);
    let (input, output, cache_write) = (n("input_tokens"), n("output_tokens"), n("cache_creation_input_tokens"));
    let id = [m.get("id"), o.get("uuid")]
        .into_iter()
        .flatten()
        .find_map(|v| v.as_str().filter(|s| !s.is_empty()))
        .map(str::to_string);
    let entry = Entry {
        ts,
        model: m.get("model").and_then(Value::as_str).unwrap_or("").to_string(),
        input,
        output,
        cache_write,
        cache_read: n("cache_read_input_tokens"),
        ttl: if long { CACHE_TTL_1H } else { CACHE_TTL_5M },
        tok: input + output + cache_write,
    };
    Some((id, entry))
}

/// Lee lo añadido desde la última vez (solo líneas completas).
fn read_new(path: &Path, rec: &mut Record, since: f64) -> std::io::Result<()> {
    let mut reader = BufReader::new(fs::File::open(path)?);
    reader.seek(SeekFrom::Start(rec.pos))?;
    let mut raw = Vec::new();
    loop {
        raw.clear();
        if reader.read_until(b'\n', &mut raw)? == 0 || !raw.ends_with(b"\n") {
            return Ok(());
        }
        let pos = rec.pos;
        rec.pos += raw.len() as u64;
        if !raw.windows(7).any(|w| w == b"\"usage\"") {
            continue;
        }
        if let Some((id, entry)) = entry_from_line(&raw, since) {
            let key = id.unwrap_or_else(|| format!("{}:{pos}", path.display()));
            rec.msgs.insert(key, entry);
        }
    }
}

fn load_logs(paths: &Paths, since: f64) -> HashMap<String, Entry> {
    let mut old: HashMap<String, Record> = fs::read(paths.state.join("log-usage.cache"))
        .ok()
        .and_then(|d| serde_json::from_slice(&d).ok())
        .unwrap_or_default();
    let old_len = old.len();
    let mut new: BTreeMap<String, Record> = BTreeMap::new();
    let (mut changed, mut reused) = (false, 0);
    let mut files = Vec::new();
    find_logs(&paths.projects, &mut files);
    for path in files {
        let Ok(st) = fs::metadata(&path) else { continue };
        if (st.mtime() as f64 + st.mtime_nsec() as f64 / 1e9) < since {
            continue;
        }
        let key = path.to_string_lossy().into_owned();
        let prev = old.remove(&key);
        reused += usize::from(prev.is_some());
        // archivo nuevo, sustituido o recortado: se lee desde el principio
        let mut rec = prev
            .filter(|r| r.ino == st.ino() && st.len() >= r.pos)
            .unwrap_or_else(|| Record { ino: st.ino(), pos: 0, msgs: HashMap::new() });
        if st.len() > rec.pos {
            let pos = rec.pos;
            if read_new(&path, &mut rec, since).is_err() {
                continue;
            }
            changed |= rec.pos != pos;
        }
        new.insert(key, rec);
    }
    if changed || new.len() != old_len || reused != old_len {
        write_atomic(&paths.state, "log-usage.cache", &new);
    }
    // las entradas en streaming repiten el id: gana la última
    new.into_values()
        .flat_map(|r| r.msgs)
        .filter(|(_, e)| e.ts >= since)
        .collect()
}

/// Las 04:00 (hora local) del día en que cae `ts`.
fn reset_hour_of(ts: f64) -> f64 {
    Local
        .timestamp_opt(ts as i64, 0)
        .single()
        .and_then(|d| d.date_naive().and_hms_opt(RESET_HOUR, 0, 0))
        .and_then(|d| Local.from_local_datetime(&d).earliest())
        .map_or(ts, |d| d.timestamp() as f64)
}

fn log_usage(entries: &[Entry], now: f64) -> Map<String, Value> {
    // bloques de 5 h (como ccusage)
    let mut cur: Option<(f64, f64, f64, Totals)> = None; // inicio, fin, primera, totales
    for e in entries {
        if cur.as_ref().map_or(true, |b| e.ts >= b.1) {
            let start = e.ts - e.ts.rem_euclid(3600.0);
            cur = Some((start, start + BLOCK, e.ts, Totals::default()));
        }
        if let Some(b) = cur.as_mut() {
            b.3.add(e);
        }
    }
    let cur = cur.filter(|b| now < b.1);
    let mut block = json!(Totals::default());
    let (mut reset, mut start, mut burn) = (0, 0, 0);
    if let Some((s, end, first, totals)) = &cur {
        block = json!(totals);
        reset = *end as i64;
        start = *s as i64;
        let hours = ((now - first) / 3600.0).max(1.0 / 6.0);
        burn = (totals.tokens as f64 / hours) as i64;
    }
    block["active"] = json!(cur.is_some());
    block["reset"] = json!(reset);
    block["start"] = json!(start);
    block["burn_per_h"] = json!(burn);

    // ciclo diario desde las 04:00
    let mut d4 = reset_hour_of(now);
    if d4 > now {
        d4 -= 86400.0;
    }
    let mut day = Totals::default();
    let mut day_models = Models::default();
    for e in entries.iter().filter(|e| e.ts >= d4) {
        day.add(e);
        let name = if e.model.is_empty() { "?" } else { &e.model };
        if !name.starts_with('<') {
            day_models.add(name, e.tok);
        }
    }
    let mut since4 = json!(day);
    since4["start"] = json!(d4 as i64);
    since4["models"] = json!(day_models.sorted());

    // semana desde el último miércoles a las 04:00
    let weekday = Local
        .timestamp_opt(d4 as i64, 0)
        .single()
        .map_or(0, |d| i64::from(d.weekday().num_days_from_monday()));
    let w0 = reset_hour_of(d4 - (weekday - WEEK_START_DAY).rem_euclid(7) as f64 * 86400.0);
    let mut week_totals = Totals::default();
    let mut week_models = Models::default();
    let mut daily = [0u64; 7];
    for e in entries.iter().filter(|e| e.ts >= w0) {
        week_totals.add(e);
        let name = if e.model.is_empty() { "?" } else { &e.model };
        if name.starts_with('<') {
            continue;
        }
        week_models.add(name, e.tok);
        if let Some(d) = daily.get_mut(((e.ts - w0) / 86400.0) as usize) {
            *d += e.tok;
        }
    }
    let mut week = json!(week_totals);
    week["start"] = json!(w0 as i64);
    week["daily"] = json!(daily);
    week["models"] = json!(week_models.sorted());

    // caché del prompt: el último uso fija cuándo caduca
    let cache = entries
        .iter()
        .rev()
        .find(|e| e.cache_write != 0 || e.cache_read != 0)
        .map_or_else(
            || json!({"last": 0, "ttl": CACHE_TTL_5M, "left": 0}),
            |e| json!({"last": e.ts as i64, "ttl": e.ttl, "left": ((e.ts + e.ttl as f64 - now) as i64).max(0)}),
        );

    let mut out = Map::new();
    out.insert("block".into(), block);
    out.insert("week".into(), week);
    out.insert("cache".into(), cache);
    out.insert("since4".into(), since4);
    out
}

fn fetch_limits(creds: &Path, now: f64) -> Option<Map<String, Value>> {
    let creds = read_json(creds)?;
    let token = creds.pointer("/claudeAiOauth/accessToken")?.as_str()?;
    let data: Value = ureq::get("https://api.anthropic.com/api/oauth/usage")
        .timeout(Duration::from_secs(8))
        .set("Authorization", &format!("Bearer {token}"))
        .set("anthropic-beta", "oauth-2025-04-20")
        .set("User-Agent", "quantum-bar")
        .call()
        .ok()?
        .into_json()
        .ok()?;
    let mut limits = Map::new();
    for key in ["five_hour", "seven_day"] {
        let Some(v) = data.get(key) else { continue };
        let used = v.get("utilization").filter(|u| !u.is_null());
        let resets = v.get("resets_at").and_then(Value::as_str).filter(|s| !s.is_empty());
        if let (Some(used), Some(resets)) = (used, resets) {
            let resets = parse_ts(resets).unwrap_or(0.0) as i64;
            limits.insert(key.into(), json!({"used": used, "resets": resets, "read": now as i64}));
        }
    }
    (!limits.is_empty()).then_some(limits)
}

/// % usado según la API, como mucho cada API_TTL s; si falla, la última lectura guardada.
fn api_limits(paths: &Paths, now: f64) -> Map<String, Value> {
    let mut cache = read_json(&paths.state.join("api-usage.cache"))
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default();
    if now - cache.get("tried").and_then(Value::as_f64).unwrap_or(0.0) >= API_TTL {
        cache.insert("tried".into(), json!(now)); // también si falla
        if let Some(limits) = fetch_limits(&paths.creds, now) {
            cache.insert("limits".into(), Value::Object(limits));
        }
        write_atomic(&paths.state, "api-usage.cache", &cache);
    }
    cache
        .get("limits")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default()
}

fn statusline_state(paths: &Paths, now: f64) -> Map<String, Value> {
    let mut sessions: Vec<Value> = fs::read_dir(&paths.state)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "json"))
        .filter_map(|p| read_json(&p))
        .filter(Value::is_object)
        .collect();
    sessions.sort_by(|a, b| num(b, "updated").total_cmp(&num(a, "updated")));

    // para cada ventana, la lectura más reciente; si ya se reinició, used = null
    let mut limits = Map::new();
    for key in ["five_hour", "seven_day"] {
        let found = sessions.iter().find_map(|s| {
            let v = s.get("limits")?.get(key)?;
            v.get("used").filter(|u| !u.is_null()).map(|used| (s, v, used))
        });
        if let Some((s, v, used)) = found {
            let resets = num(v, "resets");
            limits.insert(
                key.into(),
                json!({
                    "used": if resets > now { used.clone() } else { Value::Null },
                    "resets": v.get("resets").filter(|r| !r.is_null()).cloned().unwrap_or(json!(0)),
                    "read": s.get("updated").cloned().unwrap_or(json!(0)),
                }),
            );
        }
    }
    for (key, v) in api_limits(paths, now) {
        if limits.get(&key).map_or(true, |cur| num(&v, "read") > num(cur, "read")) {
            let used = if num(&v, "resets") > now { v["used"].clone() } else { Value::Null };
            limits.insert(key, json!({"used": used, "resets": v["resets"], "read": v["read"]}));
        }
    }

    let recent: Vec<_> = sessions.iter().filter(|s| now - num(s, "updated") < BLOCK).collect();
    let cost: f64 = recent.iter().map(|s| num(s, "cost_usd")).sum();

    let mut out = Map::new();
    out.insert("session".into(), sessions.first().cloned().unwrap_or(Value::Null));
    out.insert("limits".into(), if limits.is_empty() { Value::Null } else { limits.into() });
    out.insert("sessions_5h".into(), json!(recent.len()));
    out.insert("cost_5h".into(), json!((cost * 100.0).round() / 100.0));
    out
}

pub fn run() {
    let home = PathBuf::from(std::env::var_os("HOME").unwrap_or_default());
    let paths = Paths {
        projects: home.join(".claude/projects"),
        state: home.join(".local/state/quantum/claude"),
        creds: home.join(".claude/.credentials.json"),
    };
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64());

    let mut out = Map::new();
    out.insert("updated".into(), json!(now as i64));
    out.extend(statusline_state(&paths, now));
    let mut entries: Vec<Entry> = load_logs(&paths, now - WEEK).into_values().collect();
    entries.sort_by(|a, b| a.ts.total_cmp(&b.ts));
    out.extend(log_usage(&entries, now));
    println!("{}", Value::Object(out));
}
