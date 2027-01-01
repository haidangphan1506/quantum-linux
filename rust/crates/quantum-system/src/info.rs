//! Datos fijos del equipo para las páginas de Ajustes y «Acerca de» (antes scripts sh -c en
//! QML: os-release, DMI, cpuinfo, lsblk, df, du, /etc/passwd, sysfs de la batería). Nada de `sh`:
//! lo que no es un archivo se pide directamente a su programa (lspci, lsblk, du).

use libc::statvfs;
use quantum_core::paths;
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;
use std::ffi::CString;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn read_trim(path: impl AsRef<Path>) -> Option<String> {
    fs::read_to_string(path).ok().map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
}

/// /etc/os-release: clave → valor sin comillas.
fn os_release() -> BTreeMap<String, String> {
    let text = fs::read_to_string("/etc/os-release").unwrap_or_default();
    text.lines()
        .filter_map(|l| l.split_once('='))
        .map(|(k, v)| (k.trim().to_string(), v.trim().trim_matches('"').trim_matches('\'').to_string()))
        .collect()
}

/// Nombre comercial: product_family o product_version (Lenovo), con product_name como último recurso.
fn model() -> String {
    let dmi = |f: &str| read_trim(format!("/sys/class/dmi/id/{f}")).unwrap_or_default();
    let bad = |s: &str| s.is_empty() || s == "Default string" || s.starts_with("To be filled") || s == "None";
    let mut fam = dmi("product_family");
    if bad(&fam) {
        fam = dmi("product_version");
    }
    if bad(&fam) {
        fam = dmi("product_name");
    }
    fam
}

fn cpu_model() -> String {
    let text = fs::read_to_string("/proc/cpuinfo").unwrap_or_default();
    let raw = text
        .lines()
        .find(|l| l.starts_with("model name"))
        .and_then(|l| l.split_once(':'))
        .map(|(_, v)| v.trim().to_string())
        .unwrap_or_default();
    // como antes: sin (R)/(TM), sin «CPU» y sin la frecuencia
    let mut out = String::new();
    let mut skip = 0usize;
    for c in raw.chars() {
        match c {
            '(' => skip += 1,
            ')' if skip > 0 => skip -= 1,
            _ if skip == 0 => out.push(c),
            _ => {}
        }
    }
    let out = out.replace(" CPU", "");
    let out = out.split(" @").next().unwrap_or("").trim().to_string();
    out
}

/// Primera tarjeta de vídeo según lspci (misma elección que antes: VGA, 3D o Display).
fn gpu() -> String {
    let Ok(out) = Command::new("lspci").arg("-mm").output() else { return String::new() };
    let text = String::from_utf8_lossy(&out.stdout);
    for line in text.lines() {
        let fields: Vec<&str> = line.split('"').collect();
        let class = fields.get(1).copied().unwrap_or("");
        if class.starts_with("VGA") || class.starts_with("3D") || class.starts_with("Display") {
            return fields.get(5).unwrap_or(&"").replace(['[', ']'], "");
        }
    }
    String::new()
}

/// Versión instalada de quantum-shell, leída de la base de pacman (sin lanzar pacman).
fn shell_version() -> String {
    let Ok(dir) = fs::read_dir("/var/lib/pacman/local") else { return String::new() };
    for e in dir.flatten() {
        if !e.file_name().to_string_lossy().starts_with("quantum-shell-") {
            continue;
        }
        let Some(desc) = read_trim(e.path().join("desc")) else { continue };
        let field = |key: &str| {
            let mut lines = desc.lines().map(str::trim);
            lines.find(|l| *l == key).and_then(|_| lines.next()).map(str::to_string)
        };
        if field("%NAME%").as_deref() == Some("quantum-shell") {
            return field("%VERSION%").unwrap_or_default();
        }
    }
    String::new()
}

/// Nombre de la cuenta y su nombre completo (campo GECOS) para el uid de quien corre el daemon.
/// El nombre sale de /etc/passwd, no de $USER, que un servicio de systemd no siempre trae.
fn account() -> (String, String) {
    let uid = unsafe { libc::getuid() }.to_string();
    let text = fs::read_to_string("/etc/passwd").unwrap_or_default();
    text.lines()
        .map(|l| l.split(':').collect::<Vec<_>>())
        .find(|f| f.get(2) == Some(&uid.as_str()))
        .map(|f| (f[0].to_string(), f.get(4).map_or("", |g| g.split(',').next().unwrap_or("")).to_string()))
        .unwrap_or_default()
}

/// Lo que muestran «Acerca de» (Ajustes y la ventana del menú). Todos los valores son texto.
pub fn about() -> Value {
    let rel = os_release();
    let dmi = |f: &str| read_trim(format!("/sys/class/dmi/id/{f}")).unwrap_or_default();
    let (_, full) = account();
    let year = dmi("bios_date")
        .rsplit('/')
        .next()
        .filter(|y| y.len() == 4 && y.bytes().all(|b| b.is_ascii_digit()))
        .unwrap_or("")
        .to_string();
    let up = read_trim("/proc/uptime").and_then(|u| u.split(' ').next().map(str::to_string)).unwrap_or_default();
    let cores = std::thread::available_parallelism().map_or(0, |n| n.get());
    json!({
        "os": rel.get("PRETTY_NAME").cloned().unwrap_or_default(),
        "osver": format!("{}{}", rel.get("VERSION_ID").map_or("", String::as_str), rel.get("BUILD_ID").map_or("", String::as_str)),
        "kernel": read_trim("/proc/sys/kernel/osrelease").unwrap_or_default(),
        "host": read_trim("/proc/sys/kernel/hostname").unwrap_or_default(),
        "model": model(),
        "vendor": dmi("sys_vendor"),
        "year": year,
        "chassis": dmi("chassis_type"),
        "cpu": cpu_model(),
        "cores": cores.to_string(),
        "gpu": gpu(),
        "ver": shell_version(),
        "user": full,
        "session": std::env::var("XDG_SESSION_TYPE").unwrap_or_default(),
        "up": up,
    })
}

/// Batería (sysfs) y el modo de conservación de Ideapad, si existe. Todo como texto, como antes.
pub fn battery() -> Value {
    let first = |pattern: &str| -> Option<PathBuf> {
        let mut found: Vec<PathBuf> = glob_dir("/sys/class/power_supply", |n| n.starts_with(pattern));
        found.sort();
        found.into_iter().next()
    };
    let mut out = Map::new();
    let Some(bat) = first("BAT") else { return Value::Object(out) };
    let get = |a: &str, b: &str| read_trim(bat.join(a)).or_else(|| read_trim(bat.join(b))).unwrap_or_default();
    out.insert("cycles".into(), json!(read_trim(bat.join("cycle_count")).unwrap_or_default()));
    out.insert("full".into(), json!(get("energy_full", "charge_full")));
    out.insert("design".into(), json!(get("energy_full_design", "charge_full_design")));
    out.insert("unit".into(), json!(if bat.join("energy_full").exists() { "Wh" } else { "Ah" }));
    if let Some(cons) = glob_path("/sys/bus/platform/drivers/ideapad_acpi") {
        out.insert("conservation".into(), json!(read_trim(&cons).unwrap_or_default()));
        out.insert("conservationPath".into(), json!(cons.to_string_lossy()));
    }
    Value::Object(out)
}

/// Primer `conservation_mode` bajo los drivers de ideapad_acpi.
fn glob_path(driver: &str) -> Option<PathBuf> {
    let mut found: Vec<PathBuf> = fs::read_dir(driver)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path().join("conservation_mode"))
        .filter(|p| p.exists())
        .collect();
    found.sort();
    found.into_iter().next()
}

fn glob_dir(dir: &str, keep: impl Fn(&str) -> bool) -> Vec<PathBuf> {
    fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| keep(&e.file_name().to_string_lossy()))
        .map(|e| e.path())
        .collect()
}

/// Cuentas de persona (uid 1000–59999 con shell real): [{name, full, groups}].
pub fn users() -> Value {
    let passwd = fs::read_to_string("/etc/passwd").unwrap_or_default();
    let group = fs::read_to_string("/etc/group").unwrap_or_default();
    let mut list = Vec::new();
    for line in passwd.lines() {
        let f: Vec<&str> = line.split(':').collect();
        if f.len() < 7 {
            continue;
        }
        let uid: u32 = f[2].parse().unwrap_or(0);
        if !(1000..60000).contains(&uid) || f[6].ends_with("nologin") || f[6].ends_with("false") {
            continue;
        }
        let (name, gid) = (f[0], f[3]);
        let groups: Vec<&str> = group
            .lines()
            .filter_map(|g| {
                let p: Vec<&str> = g.split(':').collect();
                let members = p.get(3).copied().unwrap_or("");
                let in_group = p.get(2) == Some(&gid) || members.split(',').any(|m| m == name);
                (in_group && p.len() >= 3).then_some(p[0])
            })
            .collect();
        list.push(json!({ "name": name, "full": f[4].split(',').next().unwrap_or(""), "groups": groups }));
    }
    Value::Array(list)
}

/// Espacio del sistema de archivos de `/` (total y usado, como df).
fn root_space() -> Map<String, Value> {
    let mut m = Map::new();
    if let Some(s) = statvfs_of("/") {
        let frsize = s.f_frsize;
        m.insert("total".into(), json!(s.f_blocks * frsize));
        m.insert("used".into(), json!((s.f_blocks - s.f_bfree) * frsize));
    }
    m
}

fn statvfs_of(path: &str) -> Option<statvfs> {
    let c = CString::new(path).ok()?;
    let mut s: statvfs = unsafe { std::mem::zeroed() };
    (unsafe { libc::statvfs(c.as_ptr(), &mut s) } == 0).then_some(s)
}

/// Carpetas de usuario de ~/.config/user-dirs.dirs (o valores por defecto de XDG).
fn user_dir(key: &str, default: &str) -> PathBuf {
    let home = paths::home();
    let text = fs::read_to_string(paths::config_home().join("user-dirs.dirs")).unwrap_or_default();
    let found = text.lines().find_map(|l| {
        let (k, v) = l.split_once('=')?;
        (k.trim() == format!("XDG_{key}_DIR"))
            .then(|| v.trim().trim_matches('"').replace("$HOME", &home.to_string_lossy()))
    });
    found.map_or_else(|| home.join(default), PathBuf::from)
}

/// Tamaño en bytes de una carpeta (du -sxb, sin salir del sistema de archivos).
fn du(path: &Path) -> Option<u64> {
    let out = Command::new("du").arg("-sxb").arg(path).output().ok()?;
    String::from_utf8_lossy(&out.stdout).split_whitespace().next()?.parse().ok()
}

/// Reparto del almacenamiento: espacio total/usado de `/` y el tamaño de cada carpeta que exista.
pub fn storage() -> Value {
    let home = paths::home();
    let dirs: [(&str, PathBuf); 9] = [
        ("docs", user_dir("DOCUMENTS", "Documents")),
        ("downloads", user_dir("DOWNLOAD", "Downloads")),
        ("pictures", user_dir("PICTURES", "Pictures")),
        ("videos", user_dir("VIDEOS", "Videos")),
        ("music", user_dir("MUSIC", "Music")),
        ("cache", home.join(".cache")),
        ("trash", home.join(".local/share/Trash")),
        ("pkg", PathBuf::from("/var/cache/pacman/pkg")),
        ("apps", PathBuf::from("/usr")),
    ];
    let mut out = root_space();
    for (key, path) in dirs {
        if path.is_dir() {
            if let Some(n) = du(&path) {
                out.insert(key.into(), json!(n));
            }
        }
    }
    Value::Object(out)
}

/// Uso de inodos (como df --output=ipcent) de un punto de montaje, en %.
fn inodes_percent(mount: &str) -> Option<i64> {
    let s = statvfs_of(mount)?;
    if s.f_files == 0 {
        return None;
    }
    let used = s.f_files - s.f_ffree;
    // df redondea hacia arriba
    Some((used * 100).div_ceil(s.f_files) as i64)
}

/// Puntos de montaje de un árbol de lsblk (recursivo).
fn mounts_of(node: &Value, out: &mut Vec<String>) {
    for m in node.get("mountpoints").and_then(Value::as_array).into_iter().flatten().filter_map(Value::as_str) {
        out.push(m.to_string());
    }
    for k in node.get("children").and_then(Value::as_array).into_iter().flatten() {
        mounts_of(k, out);
    }
}

/// Discos y particiones: la salida de `lsblk -J` y el uso de inodos de cada montaje.
pub fn disks() -> Value {
    let out = Command::new("lsblk")
        .args([
            "-J",
            "-b",
            "-e",
            "1,7",
            "-o",
            "NAME,PATH,SIZE,MODEL,TRAN,ROTA,RM,LABEL,FSTYPE,MOUNTPOINTS,FSSIZE,FSUSED,FSAVAIL",
        ])
        .output();
    let lsblk: Value =
        out.ok().and_then(|o| serde_json::from_slice(&o.stdout).ok()).unwrap_or(json!({ "blockdevices": [] }));
    let mut mounts = Vec::new();
    for d in lsblk.get("blockdevices").and_then(Value::as_array).into_iter().flatten() {
        mounts_of(d, &mut mounts);
    }
    let mut inodes = Map::new();
    for m in mounts.iter().filter(|m| !m.is_empty()) {
        if let Some(p) = inodes_percent(m) {
            inodes.insert(m.clone(), json!(p));
        }
    }
    json!({ "lsblk": lsblk, "inodes": inodes })
}

/// Paquetes de iconos ya instalados (antes sh con `pacman -Q` por cada uno): están en la base de
/// pacman, o tienen index.theme en un directorio de iconos de usuario o del sistema. `packs` es
/// [{pkg, dir}]; devuelve los nombres de paquete instalados.
pub fn icon_packs(packs: &Value) -> Value {
    let data_home = std::env::var_os("XDG_DATA_HOME").map_or_else(|| paths::home().join(".local/share"), PathBuf::from);
    icon_packs_in(
        packs,
        Path::new("/var/lib/pacman/local"),
        &[data_home.join("icons"), PathBuf::from("/usr/share/icons")],
    )
}

fn icon_packs_in(packs: &Value, db: &Path, icon_dirs: &[PathBuf]) -> Value {
    let names: Vec<String> = fs::read_dir(db)
        .map(|d| d.flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect())
        .unwrap_or_default();
    let mut out = Vec::new();
    for p in packs.as_array().into_iter().flatten() {
        let (Some(pkg), Some(dir)) = (p["pkg"].as_str(), p["dir"].as_str()) else { continue };
        let in_db = names.iter().any(|n| is_installed_as(n, pkg));
        let on_disk = icon_dirs.iter().any(|d| d.join(dir).join("index.theme").exists());
        if in_db || on_disk {
            out.push(json!(pkg));
        }
    }
    Value::Array(out)
}

/// ¿La carpeta «paquete-versión-release» de la base de pacman es de este paquete? El nombre puede
/// tener guiones, así que el resto tras «paquete-» debe ser exactamente «versión-release».
fn is_installed_as(dir_name: &str, pkg: &str) -> bool {
    let Some(rest) = dir_name.strip_prefix(pkg).and_then(|r| r.strip_prefix('-')) else { return false };
    let mut parts = rest.split('-');
    matches!((parts.next(), parts.next(), parts.next()), (Some(v), Some(r), None) if !v.is_empty() && !r.is_empty())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pacman_dir_names_match_the_exact_package() {
        assert!(is_installed_as("papirus-icon-theme-20250101-1", "papirus-icon-theme"));
        assert!(!is_installed_as("papirus-icon-theme-x-2-1", "papirus-icon-theme"));
        assert!(!is_installed_as("papirus-icon-theme", "papirus-icon-theme"));
        assert!(!is_installed_as("papirus-icon-themes-1-1", "papirus-icon-theme"));
        assert!(is_installed_as("candy-icons-git-r12-1", "candy-icons-git"));
    }

    #[test]
    fn icon_packs_are_found_in_pacman_or_on_disk() {
        let root = std::env::temp_dir().join(format!("qu-icons-{}", std::process::id()));
        let db = root.join("db");
        let icons = root.join("icons");
        fs::create_dir_all(db.join("tela-icon-theme-1.0-1")).unwrap();
        fs::create_dir_all(icons.join("Fluent")).unwrap();
        fs::write(icons.join("Fluent/index.theme"), "").unwrap();
        let packs = json!([
            {"pkg": "tela-icon-theme", "dir": "Tela"},
            {"pkg": "fluent-icon-theme", "dir": "Fluent"},
            {"pkg": "colloid-icon-theme", "dir": "Colloid"}
        ]);
        assert_eq!(
            icon_packs_in(&packs, &db, std::slice::from_ref(&icons)),
            json!(["tela-icon-theme", "fluent-icon-theme"])
        );
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn cpu_name_is_cleaned() {
        // la función lee /proc/cpuinfo; solo se comprueba que no devuelve paréntesis
        assert!(!cpu_model().contains('('));
    }

    #[test]
    fn users_have_name_and_groups() {
        for u in users().as_array().into_iter().flatten() {
            assert!(u["name"].is_string());
            assert!(u["groups"].is_array());
        }
    }
}
