//! Procesos de /proc y apps instaladas (.desktop). Lo usan el monitor de actividad
//! (quantum-helper activity) y el panel de sistema (quantumd, topic sysinfo-detail).

use crate::proc::{read, sys};
use regex::Regex;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::ffi::CStr;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;
use std::sync::LazyLock;
use std::time::Instant;

const APP_DIRS: [&str; 5] = [
    "/usr/share/applications",
    "/usr/local/share/applications",
    "~/.local/share/applications",
    "/var/lib/flatpak/exports/share/applications",
    "~/.local/share/flatpak/exports/share/applications",
];

const SHELL_NAMES: [&str; 2] = ["qs", "quickshell"];

static UNIT_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"/app-([^/]+)-\d+\.scope$").unwrap());

/// Estado de un proceso en un instante (campos de /proc/<pid>/stat, io y cgroup).
#[derive(Clone)]
pub struct Proc {
    pub name: String,
    pub user: String,
    pub ticks: i64,
    pub threads: i64,
    pub mem: i64,
    /// Hora de inicio (ticks desde el arranque): con el pid y el nombre identifica el proceso.
    pub start: i64,
    pub state: String,
    pub ppid: i32,
    pub exe: String,
    pub unit: Option<String>,
    pub rd: i64,
    pub wr: i64,
    pub app: String,
}

fn home(path: &str) -> String {
    match path.strip_prefix('~') {
        Some(rest) => format!("{}{}", quantum_core::paths::home().display(), rest),
        None => sys(path),
    }
}

pub fn sysconf(name: libc::c_int, fallback: i64) -> i64 {
    let v = unsafe { libc::sysconf(name) };
    if v > 0 {
        v
    } else {
        fallback
    }
}

/// Nombre de usuario de un uid (con caché); si no existe, el propio número.
fn user_of(uid: u32, cache: &mut HashMap<u32, String>) -> String {
    cache
        .entry(uid)
        .or_insert_with(|| unsafe {
            let pw = libc::getpwuid(uid);
            if pw.is_null() {
                uid.to_string()
            } else {
                CStr::from_ptr((*pw).pw_name).to_string_lossy().into_owned()
            }
        })
        .clone()
}

/// Binario (o id de flatpak) que lanza una línea Exec= de un .desktop.
fn exec_key(value: &str) -> Option<String> {
    let toks: Vec<&str> = value.split_whitespace().map(|t| t.trim_matches(|c| c == '"' || c == '\'')).collect();
    let base = |t: &str| t.rsplit('/').next().unwrap_or("").to_lowercase();
    if let Some(first) = toks.first() {
        if base(first) == "flatpak" {
            return toks.iter().rfind(|t| t.matches('.').count() >= 2 && !t.starts_with('-')).map(|t| t.to_lowercase());
        }
    }
    toks.iter().find(|t| **t != "env" && !t.contains('=') && !t.starts_with('%')).map(|t| base(t))
}

/// Clave (binario, clase de ventana o id) -> nombre visible, según los .desktop instalados.
pub fn load_apps() -> HashMap<String, String> {
    let mut names: HashMap<String, String> = HashMap::new();
    let mut put = |key: String, name: &String| {
        names.entry(key).or_insert_with(|| name.clone());
    };
    for dir in APP_DIRS {
        let Ok(entries) = fs::read_dir(home(dir)) else { continue };
        let mut files: Vec<String> = entries.filter_map(|e| e.ok()?.file_name().into_string().ok()).collect();
        files.sort();
        for fname in files {
            let Some(stem) = fname.strip_suffix(".desktop") else { continue };
            let text = read(&PathBuf::from(home(dir)).join(&fname).to_string_lossy());
            let (mut name, mut wm, mut exe): (Option<String>, Option<String>, Option<String>) = (None, None, None);
            let mut hidden = false;
            let mut in_entry = false;
            for line in text.lines() {
                if line.starts_with('[') {
                    in_entry = line.trim() == "[Desktop Entry]";
                    continue;
                }
                if !in_entry {
                    continue;
                }
                let Some((k, v)) = line.split_once('=') else { continue };
                match k {
                    "Name" if name.is_none() => name = Some(v.trim().to_string()),
                    "Exec" if exe.is_none() => exe = exec_key(v),
                    "StartupWMClass" => wm = Some(v.trim().to_lowercase()),
                    "Hidden" if v.trim() == "true" => hidden = true,
                    _ => {}
                }
            }
            let Some(name) = name.filter(|n| !n.is_empty()) else { continue };
            if hidden {
                continue;
            }
            put(stem.to_lowercase(), &name);
            if let Some(wm) = wm {
                put(wm, &name);
            }
            if let Some(exe) = exe {
                put(exe, &name);
            }
        }
    }
    names
}

/// Id de app lanzada como unidad systemd (app-<nombre>-<pid>.scope: GNOME, flatpak, KDE).
fn unit_app(pid: i32) -> Option<String> {
    for line in read(&sys(&format!("/proc/{pid}/cgroup"))).lines() {
        if let Some(m) = UNIT_RE.captures(line) {
            let mut s = m[1].to_string();
            for pre in ["flatpak-", "gnome-", "KDE-"] {
                if let Some(rest) = s.strip_prefix(pre) {
                    s = rest.to_string();
                    break;
                }
            }
            return Some(s.to_lowercase());
        }
    }
    None
}

/// Nombre de app si el propio proceso lo es (unidad systemd, binario o nombre).
fn own_app(p: &Proc, names: &HashMap<String, String>) -> Option<String> {
    if let Some(unit) = &p.unit {
        return Some(names.get(unit).cloned().unwrap_or_else(|| unit.clone()));
    }
    [p.exe.as_str(), p.name.to_lowercase().as_str()]
        .into_iter()
        .find(|k| !k.is_empty() && names.contains_key(*k))
        .map(|k| names[k].clone())
}

/// Cada proceso hereda la app de sí mismo o, si no lo es, del ancestro más alto que lo sea.
pub fn assign_apps(procs: &mut BTreeMap<i32, Proc>, names: &HashMap<String, String>) {
    let own: HashMap<i32, Option<String>> = procs.iter().map(|(pid, p)| (*pid, own_app(p, names))).collect();
    let ppid: HashMap<i32, i32> = procs.iter().map(|(pid, p)| (*pid, p.ppid)).collect();
    for (pid, p) in procs.iter_mut() {
        let mut app = own[pid].clone();
        if app.is_none() {
            let mut cur = p.ppid;
            for _ in 0..64 {
                if !ppid.contains_key(&cur) || cur <= 1 {
                    break;
                }
                if let Some(a) = &own[&cur] {
                    app = Some(a.clone());
                }
                cur = ppid[&cur];
            }
        }
        p.app = app.unwrap_or_default();
    }
}

/// Procesos que nunca se terminan: el propio daemon y los de quickshell (qs).
pub fn protected(procs: &BTreeMap<i32, Proc>) -> HashSet<i32> {
    let mut set: HashSet<i32> =
        procs.iter().filter(|(_, p)| SHELL_NAMES.contains(&p.name.as_str())).map(|(pid, _)| *pid).collect();
    set.insert(std::process::id() as i32);
    set
}

/// Un proceso en una lectura, con lo calculado entre dos lecturas.
pub struct Entry {
    pub pid: i32,
    pub proc: Proc,
    /// % de un núcleo, como lo da /proc (100 = un núcleo lleno).
    pub cpu: f64,
    /// bytes por segundo leídos y escritos desde la lectura anterior.
    pub read: f64,
    pub write: f64,
}

pub struct Sample {
    pub entries: Vec<Entry>,
    pub protected: HashSet<i32>,
}

/// Lee /proc y recuerda la lectura anterior para dar CPU y E/S por proceso. Lo usan el monitor de
/// actividad y el panel de sistema: un solo código para los dos.
pub struct ProcSampler {
    hz: f64,
    users: HashMap<u32, String>,
    names: HashMap<String, String>,
    prev: Option<(Instant, BTreeMap<i32, Proc>)>,
}

impl Default for ProcSampler {
    fn default() -> Self {
        Self::new()
    }
}

impl ProcSampler {
    pub fn new() -> Self {
        Self { hz: sysconf(libc::_SC_CLK_TCK, 100) as f64, users: HashMap::new(), names: load_apps(), prev: None }
    }

    /// La primera lectura no tiene CPU ni E/S (cero).
    pub fn sample(&mut self) -> Sample {
        let now = Instant::now();
        let mut procs = scan_procs(&mut self.users);
        assign_apps(&mut procs, &self.names);
        let protected = protected(&procs);
        let entries = procs
            .iter()
            .map(|(pid, p)| {
                let (mut cpu, mut read, mut write) = (0.0, 0.0, 0.0);
                if let Some((at, before)) = &self.prev {
                    if let Some(q) = before.get(pid) {
                        let dt = (now - *at).as_secs_f64().max(0.001);
                        cpu = 100.0 * (p.ticks - q.ticks) as f64 / self.hz / dt;
                        read = (p.rd - q.rd) as f64 / dt;
                        write = (p.wr - q.wr) as f64 / dt;
                    }
                }
                Entry { pid: *pid, proc: p.clone(), cpu, read, write }
            })
            .collect();
        self.prev = Some((now, procs));
        Sample { entries, protected }
    }
}

pub fn scan_procs(cache: &mut HashMap<u32, String>) -> BTreeMap<i32, Proc> {
    let mut procs = BTreeMap::new();
    let Ok(entries) = fs::read_dir(sys("/proc")) else { return procs };
    for entry in entries.flatten() {
        let Ok(pid) = entry.file_name().to_string_lossy().parse::<i32>() else { continue };
        let base = sys(&format!("/proc/{pid}"));
        let stat = read(&format!("{base}/stat"));
        let Some(rp) = stat.rfind(')') else { continue };
        let Some(lp) = stat.find('(') else { continue };
        // un proceso que termina puede dejar la línea a medias
        let (Some(name), Some(rest)) = (stat.get(lp + 1..rp), stat.get(rp + 2..)) else { continue };
        let name = name.to_string();
        let f: Vec<&str> = rest.split_whitespace().collect();
        if f.len() < 22 {
            continue;
        }
        let num = |i: usize| f[i].parse::<i64>().unwrap_or(0);
        let Ok(meta) = fs::metadata(&base) else { continue };
        let exe = fs::read_link(format!("{base}/exe"))
            .map(|p| {
                let s = p.to_string_lossy().into_owned();
                s.rsplit('/').next().unwrap_or("").split(" (deleted)").next().unwrap_or("").to_lowercase()
            })
            .unwrap_or_default();
        let mut io: HashMap<String, i64> = HashMap::new();
        for line in read(&format!("{base}/io")).lines() {
            if let Some((k, v)) = line.split_once(':') {
                io.insert(k.to_string(), v.trim().parse().unwrap_or(0));
            }
        }
        procs.insert(
            pid,
            Proc {
                name,
                user: user_of(meta.uid(), cache),
                ticks: num(11) + num(12),
                start: num(19),
                threads: num(17),
                mem: num(21) * sysconf(libc::_SC_PAGESIZE, 4096),
                state: f[0].to_string(),
                ppid: num(1) as i32,
                exe,
                unit: unit_app(pid),
                rd: io.get("read_bytes").copied().unwrap_or(0),
                wr: io.get("write_bytes").copied().unwrap_or(0),
                app: String::new(),
            },
        );
    }
    procs
}

#[cfg(test)]
mod tests {
    use super::*;

    fn proc(name: &str, ppid: i32) -> Proc {
        Proc {
            name: name.into(),
            user: String::new(),
            ticks: 0,
            threads: 1,
            mem: 0,
            start: 0,
            state: "S".into(),
            ppid,
            exe: String::new(),
            unit: None,
            rd: 0,
            wr: 0,
            app: String::new(),
        }
    }

    #[test]
    fn protects_daemon_and_quickshell_only() {
        let me = std::process::id() as i32;
        let base = 1_000_000_000;
        let procs = BTreeMap::from([
            (me, proc("quantumd", base)),
            (base, proc("sh", base + 1)),
            (base + 1, proc("qs", base + 2)),
            (base + 2, proc("quickshell", 1)),
            (base + 3, proc("Hyprland", 1)),
        ]);
        // qs y quickshell, y el propio proceso; el sh de un script no es del shell en sí
        assert_eq!(protected(&procs), HashSet::from([me, base + 1, base + 2]));
    }
}
