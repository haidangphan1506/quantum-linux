//! Pruebas de comportamiento de quantum-helper sobre datos inventados (tests/fixtures y un /proc
//! falso). Las cifras esperadas salieron de los scripts de Python que sustituye, antes de borrarlos
//! (P0-6), sobre los mismos datos. Ninguna prueba usa la red: la caché de límites es reciente y no
//! hay credenciales.

use serde_json::Value;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::symlink;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const HELPER: &str = env!("CARGO_BIN_EXE_quantum-helper");

struct Dir(PathBuf);

impl Dir {
    fn new(name: &str) -> Self {
        let dir = std::env::temp_dir().join(format!("quantum-parity-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        Dir(dir)
    }

    fn write(&self, path: &str, text: &str) {
        let path = self.0.join(path);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    }
}

impl Drop for Dir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64
}

/// Inicio de la semana de uso como lo calcula quantum-claude: el último miércoles a las 04:00
/// hora local (la de la pareja de tests: los dos leen la misma zona horaria del proceso).
fn week_start(now: i64) -> i64 {
    let local = |ts: i64| -> libc::tm {
        let mut tm: libc::tm = unsafe { std::mem::zeroed() };
        let t = ts as libc::time_t;
        unsafe { libc::localtime_r(&t, &mut tm) };
        tm
    };
    let at_4 = |mut tm: libc::tm, days_back: i32| -> i64 {
        tm.tm_mday -= days_back;
        tm.tm_hour = 4;
        tm.tm_min = 0;
        tm.tm_sec = 0;
        tm.tm_isdst = -1;
        unsafe { libc::mktime(&mut tm) as i64 }
    };
    // día de reinicio de hoy; si aún no son las 04:00 se cuenta desde ayer
    let mut day4 = at_4(local(now), 0);
    if day4 > now {
        day4 -= 86_400;
    }
    // tm_wday: domingo = 0; lunes = 0 en la cuenta de quantum-claude
    let weekday = (local(day4).tm_wday + 6) % 7;
    at_4(local(day4), (weekday - 2).rem_euclid(7))
}

/// `{{-60}}` → fecha ISO de hace 60 s; `{{=-60}}` → lo mismo en segundos;
/// `{{W-3600}}` → una hora antes del inicio de la semana de uso (fecha ISO).
fn fill(text: &str, now: i64) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some((before, after)) = rest.split_once("{{") {
        let (token, tail) = after.split_once("}}").unwrap();
        out.push_str(before);
        if let Some(n) = token.strip_prefix('W') {
            out.push_str(&iso(week_start(now) + n.parse::<i64>().unwrap()));
        } else {
            match token.strip_prefix('=') {
                Some(n) => out.push_str(&(now + n.parse::<i64>().unwrap()).to_string()),
                None => out.push_str(&iso(now + token.parse::<i64>().unwrap())),
            }
        }
        rest = tail;
    }
    out + rest
}

fn iso(ts: i64) -> String {
    // días civiles (Howard Hinnant), para no depender de chrono aquí
    let (days, secs) = (ts.div_euclid(86400) + 719_468, ts.rem_euclid(86400));
    let era = days.div_euclid(146_097);
    let doe = days.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    let day = doy - (153 * mp + 2) / 5 + 1;
    format!("{year}-{month:02}-{day:02}T{:02}:{:02}:{:02}.000Z", secs / 3600, secs / 60 % 60, secs % 60)
}

fn copy_filled(from: &Path, to: &Path, now: i64) {
    fs::create_dir_all(to).unwrap();
    for e in fs::read_dir(from).unwrap().flatten() {
        let dest = to.join(e.file_name());
        if e.path().is_dir() {
            copy_filled(&e.path(), &dest, now);
        } else {
            fs::write(dest, fill(&fs::read_to_string(e.path()).unwrap(), now)).unwrap();
        }
    }
}

fn claude_home(name: &str) -> Dir {
    let dir = Dir::new(name);
    let fixtures = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/claude");
    let now = now();
    let projects = dir.0.join(".claude/projects");
    copy_filled(&fixtures.join("projects"), &projects, now);
    copy_filled(&fixtures.join("state"), &dir.0.join(".local/state/quantum/claude"), now);
    // la antigüedad del archivo decide si la sesión está viva y si espera permiso
    let age = |path: &str, secs: u64| {
        let file = fs::File::options().append(true).open(projects.join(path)).unwrap();
        file.set_modified(SystemTime::now() - Duration::from_secs(secs)).unwrap();
    };
    age("-home-demo-shop/s-live.jsonl", 40);
    age("-home-demo-shop/s-live/subagents/agent-a.jsonl", 8900);
    age("-home-demo-shop/s-live/subagents/agent-lost.jsonl", 8000);
    age("-home-demo-old/s-old.jsonl", 190_000);
    age("-home-demo-old/s-nocwd.jsonl", 299_990);
    dir
}

fn run(home: &Path, program: &str, args: &[&str]) -> Value {
    let out = Command::new(program)
        .args(args)
        .env("HOME", home)
        .env_remove("CLAUDE_CONFIG_DIR")
        .env_remove("XDG_STATE_HOME")
        .output()
        .unwrap();
    assert!(out.status.success(), "{program} {args:?}: {}", String::from_utf8_lossy(&out.stderr));
    serde_json::from_slice(&out.stdout).unwrap()
}

/// Cifras de los datos de prueba (las mismas que dio Python antes de borrarlo, P0-6).
#[test]
fn claude_usage() {
    let home = claude_home("usage");
    let state = home.0.join(".local/state/quantum/claude");
    let first = run(&home.0, HELPER, &["claude-usage"]);
    assert_eq!((&first["week"]["tokens"], &first["week"]["msgs"]), (&1586.into(), &12.into()));
    assert_eq!(first["week"]["models"].as_array().unwrap().len(), 4);
    assert_eq!(first["limits"]["seven_day"]["used"], 60);
    assert_eq!(first["limits"]["five_hour"]["used"], 27);
    // sin caché y con una rota: mismos totales, la caché solo acelera
    fs::remove_file(state.join("log-usage.cache")).unwrap();
    assert_eq!(run(&home.0, HELPER, &["claude-usage"])["week"]["tokens"], 1586);
    fs::write(state.join("log-usage.cache"), "{\"a\":").unwrap();
    assert_eq!(run(&home.0, HELPER, &["claude-usage"])["week"]["tokens"], 1586);
}

#[test]
fn agenthq() {
    let home = claude_home("agenthq");
    let rust = run(&home.0, HELPER, &["agenthq"]);
    let shop = &rust["projects"][0];
    assert_eq!((&shop["state"], &shop["name"]), (&"waiting".into(), &"shop".into()));
    let counts = &shop["counts"];
    assert_eq!(
        (&counts["pending"], &counts["running"], &counts["blocked"], &counts["done"], &counts["failed"]),
        (&1.into(), &2.into(), &3.into(), &6.into(), &1.into())
    );
    assert_eq!(
        (&rust["projects"][1]["state"], &rust["projects"][1]["counts"]["stopped"]),
        (&"offline".into(), &1.into())
    );
}

/// Archivos rotos o ausentes: respuesta vacía, nunca un fallo.
#[test]
fn claude_without_data_or_broken() {
    let home = Dir::new("broken");
    let state = |h: &Dir| h.write(".local/state/quantum/claude/api-usage.cache", &fill("{\"tried\":{{=0}}}", now()));
    state(&home);
    assert_eq!(run(&home.0, HELPER, &["claude-usage"])["week"]["tokens"], 0);
    assert_eq!(run(&home.0, HELPER, &["agenthq"])["projects"], Value::Array(vec![]));
    let odd = "\u{0}\n[\"usage\"]\n{\"type\":\"assistant\",\"message\":\"usage\"}\n{\"type\":5,\"timestamp\":\"ayer\"}\n\
        {\"type\":\"assistant\",\"timestamp\":\"2026-13-99T99:99:99Z\",\"message\":{\"id\":1,\"usage\":{\"input_tokens\":-1},\"content\":[1,{\"type\":\"tool_use\"}]}}\n\
        {\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"tool_result\"}]}}\n{\"usage\": sin acabar";
    home.write(".claude/projects/p/a.jsonl", odd);
    home.write(".claude/projects/p/a/subagents/b.jsonl", odd);
    home.write(".claude/projects/p/a/subagents/b.meta.json", "[]");
    home.write(".claude/projects/suelto.jsonl", odd);
    home.write(".claude/sessions/1.json", "");
    home.write(".local/state/quantum/claude/x.json", "[]");
    assert_eq!(run(&home.0, HELPER, &["claude-usage"])["week"]["tokens"], 0);
    run(&home.0, HELPER, &["agenthq"]);
}

/// Contadores en dos momentos: `k` = 0 y 1.
fn fake_proc(root: &Dir, k: u64) {
    let cpu = |n: &str, b: u64| format!("{n} {} 5 {} {} 7 1 2 0 0 0\n", b + 30 * k, b / 2 + 10 * k, b * 9 + 60 * k);
    root.write("proc/stat", &format!("{}{}{}intr 1\n", cpu("cpu ", 1000), cpu("cpu0", 600), cpu("cpu1", 400)));
    root.write("proc/meminfo", "MemTotal: 16000000 kB\nMemFree: 2000000 kB\nMemAvailable: 9000000 kB\nBuffers: 1000 kB\nCached: 5000000 kB\nShmem: 300000 kB\nSReclaimable: 200000 kB\nSwapTotal: 4000000 kB\nSwapFree: 3500000 kB\n");
    let net = |b: u64| {
        format!(
            "{} {} 0 0 0 0 0 0 {} {} 0 0 0 0 0 0",
            b + 90_000 * k,
            b / 10 + 90 * k,
            b * 2 + 30_000 * k,
            b / 5 + 30 * k
        )
    };
    root.write("proc/net/dev", &format!("a|b\nc|d\n    lo: {}\n  eth0: {}\nwlan0: {}\n", net(999), net(5000), net(70)));
    let disk = |n: &str, b: u64| {
        format!("   8 0 {n} {} 0 {} 0 {} 0 {} 0 0 0 0\n", b + 40 * k, b * 8 + 4000 * k, b + 20 * k, b * 4 + 2000 * k)
    };
    let disks: String =
        ["sda", "sda1", "nvme0n1", "nvme0n1p2", "loop0", "dm-0", "zram0"].map(|n| disk(n, 100)).concat();
    root.write("proc/diskstats", &disks);
    root.write("proc/loadavg", "0.50 1.25 2.00 1/300 999\n");
    root.write("proc/uptime", "12345.67 99999.00\n");
    root.write("sys/class/power_supply/AC/type", "Mains\n");
    root.write("sys/class/power_supply/BAT0/type", "Battery\n");
    root.write("sys/class/power_supply/BAT0/capacity", "83\n");
    root.write("sys/class/power_supply/BAT0/status", "Discharging\n");

    let procs = [
        (1, "systemd", 0, "", "0::/init.scope"),
        (100, "brave", 1, "/opt/brave/brave", "0::/user.slice/session.scope"),
        (101, "brave", 100, "--type=renderer --lang=vi", "0::/x"),
        (102, "brave", 100, "--type=renderer\0--extension-process", "0::/x"),
        (103, "brave", 100, "--type=utility --utility-sub-type=network.mojom.NetworkService", "0::/x"),
        (104, "Web (x) y", 101, "--type=gpu-process", "0::/x"),
        (200, "calc", 1, "calc", "0::/user.slice/app-gnome-org.demo.Calc-200.scope"),
        (201, "worker", 200, "worker", "0::/y"),
        (300, "kworker/0:1", 2, "", ""),
    ];
    for (pid, name, ppid, cmd, cgroup) in procs {
        let ticks = 100 + pid * k / 10;
        root.write(
            &format!("proc/{pid}/stat"),
            &format!("{pid} ({name}) S {ppid} 1 1 0 -1 4 1 1 1 1 {ticks} 50 0 0 20 0 3 0 99 1000 {} 0\n", pid * 7),
        );
        root.write(&format!("proc/{pid}/cmdline"), cmd);
        root.write(&format!("proc/{pid}/cgroup"), &format!("{cgroup}\n"));
        root.write(
            &format!("proc/{pid}/io"),
            &format!("rchar: 1\nread_bytes: {}\nwrite_bytes: {}\n", 5000 + 900_000 * k, pid * 10),
        );
    }
    let _ = symlink("/opt/brave/Brave (deleted)", root.0.join("proc/100/exe"));
    root.write("usr/share/applications/brave-browser.desktop", "[Desktop Entry]\nName=Brave\nExec=env A=1 /usr/bin/brave %U\nStartupWMClass=Brave-browser\n[Desktop Action new]\nName=Otra\n");
    root.write(
        "usr/share/applications/org.demo.Calc.desktop",
        "[Desktop Entry]\nName=Calculadora\nExec=flatpak run --branch=stable org.demo.Calc\n",
    );
    root.write("usr/share/applications/oculta.desktop", "[Desktop Entry]\nName=Oculta\nExec=worker\nHidden=true\n");
}

fn activity(root: &Dir, program: &str, args: &[&str]) -> Child {
    Command::new(program)
        .args(args)
        .env("QUANTUM_ROOT", &root.0)
        .env("HOME", root.0.join("home"))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap()
}

/// Pide una muestra ya y termina el proceso.
fn sample(mut child: Child) -> Value {
    let mut stdin = child.stdin.take().unwrap();
    stdin.write_all(b"interval 0.5\n").unwrap();
    let mut line = String::new();
    BufReader::new(child.stdout.take().unwrap()).read_line(&mut line).unwrap();
    drop(stdin);
    let _ = child.kill();
    let _ = child.wait();
    serde_json::from_str(&line).unwrap_or_else(|e| panic!("{e}: {line:?}"))
}

#[test]
fn activity_monitor() {
    let root = Dir::new("activity");
    fake_proc(&root, 0);
    let rust = activity(&root, HELPER, &["activity"]);
    std::thread::sleep(Duration::from_millis(1000)); // la primera lectura ya tomó los contadores iniciales
    fake_proc(&root, 1);
    let mut rust = sample(rust);
    rust["procs"].as_array_mut().unwrap().sort_by_key(|p| p["pid"].as_i64());
    let by_pid = |pid: i64| rust["procs"].as_array().unwrap().iter().find(|p| p["pid"] == pid).unwrap();
    assert_eq!((&by_pid(103)["app"], &by_pid(103)["kind"]), (&"Brave".into(), &"Utility · network".into()));
    assert_eq!(by_pid(201)["app"], "Calculadora");
    assert_eq!(rust["battery"]["pct"], 83);
    assert_eq!(rust["disk"]["readTotal"], 2 * (800 + 4000) * 512); // solo sda y nvme0n1
    assert!(rust["net"]["rx"].as_f64() > Some(0.0) && by_pid(101)["rd"].as_i64() > Some(0));
}

#[test]
fn activity_with_broken_proc() {
    let root = Dir::new("activity-broken");
    root.write("proc/10/stat", "10 (x)");
    root.write("proc/11/stat", "11 )x( S 1");
    root.write("proc/12/stat", "");
    root.write("proc/13/stat", "13 (é) S 1 2");
    root.write("proc/diskstats", "8 0 nvmeñé 1 2 3 4 5 6 7\nx\n");
    root.write("proc/net/dev", "a\nb\neth0 1\neth0: 1 x\n");
    root.write("proc/meminfo", "MemTotal\nMemFree: kB\n");
    root.write("proc/stat", "cpu 1 2\ncpu0 a b\n");
    let v = sample(activity(&root, HELPER, &["activity"]));
    assert_eq!((&v["nproc"], &v["battery"]), (&0.into(), &Value::Null));
}

#[test]
fn sysinfo() {
    let root = Dir::new("sysinfo");
    fake_proc(&root, 0);
    root.write("proc/cpuinfo", "cpu MHz : 3000.0\ncpu MHz : 1000.0\n");
    let mut child = activity(&root, HELPER, &["sysinfo"]);
    let mut lines = BufReader::new(child.stdout.take().unwrap()).lines();
    let mut next = || serde_json::from_str::<Value>(&lines.next().unwrap().unwrap()).unwrap();
    let first = next();
    fake_proc(&root, 1);
    let second = next();
    let _ = child.kill();
    let _ = child.wait();

    assert_eq!((&first["cpu"], &first["net"], &first["cores"]), (&Value::Null, &Value::Null, &2.into()));
    assert_eq!((&second["cpu"], &second["ram"]), (&0.4.into(), &0.4375.into())); // 40 de 100 ticks; 7 de 16 GB
    assert_eq!((&second["swapUsed"], &second["ramUsed"]), (&512_000_000.into(), &7_168_000_000i64.into()));
    assert_eq!(second["ramHistory"].as_array().unwrap().len(), 2);
    // eth0 y wlan0: 180 000 y 60 000 bytes en 1,5 s
    let near = |v: &Value, want: f64| (v.as_f64().unwrap() / want - 1.0).abs() < 0.1;
    assert!(near(&second["net"]["down"], 120_000.0) && near(&second["net"]["up"], 40_000.0), "{}", second["net"]);

    let mut child = activity(&root, HELPER, &["sysinfo", "detail"]);
    let mut line = String::new();
    BufReader::new(child.stdout.take().unwrap()).read_line(&mut line).unwrap();
    let _ = child.kill();
    let _ = child.wait();
    let got: Value = serde_json::from_str(&line).unwrap();
    assert_eq!(
        (&got["uptime"], &got["load"], &got["cpuMhz"]),
        (&12345.into(), &serde_json::json!(["0.50", "1.25", "2.00"]), &2000.into())
    );
    // brave tiene 4 procesos en los datos de prueba; la primera lectura no tiene CPU (hace falta una segunda)
    assert_eq!((&got["apps"][0]["name"], &got["apps"][0]["count"]), (&"brave".into(), &4.into()));
    assert!(got["procs"].as_array().is_some_and(|p| !p.is_empty() && p.len() <= 5));
    assert!(second["disk"]["total"].as_i64().is_some_and(|t| t > 0));
}
