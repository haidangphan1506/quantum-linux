//! statusLine de Claude Code (antes scripts/claude-statusline.py). Lee por stdin el JSON de la
//! sesión, guarda ~/.local/state/quantum/claude/<sesión>.json para la barra y imprime una línea.
//! Nunca falla: cualquier error se ignora y la salida queda vacía o parcial.

use quantum_core::json;
use quantum_core::paths;
use serde_json::{json, Map, Value};
use std::fs;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

/// Bytes finales del registro de Jev que se leen (como antes: 256 KB).
const GATE_TAIL: u64 = 262_144;

fn now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64())
}

/// Python: `bool(x)` para los valores que pueden aparecer en el registro.
fn truthy(v: Option<&Value>) -> bool {
    match v {
        None | Some(Value::Null) => false,
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_f64().is_some_and(|f| f != 0.0),
        Some(Value::String(s)) => !s.is_empty(),
        Some(Value::Array(a)) => !a.is_empty(),
        Some(Value::Object(o)) => !o.is_empty(),
    }
}

fn text(v: Option<&Value>) -> Option<&str> {
    v.and_then(Value::as_str).filter(|s| !s.is_empty())
}

/// Python `round(v, 1)` cho số; ngược lại null.
fn pct(v: Option<&Value>) -> Option<f64> {
    let f = v?.as_f64()?;
    Some((f * 10.0).round() / 10.0)
}

fn lang() -> &'static str {
    let path = paths::config_home().join("quantum/settings.json");
    let en = json::read::<Value>(&path)
        .and_then(|v| v.get("ui")?.get("lang").and_then(Value::as_str).map(|s| s == "en"))
        .unwrap_or(false);
    if en {
        "en"
    } else {
        "vi"
    }
}

fn labels(lang: &str) -> [&'static str; 3] {
    if lang == "en" {
        ["Context", "5 h", "7 days"]
    } else {
        ["Ngữ cảnh", "5 giờ", "7 ngày"]
    }
}

/// Tóm tắt lượt prompt gần nhất của phiên: model Jev gợi ý + số lần gọi Jev (theo gate.jsonl).
fn jev_last_turn(sid: &str) -> String {
    let path = paths::state_home().join("jev-router/gate.jsonl");
    let Ok(mut f) = fs::File::open(path) else { return String::new() };
    let Ok(len) = f.seek(SeekFrom::End(0)) else { return String::new() };
    let _ = f.seek(SeekFrom::Start(len.saturating_sub(GATE_TAIL)));
    let mut buf = Vec::new();
    if f.read_to_end(&mut buf).is_err() {
        return String::new();
    }
    let body = String::from_utf8_lossy(&buf);
    let rows: Vec<Value> = body
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter(|r| r.get("session").and_then(Value::as_str) == Some(sid) && truthy(r.get("turn")))
        .collect();
    let Some(turn) = rows.iter().filter_map(|r| r["turn"].as_f64()).reduce(f64::max) else {
        return String::new();
    };
    let group: Vec<&Value> = rows.iter().filter(|r| r["turn"].as_f64() == Some(turn)).collect();
    let calls = group.iter().filter(|r| truthy(r.get("jev"))).count();
    let picked = group
        .iter()
        .rev()
        .filter(|r| r.get("mode").and_then(Value::as_str) == Some("prompt"))
        .find_map(|r| text(r.get("model")));
    let mut out = picked.map(|m| format!("gợi ý {m}, ")).unwrap_or_default();
    out.push_str(&format!("{calls} lần gọi"));
    out
}

fn effort(d: &Value, model_id: &str) -> Option<String> {
    let direct = match d.get("effort") {
        Some(Value::Object(o)) => o.get("level").and_then(Value::as_str).map(str::to_string),
        Some(Value::String(s)) if !s.is_empty() => Some(s.clone()),
        _ => None,
    };
    direct
        .or_else(|| text(d.get("effort_level")).map(str::to_string))
        .or_else(|| text(d.get("effortLevel")).map(str::to_string))
        .or_else(|| {
            let st = json::read::<Value>(&paths::home().join(".claude/settings.json"))?;
            text(st.get("modelSettings")?.get(model_id)?.get("effortLevel"))
                .or_else(|| text(st.get("effortLevel")))
                .map(str::to_string)
        })
}

fn state_dir() -> PathBuf {
    paths::home().join(".local/state/quantum/claude")
}

/// Escribe el registro de la sesión con un .tmp y renombrado, para que la barra nunca lea a medias.
fn save(sid: &str, rec: &Value) -> bool {
    let dir = state_dir();
    if fs::create_dir_all(&dir).is_err() {
        return false;
    }
    json::write_atomic(&dir.join(format!("{sid}.json")), rec).is_ok()
}

/// Devuelve la línea para Claude Code; None si la entrada no es JSON.
pub fn line(input: &str) -> Option<String> {
    let d: Value = serde_json::from_str(input).ok()?;
    if !d.is_object() {
        return None;
    }
    let obj = |k: &str| d.get(k).cloned().unwrap_or(json!({}));
    let ctx = obj("context_window");
    let cur = ctx.get("current_usage").cloned().unwrap_or(json!({}));
    let size = ctx.get("context_window_size").and_then(Value::as_f64).unwrap_or(0.0);
    let ctx_tokens = match ctx.get("total_input_tokens").and_then(Value::as_f64) {
        Some(t) => t,
        None => ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
            .iter()
            .map(|k| cur.get(*k).and_then(Value::as_f64).unwrap_or(0.0))
            .sum(),
    };
    let mut used = pct(ctx.get("used_percentage"));
    if used.is_none() && size > 0.0 && ctx_tokens > 0.0 {
        used = pct(Some(&json!(ctx_tokens * 100.0 / size)));
    }

    let rl = obj("rate_limits");
    let cost = obj("cost");
    let cache = obj("prompt_cache");
    let sid = text(d.get("session_id")).unwrap_or("unknown").to_string();
    let model = obj("model");
    let model_name = text(model.get("display_name")).or_else(|| text(model.get("id"))).unwrap_or("").to_string();
    let cwd = text(obj("workspace").get("current_dir")).or_else(|| text(d.get("cwd"))).unwrap_or("").to_string();

    let mut limits = Map::new();
    for key in ["five_hour", "seven_day"] {
        if let Some(v) = rl.get(key).filter(|v| v.is_object()) {
            limits.insert(
                key.into(),
                json!({ "used": pct(v.get("used_percentage")), "resets": v.get("resets_at").cloned().unwrap_or(Value::Null) }),
            );
        }
    }
    let cost_usd = cost.get("total_cost_usd").and_then(Value::as_f64);
    let rec = json!({
        "updated": now() as i64,
        "session_id": sid,
        "name": text(d.get("session_name")).unwrap_or(""),
        "cwd": cwd,
        "model": model_name,
        "ctx_pct": used,
        "ctx_tokens": ctx_tokens as i64,
        "ctx_size": size as i64,
        "cost_usd": cost.get("total_cost_usd").cloned().unwrap_or(Value::Null),
        "duration_ms": cost.get("total_duration_ms").cloned().unwrap_or(Value::Null),
        "lines_added": cost.get("total_lines_added").cloned().unwrap_or(Value::Null),
        "lines_removed": cost.get("total_lines_removed").cloned().unwrap_or(Value::Null),
        "cache_warm": if truthy(cache.get("caching_observed")) { cache.get("warm").cloned().unwrap_or(Value::Null) } else { Value::Null },
        "limits": if limits.is_empty() { Value::Null } else { Value::Object(limits.clone()) },
    });
    let _ = save(&sid, &rec);

    let l = labels(lang());
    let mut parts: Vec<String> = Vec::new();
    if !cwd.is_empty() {
        let base = cwd.trim_end_matches('/').rsplit('/').next().unwrap_or("");
        parts.push(format!("📁 {}", if base.is_empty() { "/" } else { base }));
    }
    if !model_name.is_empty() {
        parts.push(model_name.clone());
    }
    let mid = text(model.get("id")).unwrap_or("");
    if let Some(e) = effort(&d, mid) {
        parts.push(format!("effort: {e}"));
    }
    if let Some(u) = used {
        parts.push(format!("{} {:.0}%", l[0], u));
    }
    for (key, label) in [("five_hour", l[1]), ("seven_day", l[2])] {
        if let Some(u) = limits.get(key).and_then(|v| v.get("used")).and_then(Value::as_f64) {
            parts.push(format!("{label} {u:.0}%"));
        }
    }
    if let Some(c) = cost_usd {
        parts.push(format!("${c:.2}"));
    }
    // Jev: lần gọi tới API TypeSafe, do skill jev-router ghi vào count.json
    let count =
        json::read::<Value>(&paths::state_home().join("jev-router/count.json")).and_then(|v| v.get("calls")?.as_f64());
    let mut jev = count.map(|c| format!("Jev {}", c as i64));
    let last = jev_last_turn(&sid);
    if let (Some(j), false) = (jev.as_mut(), last.is_empty()) {
        j.push_str(&format!(" (lượt vừa rồi: {last})"));
    }
    parts.extend(jev);
    Some(parts.join("  ·  "))
}

/// Punto de entrada de `quantum-helper statusline`: nunca devuelve error.
pub fn run() {
    let mut input = String::new();
    if std::io::stdin().read_to_string(&mut input).is_err() {
        return;
    }
    if let Some(out) = line(&input) {
        let mut stdout = std::io::stdout().lock();
        let _ = writeln!(stdout, "{out}");
    }
}
