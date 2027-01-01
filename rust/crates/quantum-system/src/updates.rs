//! Actualizaciones pendientes (antes services/Updates.qml: checkupdates y paru -Qua) y la lista de
//! paquetes que piden reiniciar (anotada por el hook de pacman en /run/quantum/reboot-required).
//! Sin shell: cada comando se lanza directamente, sin pasar por `sh -c`.

use serde_json::{json, Value};
use std::collections::BTreeSet;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

/// Archivo del hook de pacman; QUANTUM_REBOOT_FILE lo cambia para pruebas.
pub fn reboot_file() -> PathBuf {
    std::env::var_os("QUANTUM_REBOOT_FILE")
        .filter(|v| !v.is_empty())
        .map_or_else(|| PathBuf::from("/run/quantum/reboot-required"), PathBuf::from)
}

/// Paquetes que piden reinicio, sin líneas vacías.
pub fn reboot_packages(path: &PathBuf) -> Vec<String> {
    fs::read_to_string(path)
        .map(|t| t.lines().map(str::trim).filter(|l| !l.is_empty()).map(str::to_string).collect())
        .unwrap_or_default()
}

/// Salida de checkupdates y de paru -Qua (si hay paru). Una línea «#nombre» marca un paquete de
/// Quantum; «nombre viejo -> nuevo» es una actualización. Un fallo de cualquiera deja la lista
/// vacía para esa fuente, nunca un error.
pub fn fetch() -> String {
    let mut out = String::new();
    if let Ok(o) = Command::new("checkupdates").stderr(std::process::Stdio::null()).output() {
        out.push_str(&String::from_utf8_lossy(&o.stdout));
    }
    if let Ok(o) = Command::new("paru").arg("-Qua").stderr(std::process::Stdio::null()).output() {
        out.push_str(&String::from_utf8_lossy(&o.stdout));
    }
    out
}

/// Convierte la salida de `fetch` en {count, quantumCount, list: [{name, from, to, quantum}]}.
/// La lista va primero la de Quantum y luego por nombre, sin nombres repetidos.
pub fn parse(text: &str) -> Value {
    let mut quantum = BTreeSet::new();
    let mut seen = BTreeSet::new();
    let mut items: Vec<(String, String, String)> = Vec::new();
    for line in text.lines() {
        if let Some(name) = line.strip_prefix('#') {
            quantum.insert(name.to_string());
            continue;
        }
        let parts: Vec<&str> = line.split_whitespace().collect();
        if let [name, from, "->", to, ..] = parts[..] {
            if seen.insert(name.to_string()) {
                items.push((name.into(), from.into(), to.into()));
            }
        }
    }
    let mut list: Vec<Value> = items
        .into_iter()
        .map(|(name, from, to)| json!({ "name": name, "from": from, "to": to, "quantum": quantum.contains(&name) }))
        .collect();
    list.sort_by(|a, b| {
        let (qa, qb) = (a["quantum"] == true, b["quantum"] == true);
        qb.cmp(&qa).then_with(|| a["name"].as_str().cmp(&b["name"].as_str()))
    });
    let quantum_count = list.iter().filter(|i| i["quantum"] == true).count();
    json!({ "count": list.len(), "quantumCount": quantum_count, "list": list })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_updates_and_orders_quantum_first() {
        let text = "#quantum-shell\nfirefox 1.0-1 -> 2.0-1\nquantum-shell 0.1-1 -> 0.2-1\nfirefox 1.0-1 -> 2.0-1\nlinea rara\n";
        let v = parse(text);
        assert_eq!(v["count"], 2);
        assert_eq!(v["quantumCount"], 1);
        assert_eq!(v["list"][0]["name"], "quantum-shell");
        assert_eq!(v["list"][0]["quantum"], true);
        assert_eq!(v["list"][1]["name"], "firefox");
    }

    #[test]
    fn empty_output_is_empty_list() {
        let v = parse("");
        assert_eq!(v, json!({ "count": 0, "quantumCount": 0, "list": [] }));
    }

    #[test]
    fn reboot_list_skips_blank_lines() {
        let dir = std::env::temp_dir().join(format!("qu-reboot-{}", std::process::id()));
        fs::write(&dir, "  linux-zen \n\nmesa\n").unwrap();
        assert_eq!(reboot_packages(&dir), vec!["linux-zen", "mesa"]);
        let _ = fs::remove_file(&dir);
    }
}
