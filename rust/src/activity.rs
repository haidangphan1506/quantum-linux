//! Monitor de actividad (antes apps/activitymonitor/collector.py). Lee /proc y emite una línea JSON
//! por intervalo. Por stdin llegan órdenes:
//!   interval <s>        cambia el intervalo (0.5 – 10 s)
//!   term <pid,...>      SIGTERM a esos procesos
//!   kill <pid,...>      SIGKILL a esos procesos
//! Los procesos del propio shell (el collector y sus ancestros hasta quickshell) nunca se terminan.

use quantum_system::proc::{cpu_times, meminfo, read, sys};
use regex::Regex;
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::ffi::CStr;
use std::fs;
use std::io::{self, BufRead, Write};
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::LazyLock;
use std::thread;
use std::time::{Duration, Instant};

const APP_DIRS: [&str; 5] = [
    "/usr/share/applications",
    "/usr/local/share/applications",
    "~/.local/share/applications",
    "/var/lib/flatpak/exports/share/applications",
    "~/.local/share/flatpak/exports/share/applications",
];
const SHELL_NAMES: [&str; 2] = ["qs", "quickshell"];
const KIND_TYPES: [(&str, &str); 3] = [("renderer", "Tab"), ("gpu-process", "GPU"), ("zygote", "Zygote")];

static UNIT_RE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"/app-([^/]+)-\d+\.scope$").unwrap());

/// Estado de un proceso en un instante (campos de /proc/<pid>/stat, io y cgroup).
#[derive(Clone)]
struct Proc {
    name: String,
    user: String,
    ticks: i64,
    threads: i64,
    mem: i64,
    state: String,
    ppid: i32,
    exe: String,
    unit: Option<String>,
    rd: i64,
    wr: i64,
    app: String,
}

fn home(path: &str) -> String {
    match path.strip_prefix('~') {
        Some(rest) => format!("{}{}", quantum_core::paths::home().display(), rest),
        None => sys(path),
    }
}

fn sysconf(name: libc::c_int, fallback: i64) -> i64 {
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
fn load_apps() -> HashMap<String, String> {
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

/// Tipo de proceso de Chromium/Brave según su línea de comandos: pestaña, extensión, GPU, utilidad.
fn proc_kind(pid: i32) -> String {
    let Ok(raw) = fs::read(sys(&format!("/proc/{pid}/cmdline"))) else { return String::new() };
    // Chromium reescribe el título: los argumentos llegan separados por espacios, no por NUL
    let text = String::from_utf8_lossy(&raw).replace('\0', " ");
    let args: Vec<&str> = text.split_whitespace().collect();
    if args.contains(&"--extension-process") {
        return "Extension".into();
    }
    let Some(t) = args.iter().find_map(|a| a.strip_prefix("--type=")) else { return String::new() };
    if t == "utility" {
        let sub = args
            .iter()
            .find_map(|b| b.strip_prefix("--utility-sub-type="))
            .map(|s| s.split('.').next().unwrap_or("").to_string())
            .unwrap_or_default();
        return if sub.is_empty() { "Utility".into() } else { format!("Utility · {sub}") };
    }
    KIND_TYPES.iter().find(|(k, _)| *k == t).map_or(String::new(), |(_, v)| v.to_string())
}

/// Cada proceso hereda la app de sí mismo o, si no lo es, del ancestro más alto que lo sea.
fn assign_apps(procs: &mut BTreeMap<i32, Proc>, names: &HashMap<String, String>) {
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

/// Procesos del propio shell: el collector y sus ancestros hasta quickshell. No se pueden terminar.
fn shell_set(procs: &BTreeMap<i32, Proc>) -> HashSet<i32> {
    let me = std::process::id() as i32;
    let mut chain = vec![me];
    let mut cur = me;
    for _ in 0..64 {
        cur = procs.get(&cur).map_or(0, |p| p.ppid);
        match procs.get(&cur) {
            Some(p) if cur > 1 => {
                chain.push(cur);
                if SHELL_NAMES.contains(&p.name.as_str()) {
                    return chain.into_iter().collect();
                }
            }
            _ => return HashSet::from([me]),
        }
    }
    HashSet::from([me])
}

/// (rx bytes, tx bytes, rx paquetes, tx paquetes) sin la interfaz de bucle.
fn net_bytes() -> [i64; 4] {
    let mut t = [0i64; 4];
    for line in read(&sys("/proc/net/dev")).lines().skip(2) {
        let Some((name, rest)) = line.split_once(':') else { continue };
        if name.trim() == "lo" {
            continue;
        }
        let f: Vec<i64> = rest.split_whitespace().filter_map(|x| x.parse().ok()).collect();
        if f.len() < 10 {
            continue;
        }
        t[0] += f[0];
        t[2] += f[1];
        t[1] += f[8];
        t[3] += f[9];
    }
    t
}

/// (lectura bytes, escritura bytes, lecturas, escrituras) solo de discos enteros.
fn disk_bytes() -> [i64; 4] {
    let mut t = [0i64; 4];
    for line in read(&sys("/proc/diskstats")).lines() {
        let f: Vec<&str> = line.split_whitespace().collect();
        if f.len() < 10 {
            continue;
        }
        let name = f[2];
        if ["loop", "ram", "dm-", "zram"].iter().any(|p| name.starts_with(p)) {
            continue;
        }
        let nvme_like = name.starts_with("nvme") || name.starts_with("mmcblk");
        // particiones: sda1 (no nvme/mmcblk) o nvme0n1p1 / mmcblk0p1
        if name.ends_with(|c: char| c.is_ascii_digit()) && !nvme_like {
            continue;
        }
        if nvme_like && name.chars().rev().take(3).any(|c| c == 'p') {
            continue;
        }
        let num = |i: usize| f[i].parse::<i64>().unwrap_or(0);
        t[2] += num(3);
        t[0] += num(5) * 512;
        t[3] += num(7);
        t[1] += num(9) * 512;
    }
    t
}

fn scan_procs(cache: &mut HashMap<u32, String>) -> BTreeMap<i32, Proc> {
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

fn battery() -> Option<Value> {
    let entries = fs::read_dir(sys("/sys/class/power_supply")).ok()?;
    for entry in entries.flatten() {
        let dir = entry.path();
        if read(&dir.join("type").to_string_lossy()).trim() != "Battery" {
            continue;
        }
        let pct = read(&dir.join("capacity").to_string_lossy()).trim().parse::<i64>();
        if let Ok(pct) = pct {
            let status = read(&dir.join("status").to_string_lossy()).trim().to_string();
            return Some(json!({ "pct": pct, "status": status }));
        }
    }
    None
}

/// Aplica una orden de stdin (interval / term / kill).
fn command(line: &str, interval: &mut f64, protected: &HashSet<i32>) {
    let mut parts = line.split_whitespace();
    let (Some(cmd), arg) = (parts.next(), parts.next()) else { return };
    match (cmd, arg) {
        ("interval", Some(v)) => {
            if let Ok(v) = v.parse::<f64>() {
                *interval = v.clamp(0.5, 10.0);
            }
        }
        ("term" | "kill", Some(list)) => {
            let sig = if cmd == "term" { libc::SIGTERM } else { libc::SIGKILL };
            let me = std::process::id() as i32;
            for pid in list.split(',').filter_map(|p| p.parse::<i32>().ok()) {
                if pid > 1 && pid != me && !protected.contains(&pid) {
                    unsafe { libc::kill(pid, sig) };
                }
            }
        }
        _ => {}
    }
}

fn round1(x: f64) -> f64 {
    (x * 10.0).round() / 10.0
}

/// Porcentajes user/system/idle de una tanda de contadores de CPU.
fn cpu_row(d: &[i64; 8]) -> Value {
    let s = d.iter().sum::<i64>();
    let s = if s == 0 { 1.0 } else { s as f64 };
    let (user, sys, idle) = ((d[0] + d[1]) as f64, (d[2] + d[5] + d[6]) as f64, (d[3] + d[4]) as f64);
    json!({ "user": 100.0 * user / s, "system": 100.0 * sys / s, "idle": 100.0 * idle / s })
}

pub fn run() -> i32 {
    let (tx, rx) = mpsc::channel::<String>();
    thread::spawn(move || {
        for line in io::stdin().lock().lines() {
            match line {
                Ok(l) => {
                    if tx.send(l).is_err() {
                        break;
                    }
                }
                Err(_) => break,
            }
        }
    });

    let hz = sysconf(libc::_SC_CLK_TCK, 100) as f64;
    let ncpu = sysconf(libc::_SC_NPROCESSORS_ONLN, 1);
    let mut users = HashMap::new();
    let names = load_apps();
    let mut interval = 2.0f64;
    let mut prev_cpu: HashMap<String, [i64; 8]> = cpu_times().into_iter().collect();
    let mut prev_net = net_bytes();
    let mut prev_disk = disk_bytes();
    let mut prev_procs = scan_procs(&mut users);
    let mut protected: HashSet<i32> = HashSet::new();
    let mut t0 = Instant::now();
    let stdout = io::stdout();

    loop {
        match rx.recv_timeout(Duration::from_secs_f64(interval)) {
            Ok(line) => {
                command(&line, &mut interval, &protected);
                continue;
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return 0,
        }

        let now = Instant::now();
        let dt = (now - t0).as_secs_f64().max(0.001);
        t0 = now;

        let cur = cpu_times();
        let mut cores = Vec::new();
        let mut total = None;
        for (name, v) in &cur {
            let Some(p) = prev_cpu.get(name) else { continue };
            let mut d = [0i64; 8];
            for i in 0..8 {
                d[i] = v[i] - p[i];
            }
            let row = cpu_row(&d);
            if name == "cpu" {
                total = Some(row);
            } else {
                cores.push(row);
            }
        }
        prev_cpu = cur.into_iter().collect();

        let n = net_bytes();
        let per = |now: i64, before: i64| (now - before) as f64 / dt;
        let net = json!({
            "rx": per(n[0], prev_net[0]), "tx": per(n[1], prev_net[1]),
            "rp": per(n[2], prev_net[2]), "tp": per(n[3], prev_net[3]),
            "rxTotal": n[0], "txTotal": n[1],
        });
        prev_net = n;

        let dk = disk_bytes();
        let disk = json!({
            "read": per(dk[0], prev_disk[0]), "write": per(dk[1], prev_disk[1]),
            "rops": per(dk[2], prev_disk[2]), "wops": per(dk[3], prev_disk[3]),
            "readTotal": dk[0], "writeTotal": dk[1],
        });
        prev_disk = dk;

        let mi = meminfo();
        let get = |k: &str| mi.get(k).copied().unwrap_or(0);
        let mtotal = get("MemTotal");
        let avail = get("MemAvailable");
        let cached = (get("Cached") + get("SReclaimable") - get("Shmem")).max(0);
        let pressure = if mtotal != 0 { 100.0 * (mtotal - avail) as f64 / mtotal as f64 } else { 0.0 };
        let mem = json!({
            "total": mtotal, "used": mtotal - avail, "free": get("MemFree"), "cached": cached,
            "swapTotal": get("SwapTotal"), "swapUsed": get("SwapTotal") - get("SwapFree"),
            "buffers": get("Buffers"), "pressure": pressure,
        });

        let mut procs = scan_procs(&mut users);
        assign_apps(&mut procs, &names);
        protected = shell_set(&procs);
        let mut plist = Vec::with_capacity(procs.len());
        let mut nthreads = 0i64;
        for (pid, p) in &procs {
            let (mut cpu, mut rdr, mut wrr) = (0.0f64, 0.0f64, 0.0f64);
            if let Some(q) = prev_procs.get(pid) {
                cpu = 100.0 * (p.ticks - q.ticks) as f64 / hz / dt;
                rdr = (p.rd - q.rd) as f64 / dt;
                wrr = (p.wr - q.wr) as f64 / dt;
            }
            nthreads += p.threads;
            let kind = if p.app.is_empty() { String::new() } else { proc_kind(*pid) };
            plist.push(json!({
                "pid": pid, "name": p.name, "user": p.user, "cpu": round1(cpu),
                "mem": p.mem, "threads": p.threads, "state": p.state,
                "rd": rdr as i64, "wr": wrr as i64, "rdTotal": p.rd, "wrTotal": p.wr,
                "app": p.app, "shell": protected.contains(pid), "kind": kind,
            }));
        }
        let nproc = plist.len();
        prev_procs = procs;

        let load: Vec<f64> =
            read(&sys("/proc/loadavg")).split_whitespace().take(3).filter_map(|x| x.parse().ok()).collect();
        let uptime =
            read(&sys("/proc/uptime")).split_whitespace().next().and_then(|x| x.parse::<f64>().ok()).unwrap_or(0.0);
        let out = json!({
            "cpu": total.unwrap_or(json!({ "user": 0, "system": 0, "idle": 100 })),
            "cores": cores, "mem": mem, "net": net, "disk": disk,
            "procs": plist, "nproc": nproc, "nthreads": nthreads,
            "load": load, "ncpu": ncpu, "uptime": uptime, "battery": battery(),
        });
        let mut lock = stdout.lock();
        if writeln!(lock, "{out}").and_then(|_| lock.flush()).is_err() {
            return 0;
        }
    }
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
    fn protects_itself_and_its_shell() {
        let me = std::process::id() as i32;
        let base = 1_000_000_000;
        let mut procs = BTreeMap::from([
            (me, proc("quantum-helper", base)),
            (base, proc("sh", base + 1)),
            (base + 1, proc("qs", base + 2)),
            (base + 2, proc("Hyprland", 1)),
        ]);
        assert_eq!(shell_set(&procs), HashSet::from([me, base, base + 1]));
        // sin quickshell por encima solo se protege a sí mismo
        procs.remove(&(base + 1));
        assert_eq!(shell_set(&procs), HashSet::from([me]));
    }

    #[test]
    fn term_skips_protected_and_garbage() {
        let mut child = std::process::Command::new("sleep").arg("30").spawn().unwrap();
        let pid = child.id() as i32;
        let mut interval = 2.0;
        let term = format!("term x,-1,0,1,{pid},");
        command(&term, &mut interval, &HashSet::from([pid]));
        thread::sleep(Duration::from_millis(50));
        assert!(child.try_wait().unwrap().is_none());
        command(&term, &mut interval, &HashSet::new());
        assert!(!child.wait().unwrap().success());
        for (line, want) in
            [("interval 0", 0.5), ("interval 99", 10.0), ("interval x", 10.0), ("", 10.0), ("otra", 10.0)]
        {
            command(line, &mut interval, &HashSet::new());
            assert_eq!(interval, want, "{line}");
        }
    }
}
