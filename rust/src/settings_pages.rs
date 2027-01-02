//! Órdenes sueltas para el fondo de pantalla y las páginas de Ajustes:
//!   wallpapers list <carpeta>...      → JSON con las rutas
//!   wallpapers prepare <video>...     → miniaturas y pósters que falten
//!   datetime [zones | ntp true|false | zone <zona>]
//!   locale | privacy                  → JSON
//!   keybinds [--json | --strings <strings.json>]

use quantum_core::{i18n::Tables, paths, settings::Settings};
use quantum_system::{hypr, sysconf, wallpapers};
use serde_json::{json, Value};
use std::io::Write;
use std::path::PathBuf;

fn done<T>(result: zbus::Result<T>, show: impl FnOnce(T)) -> i32 {
    match result {
        Ok(value) => {
            show(value);
            0
        }
        Err(e) => {
            eprintln!("{e}");
            1
        }
    }
}

fn paths_of(args: &[&str]) -> Vec<PathBuf> {
    args.iter().map(PathBuf::from).collect()
}

/// Las descripciones están en español en la config; las numeradas traducen solo el texto.
fn translate(tables: &Tables, lang: &str, text: &str) -> String {
    if lang == "es" {
        return text.to_string();
    }
    match text.rsplit_once(' ') {
        Some((head, n)) if n.parse::<u32>().is_ok() => format!("{} {n}", tables.t(lang, head)),
        _ => tables.t(lang, text).to_string(),
    }
}

fn keybinds(args: &[&str]) -> i32 {
    let binds = match hypr::request("j/binds").map(|t| serde_json::from_str::<Value>(&t)) {
        Ok(Ok(v)) => v,
        _ => {
            eprintln!("Hyprland no responde");
            return 1;
        }
    };
    let found = sysconf::shortcuts(&binds);
    if args == ["--json"] {
        let list: Vec<Value> = found.iter().map(|(k, a)| json!({"k": k, "a": a})).collect();
        println!("{}", Value::from(list));
        return 0;
    }
    let tables = match args {
        ["--strings", file] => std::fs::read_to_string(file).ok().and_then(|t| Tables::parse(&t)),
        _ => None,
    };
    let settings = Settings::load(&paths::config_home().join("quantum").join("settings.json"));
    let lang = settings.as_ref().and_then(|s| s.get("ui.lang")).and_then(Value::as_str).unwrap_or("es");
    for (keys, action) in found {
        let action = tables.as_ref().map_or_else(|| action.clone(), |t| translate(t, lang, &action));
        // sin panic si lo leen con `head`
        if writeln!(std::io::stdout(), "  {keys:<28} {action}").is_err() {
            break;
        }
    }
    0
}

pub fn run(args: &[&str]) -> i32 {
    match *args {
        ["wallpapers", "list", ref dirs @ ..] => {
            println!("{}", json!(wallpapers::list(&paths_of(dirs))));
            0
        }
        ["wallpapers", "prepare", ref videos @ ..] => {
            // ffmpeg ya usa varios hilos: la mitad de los núcleos, como mucho 4
            let cores = std::thread::available_parallelism().map_or(1, |n| n.get());
            i32::from(wallpapers::prepare(&paths_of(videos), (cores / 2).min(4)) > 0)
        }
        ["datetime"] => done(sysconf::datetime(), |v| println!("{v}")),
        ["datetime", "zones"] => done(sysconf::timezones(), |v| println!("{}", json!(v))),
        ["datetime", "ntp", on @ ("true" | "false")] => done(sysconf::set_ntp(on == "true"), drop),
        ["datetime", "zone", zone] => done(sysconf::set_timezone(zone), drop),
        ["locale"] => done(sysconf::lang(), |v| println!("{}", json!({ "lang": v }))),
        ["privacy"] => {
            println!("{}", sysconf::privacy());
            0
        }
        ["keybinds", ref rest @ ..] => keybinds(rest),
        _ => {
            eprintln!("uso: quantum-helper wallpapers|datetime|locale|privacy|keybinds …");
            2
        }
    }
}
