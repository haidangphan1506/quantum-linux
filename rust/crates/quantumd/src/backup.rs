//! Tema «backup»: lanza las copias (a mano con `run`, o una vez al día) y publica su avance.

use crate::hub::{Feed, Module};
use quantum_core::paths;
use quantum_core::proto::{Code, Error};
use quantum_core::settings::Settings;
use quantum_system::backup;
use serde_json::{json, Value};
use std::fs;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const DAY: u64 = 86_400;

#[derive(Default)]
struct State {
    running: bool,
    progress: u8,
    error: String,
    /// Cuántas copias fallaron: el shell avisa cuando sube.
    failures: u64,
}

pub struct Backups {
    settings: PathBuf,
    state: Mutex<State>,
}

fn last_file() -> PathBuf {
    paths::state_home().join("quantum").join("backup-last")
}

fn last() -> u64 {
    fs::read_to_string(last_file()).ok().and_then(|t| t.trim().parse().ok()).unwrap_or(0)
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

/// Hora local como AAAA-MM-DD_HHMMSS (el nombre de cada copia).
fn stamp() -> String {
    // SAFETY: time y localtime_r solo escriben en las variables que se les pasan.
    let tm = unsafe {
        let t = libc::time(std::ptr::null_mut());
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&t, &mut tm);
        tm
    };
    format!(
        "{:04}-{:02}-{:02}_{:02}{:02}{:02}",
        tm.tm_year + 1900,
        tm.tm_mon + 1,
        tm.tm_mday,
        tm.tm_hour,
        tm.tm_min,
        tm.tm_sec
    )
}

impl Backups {
    pub fn new(settings: PathBuf) -> Arc<Backups> {
        Arc::new(Backups { settings, state: Mutex::default() })
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn setting(&self, key: &str) -> Value {
        Settings::load(&self.settings).and_then(|s| s.get(key).cloned()).unwrap_or(Value::Null)
    }

    /// Empieza una copia si hay destino y no hay otra en marcha.
    fn start(self: &Arc<Self>) -> bool {
        let dest = self.setting("backup.dest").as_str().unwrap_or("").to_string();
        let mut state = self.state();
        if dest.is_empty() || state.running {
            return false;
        }
        state.running = true;
        state.progress = 0;
        state.error.clear();
        drop(state);
        let me = self.clone();
        thread::spawn(move || {
            let result = backup::run(dest.as_ref(), &paths::home(), &stamp(), |p| me.state().progress = p);
            let result = result.and_then(|_| {
                let file = last_file();
                file.parent()
                    .map_or(Ok(()), fs::create_dir_all)
                    .and_then(|()| fs::write(&file, now().to_string()))
                    .map_err(|e| e.to_string())
            });
            let mut state = me.state();
            state.running = false;
            if let Err(e) = result {
                eprintln!("quantumd: copia de seguridad: {e}");
                state.error = e;
                state.failures += 1;
            }
        });
        true
    }

    /// Revisa cada hora si ya pasó un día (si falta el disco, reintenta la siguiente).
    pub fn schedule(self: Arc<Self>) {
        thread::spawn(move || loop {
            thread::sleep(Duration::from_secs(3600));
            if self.setting("backup.auto") == json!(true) && now().saturating_sub(last()) > DAY {
                self.start();
            }
        });
    }
}

pub struct Copias(pub Arc<Backups>);

impl Module for Copias {
    fn topic(&self) -> &'static str {
        "backup"
    }

    fn run(&self, feed: &Feed) {
        loop {
            let data = {
                let s = self.0.state();
                json!({"running": s.running, "progress": s.progress, "error": s.error, "failures": s.failures, "last": last()})
            };
            feed.publish(data);
            if !feed.wait(Duration::from_millis(500)) {
                break;
            }
        }
    }

    fn call(&self, method: &str, _: &Value) -> Result<Value, Error> {
        match method {
            "run" => Ok(json!({ "started": self.0.start() })),
            _ => Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        }
    }
}
