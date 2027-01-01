//! CPU, RAM y red para la barra y los paneles (antes en services/SysInfo.qml).

use crate::proc::{cpu_times, meminfo, read, sys};
use crate::procs::{sysconf, ProcSampler};
use crate::sensors::Sensors;
use quantum_core::Sink;
use serde_json::{json, Value};
use std::collections::{BTreeMap, VecDeque};
use std::path::PathBuf;
use std::time::{Duration, Instant};

const TICK: Duration = Duration::from_millis(1500);
const HISTORY: usize = 30;
/// Bucle, ifb de netprio y puentes/veth de contenedores y máquinas virtuales: repetirían tráfico.
const VIRTUAL: [&str; 7] = ["veth", "docker", "br-", "virbr", "ifb", "kiri", "kv"];

fn round(v: f64, unit: f64) -> f64 {
    (v * unit).round() / unit
}

#[derive(Default)]
struct History(VecDeque<f64>);

impl History {
    fn push(&mut self, v: f64) {
        if self.0.len() == HISTORY {
            self.0.pop_front();
        }
        self.0.push_back(v);
    }
}

/// Tamaño y uso de «/» como df: el uso no cuenta el espacio reservado al superusuario.
fn root_disk() -> Value {
    let Ok(path) = std::ffi::CString::new("/") else { return Value::Null };
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(path.as_ptr(), &mut st) } != 0 {
        return Value::Null;
    }
    let frsize = st.f_frsize as i64;
    let total = st.f_blocks as i64 * frsize;
    json!({ "total": total, "used": (st.f_blocks as i64 - st.f_bfree as i64) * frsize })
}

/// Bytes recibidos y enviados por las interfaces reales.
fn net_bytes(text: &str) -> (i64, i64) {
    let (mut rx, mut tx) = (0, 0);
    for line in text.lines().skip(2) {
        let Some((name, rest)) = line.split_once(':') else { continue };
        let name = name.trim();
        if name == "lo" || VIRTUAL.iter().any(|p| name.starts_with(p)) {
            continue;
        }
        let mut fields = rest.split_whitespace().map(|x| x.parse::<i64>().unwrap_or(0));
        rx += fields.next().unwrap_or(0);
        tx += fields.nth(7).unwrap_or(0);
    }
    (rx, tx)
}

struct Net {
    at: Instant,
    bytes: (i64, i64),
}

#[derive(Default)]
struct Sampler {
    cpu: Option<(i64, i64)>, // total, inactivo
    net: Option<Net>,
    cpu_history: History,
    ram_history: History,
    sensors: Option<Sensors>, // se busca una vez, al primer muestreo
}

impl Sampler {
    /// Lo que se mide entre dos lecturas (cpu, red) es null en la primera.
    fn sample(&mut self) -> Value {
        let times = cpu_times();
        let mut cpu = None;
        if let Some((_, v)) = times.iter().find(|(name, _)| name == "cpu") {
            let now = (v.iter().sum::<i64>(), v[3] + v[4]);
            if let Some(before) = self.cpu.replace(now).filter(|b| now.0 > b.0) {
                let used = 1.0 - (now.1 - before.1) as f64 / (now.0 - before.0) as f64;
                let used = round(used.clamp(0.0, 1.0), 1e4);
                self.cpu_history.push(used);
                cpu = Some(used);
            }
        }

        let mem = meminfo();
        let get = |k: &str| mem.get(k).copied().unwrap_or(0);
        let total = get("MemTotal");
        let used = total - get("MemAvailable");
        let ram = if total > 0 { round(used as f64 / total as f64, 1e4) } else { 0.0 };
        self.ram_history.push(ram);

        let now = Net { at: Instant::now(), bytes: net_bytes(&read(&sys("/proc/net/dev"))) };
        let net = self.net.as_ref().map(|before| {
            let secs = (now.at - before.at).as_secs_f64().max(0.001);
            // si una interfaz desaparece la suma baja: cuenta como 0
            let rate = |now: i64, before: i64| ((now - before).max(0) as f64 / secs).round() as i64;
            json!({"down": rate(now.bytes.0, before.bytes.0), "up": rate(now.bytes.1, before.bytes.1)})
        });
        self.net = Some(now);

        let sensors = self.sensors.get_or_insert_with(|| Sensors::discover(&PathBuf::from(sys("/sys"))));
        let mut out = json!({
            "cpu": cpu, "cores": times.iter().filter(|(name, _)| name != "cpu").count(), "cpuHistory": self.cpu_history.0,
            "ram": ram, "ramUsed": used, "ramTotal": total, "ramHistory": self.ram_history.0,
            "swapUsed": get("SwapTotal") - get("SwapFree"), "swapTotal": get("SwapTotal"),
            "net": net, "disk": root_disk(),
        });
        if let Value::Object(map) = &mut out {
            map.extend(sensors.read());
        }
        out
    }
}

/// Lo que enseña la barra.
pub fn watch(sink: &mut dyn Sink) {
    let mut sampler = Sampler::default();
    loop {
        sink.publish(sampler.sample());
        if !sink.wait(TICK) {
            return;
        }
    }
}

/// Media de «cpu MHz»; null si el procesador no la da (ARM).
fn mean_mhz(cpuinfo: &str) -> Option<i64> {
    let mhz: Vec<f64> = cpuinfo
        .lines()
        .filter(|l| l.starts_with("cpu MHz"))
        .filter_map(|l| l.split_once(':')?.1.trim().parse().ok())
        .collect();
    (!mhz.is_empty()).then(|| (mhz.iter().sum::<f64>() / mhz.len() as f64).round() as i64)
}

/// Lo que solo se ve con un panel abierto; aparte porque leer cpuinfo y /proc es lo más caro.
pub fn watch_detail(sink: &mut dyn Sink) {
    let mut procs = TopSampler::new();
    loop {
        let load = read(&sys("/proc/loadavg"));
        let uptime = read(&sys("/proc/uptime"));
        let (top, apps) = procs.sample(meminfo().get("MemTotal").copied().unwrap_or(0));
        sink.publish(json!({
            "uptime": uptime.split_whitespace().next().and_then(|x| x.parse::<f64>().ok()).unwrap_or(0.0) as i64,
            "load": load.split_whitespace().take(3).collect::<Vec<_>>(),
            "cpuMhz": mean_mhz(&read(&sys("/proc/cpuinfo"))),
            "procs": top, "apps": apps,
        }));
        if !sink.wait(TICK) {
            return;
        }
    }
}

/// Los 5 procesos que más CPU usan y los 5 nombres con más CPU (suma de sus procesos), como hacía top.
/// CPU en % del equipo entero y memoria en % de la RAM. Usa el mismo lector que el monitor de
/// actividad (procs::Sampler).
struct TopSampler {
    sampler: ProcSampler,
    ncpu: i64,
}

impl TopSampler {
    fn new() -> Self {
        let mut sampler = ProcSampler::new();
        sampler.sample(); // referencia para la CPU de la primera publicación
        Self { sampler, ncpu: sysconf(libc::_SC_NPROCESSORS_ONLN, 1) }
    }

    fn sample(&mut self, mem_total: i64) -> (Vec<Value>, Vec<Value>) {
        let sample = self.sampler.sample();
        let mut rows: Vec<(String, f64, f64)> = sample
            .entries
            .iter()
            .map(|e| {
                let cpu = (e.cpu / self.ncpu as f64).max(0.0);
                let mem = if mem_total > 0 { 100.0 * e.proc.mem as f64 / mem_total as f64 } else { 0.0 };
                (e.proc.name.clone(), cpu, mem)
            })
            .collect();

        rows.sort_by(|a, b| b.1.total_cmp(&a.1).then(b.2.total_cmp(&a.2)));
        let top: Vec<Value> =
            rows.iter().take(5).map(|(name, cpu, mem)| json!({ "name": name, "cpu": cpu, "mem": mem })).collect();

        let mut by_name: BTreeMap<&str, (f64, f64, i64)> = BTreeMap::new();
        for (name, cpu, mem) in &rows {
            let a = by_name.entry(name).or_insert((0.0, 0.0, 0));
            a.0 += cpu;
            a.1 += mem;
            a.2 += 1;
        }
        let mut apps: Vec<(&str, f64, f64, i64)> = by_name.into_iter().map(|(n, (c, m, k))| (n, c, m, k)).collect();
        apps.sort_by(|a, b| b.1.total_cmp(&a.1).then(b.2.total_cmp(&a.2)));
        let apps = apps
            .iter()
            .take(5)
            .map(|(name, cpu, mem, count)| json!({ "name": name, "cpu": cpu, "mem": mem, "count": count }))
            .collect();
        (top, apps)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn skips_virtual_interfaces() {
        let row = |name: &str, rx: i64, tx: i64| format!("{name}: {rx} 1 0 0 0 0 0 0 {tx} 1 0 0 0 0 0 0\n");
        let mut text = String::from("a|b\nc|d\n");
        for name in ["    lo", "veth1a", "docker0", "br-12", "virbr0", "ifb0", "kirikata", "kv0"] {
            text += &row(name, 1000, 1000);
        }
        text += &(row("enp5s0", 5, 7) + &row(" wlan0", 10, 20) + &row("bridge", 100, 200) + "roto\neth1: x\n");
        assert_eq!(net_bytes(&text), (115, 227));
        assert_eq!(net_bytes(""), (0, 0));
    }

    #[test]
    fn mhz_and_history() {
        assert_eq!(mean_mhz("cpu MHz\t\t: 1000.4\ncpu MHz : 2000\ncpu MHz: x\nflags: a\n"), Some(1500));
        assert_eq!(mean_mhz("processor: 0\n"), None);
        let mut h = History::default();
        (0..40).for_each(|i| h.push(f64::from(i)));
        assert_eq!((h.0.len(), h.0[0], h.0[29]), (30, 10.0, 39.0));
    }
}
