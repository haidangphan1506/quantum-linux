//! Bloquear antes de suspender (antes scripts/sleep-lock.sh): mantiene un inhibidor «delay» de
//! logind y, al llegar PrepareForSleep, bloquea y no lo suelta hasta que el compositor confirma
//! que la pantalla está tapada (con un plazo máximo). Corre aunque nadie esté suscrito; el tema
//! «guard» solo dice al shell de qué se encarga el daemon.

use crate::hub::{Feed, Module};
use quantum_core::settings::Settings;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, RecvTimeoutError};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};
use zbus::blocking::{Connection, Proxy};
use zbus::zvariant::OwnedFd;

/// logind espera como mucho InhibitDelayMaxSec (5 s de fábrica): hay que soltar antes.
const DEADLINE: Duration = Duration::from_secs(4);

#[derive(Default)]
pub struct Status {
    /// El daemon vigila la suspensión (o la opción está apagada): el shell no lanza su script.
    sleep_guard: AtomicBool,
}

pub struct Energia(pub Arc<Status>);

impl Module for Energia {
    fn topic(&self) -> &'static str {
        "guard"
    }

    fn run(&self, feed: &Feed) {
        loop {
            feed.publish(json!({ "sleepGuard": self.0.sleep_guard.load(Ordering::Relaxed), "idle": true }));
            if !feed.wait(Duration::from_secs(1)) {
                break;
            }
        }
    }
}

/// Pide el bloqueo y espera a que `secure` diga que sí. false si se agota el plazo.
fn lock_and_wait(lock: impl FnOnce(), mut secure: impl FnMut() -> bool, deadline: Duration) -> bool {
    let start = Instant::now();
    lock();
    while start.elapsed() < deadline {
        if secure() {
            return true;
        }
        thread::sleep(Duration::from_millis(50));
    }
    false
}

fn shell(function: &str) -> Option<String> {
    let config = std::env::var("QS_CONFIG").ok().filter(|c| !c.is_empty()).unwrap_or_else(|| "caelestia".into());
    let out =
        Command::new("timeout").args(["2", "qs", "-c", &config, "ipc", "call", "lock", function]).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

fn serve(status: &Status, settings: PathBuf) -> zbus::Result<()> {
    let conn = Connection::system()?;
    let logind =
        Proxy::new(&conn, "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager")?;
    let signals = logind.receive_signal("PrepareForSleep")?;
    let (tx, rx) = channel();
    thread::spawn(move || {
        for message in signals {
            if let Ok(start) = message.body().deserialize::<bool>() {
                if tx.send(start).is_err() {
                    return;
                }
            }
        }
    });

    let wanted = || Settings::load(&settings).and_then(|s| s.get("power.lockOnSleep").and_then(Value::as_bool));
    let mut enabled = wanted().unwrap_or(true);
    let mut inhibitor: Option<OwnedFd> = None;
    let mut sleeping = false;
    loop {
        enabled = wanted().unwrap_or(enabled);
        if !enabled {
            inhibitor = None;
        } else if inhibitor.is_none() && !sleeping {
            inhibitor = Some(
                logind
                    .call("Inhibit", &("sleep", "Quantum Shell", "Bloquear la pantalla antes de suspender", "delay"))?,
            );
        }
        status.sleep_guard.store(true, Ordering::Relaxed);
        match rx.recv_timeout(Duration::from_secs(1)) {
            Ok(true) => {
                sleeping = true;
                if inhibitor.is_some() {
                    let locked = lock_and_wait(
                        || {
                            shell("lock");
                        },
                        || shell("isSecure").as_deref() == Some("true"),
                        DEADLINE,
                    );
                    if !locked {
                        eprintln!("quantumd: la pantalla no confirmó el bloqueo a tiempo; se suspende igual");
                    }
                    inhibitor = None;
                }
            }
            Ok(false) => sleeping = false,
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return Err(zbus::Error::Failure("se cerró el bus".into())),
        }
    }
}

/// Arranca los vigilantes de la sesión: suspensión e inactividad.
pub fn start(status: Arc<Status>, settings: PathBuf) {
    thread::spawn(move || loop {
        if let Err(e) = serve(&status, settings.clone()) {
            eprintln!("quantumd: suspensión: {e}");
        }
        status.sleep_guard.store(false, Ordering::Relaxed);
        thread::sleep(Duration::from_secs(10));
    });
    // Si otro proceso ya vigila (quantum-helper idle), run() devuelve 0 y se reintenta.
    thread::spawn(|| loop {
        if quantum_system::idle::run() == quantum_system::idle::UNSUPPORTED {
            return;
        }
        thread::sleep(Duration::from_secs(10));
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn releases_only_after_confirmation_or_deadline() {
        let mut polls = 0;
        assert!(lock_and_wait(
            || {},
            || {
                polls += 1;
                polls == 3
            },
            Duration::from_secs(1)
        ));
        assert_eq!(polls, 3);
        let start = Instant::now();
        assert!(!lock_and_wait(|| {}, || false, Duration::from_millis(120)));
        assert!(start.elapsed() >= Duration::from_millis(120));
    }
}
