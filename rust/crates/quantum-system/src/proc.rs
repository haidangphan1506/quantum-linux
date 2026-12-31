//! Lectores de /proc comunes a sysinfo y al Monitor de actividad.

use std::collections::HashMap;
use std::fs;
use std::sync::LazyLock;

/// Raíz desde la que se leen /proc y /sys; solo la cambian las pruebas.
static ROOT: LazyLock<String> = LazyLock::new(|| std::env::var("QUANTUM_ROOT").unwrap_or_default());

pub fn sys(path: &str) -> String {
    format!("{}{path}", *ROOT)
}

/// Contenido del archivo, o vacío si no se puede leer.
pub fn read(path: &str) -> String {
    fs::read(path).map_or_else(|_| String::new(), |d| String::from_utf8_lossy(&d).into_owned())
}

/// (nombre, [user nice system idle iowait irq softirq steal]) de cada línea cpu* de /proc/stat.
/// guest y guest_nice no se leen: el núcleo ya los cuenta dentro de user y nice.
pub fn cpu_times() -> Vec<(String, [i64; 8])> {
    read(&sys("/proc/stat"))
        .lines()
        .filter(|l| l.starts_with("cpu"))
        .filter_map(|line| {
            let mut it = line.split_whitespace();
            let name = it.next()?.to_string();
            let mut v = [0i64; 8];
            for slot in v.iter_mut() {
                *slot = it.next()?.parse().ok()?;
            }
            Some((name, v))
        })
        .collect()
}

/// /proc/meminfo en bytes.
pub fn meminfo() -> HashMap<String, i64> {
    read(&sys("/proc/meminfo"))
        .lines()
        .filter_map(|line| {
            let (k, v) = line.split_once(':')?;
            let kb: i64 = v.split_whitespace().next()?.parse().ok()?;
            Some((k.to_string(), kb * 1024))
        })
        .collect()
}
