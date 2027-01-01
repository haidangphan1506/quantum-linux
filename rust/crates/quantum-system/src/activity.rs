//! Monitor de actividad (antes rust/src/activity.rs y apps/activitymonitor/collector.py): cada 2 s
//! publica CPU, memoria, red, disco, procesos y batería. Lo sirve quantumd (tema «activity») y
//! `quantum-helper activity` lo escribe en stdout para pruebas.
//!
//! Terminar procesos: `signal` solo toca los que siguen siendo los mismos (pid, hora de inicio y
//! nombre) y nunca el daemon ni quickshell.

use crate::proc::{cpu_times, meminfo, read, sys};
use crate::procs::{protected, scan_procs, sysconf, ProcSampler};
use quantum_core::Sink;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::time::{Duration, Instant};

const TICK: Duration = Duration::from_secs(2);
const KIND_TYPES: [(&str, &str); 3] = [("renderer", "Tab"), ("gpu-process", "GPU"), ("zygote", "Zygote")];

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

/// Un objetivo de `signal`: pid, hora de inicio y nombre tal como se mostraron.
pub struct Target {
    pub pid: i32,
    pub start: i64,
    pub name: String,
}

/// Envía SIGTERM (o SIGKILL) a los objetivos que siguen siendo el mismo proceso. Devuelve cuántos
/// recibieron la señal.
pub fn signal(targets: &[Target], kill: bool) -> usize {
    let now = scan_procs(&mut HashMap::new());
    let protected = protected(&now);
    let sig = if kill { libc::SIGKILL } else { libc::SIGTERM };
    targets
        .iter()
        .filter(|t| {
            let same = now.get(&t.pid).is_some_and(|p| p.start == t.start && p.name == t.name);
            same && !protected.contains(&t.pid)
        })
        .filter(|t| unsafe { libc::kill(t.pid, sig) } == 0)
        .count()
}

/// Publica una muestra cada 2 s hasta que el sink pida parar.
pub fn watch(sink: &mut dyn Sink) {
    let ncpu = sysconf(libc::_SC_NPROCESSORS_ONLN, 1);
    let mut sampler = ProcSampler::new();
    let mut prev_cpu: HashMap<String, [i64; 8]> = cpu_times().into_iter().collect();
    let mut prev_net = net_bytes();
    let mut prev_disk = disk_bytes();
    let mut prev_t = Instant::now();
    sampler.sample(); // primera lectura: referencia para CPU y E/S por proceso
    loop {
        if !sink.wait(TICK) {
            return;
        }
        let now_t = Instant::now();
        let dt = (now_t - prev_t).as_secs_f64().max(0.001);
        prev_t = now_t;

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

        let sample = sampler.sample();
        let mut plist = Vec::with_capacity(sample.entries.len());
        let mut nthreads = 0i64;
        for e in &sample.entries {
            let p = &e.proc;
            nthreads += p.threads;
            let kind = if p.app.is_empty() { String::new() } else { proc_kind(e.pid) };
            plist.push(json!({
                "pid": e.pid, "name": p.name, "user": p.user, "cpu": round1(e.cpu),
                "mem": p.mem, "threads": p.threads, "state": p.state,
                "rd": e.read as i64, "wr": e.write as i64, "rdTotal": p.rd, "wrTotal": p.wr,
                "app": p.app, "shell": sample.protected.contains(&e.pid), "kind": kind,
                "start": p.start,
            }));
        }
        let nproc = plist.len();

        let load: Vec<f64> =
            read(&sys("/proc/loadavg")).split_whitespace().take(3).filter_map(|x| x.parse().ok()).collect();
        let uptime =
            read(&sys("/proc/uptime")).split_whitespace().next().and_then(|x| x.parse::<f64>().ok()).unwrap_or(0.0);
        sink.publish(json!({
            "cpu": total.unwrap_or(json!({ "user": 0, "system": 0, "idle": 100 })),
            "cores": cores, "ncpu": ncpu, "mem": mem, "net": net, "disk": disk,
            "procs": plist, "nproc": nproc, "nthreads": nthreads,
            "load": load, "uptime": uptime, "battery": battery(),
        }));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;

    #[test]
    fn signals_only_the_same_process() {
        let mut child = Command::new("sleep").arg("30").spawn().unwrap();
        let pid = child.id() as i32;
        let real = scan_procs(&mut HashMap::new()).remove(&pid).unwrap();
        let wrong_start = Target { pid, start: real.start + 1, name: real.name.clone() };
        let wrong_name = Target { pid, start: real.start, name: "otro".into() };
        let daemon = Target { pid: std::process::id() as i32, start: 0, name: String::new() };
        assert_eq!(signal(&[wrong_start, wrong_name, daemon], true), 0);
        std::thread::sleep(Duration::from_millis(50));
        assert!(child.try_wait().unwrap().is_none());
        assert_eq!(signal(&[Target { pid, start: real.start, name: real.name }], true), 1);
        assert!(!child.wait().unwrap().success());
    }
}
