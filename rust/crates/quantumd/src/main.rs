//! Daemon de datos de Quantum Shell. Un proceso por sesión de usuario (nunca root) que escucha
//! en $XDG_RUNTIME_DIR/quantumd.sock. Protocolo: rust/PROTOCOL.md.

mod backup;
mod hub;
mod modules;
mod power;
mod server;
mod settings;
mod theme;

use hub::{Feed, Hub, Module};
use quantum_core::paths;
use quantum_core::proto::{Code, Error};
use serde_json::{json, Value};
use std::fs::{self, File};
use std::os::unix::net::UnixListener;
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant};
use std::{io, mem, ptr, thread};

/// Tema «daemon»: datos del propio proceso.
struct Daemon(Instant);

impl Module for Daemon {
    fn topic(&self) -> &'static str {
        "daemon"
    }

    fn run(&self, feed: &Feed) {
        feed.publish(json!({"version": env!("CARGO_PKG_VERSION"), "pid": std::process::id()}));
        while feed.wait(Duration::from_secs(3600)) {}
    }

    fn call(&self, method: &str, _: &Value) -> Result<Value, Error> {
        match method {
            "uptime" => Ok(json!(self.0.elapsed().as_secs())),
            _ => Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        }
    }
}

/// El cerrojo dura lo que el proceso y asegura que hay uno solo; con él en la mano, un socket
/// que ya exista es de un daemon que murió.
fn bind(path: &Path) -> io::Result<(File, UnixListener)> {
    let lock = File::create(path.with_extension("lock"))?;
    lock.try_lock().map_err(|_| io::Error::new(io::ErrorKind::AddrInUse, "ya hay otro quantumd en esta sesión"))?;
    match fs::remove_file(path) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
        _ => {}
    }
    // 0600 desde el primer momento (aún no hay más hilos)
    let old = unsafe { libc::umask(0o177) };
    let listener = UnixListener::bind(path);
    unsafe { libc::umask(old) };
    Ok((lock, listener?))
}

/// Bloquea SIGTERM y SIGINT en todos los hilos para esperarlas con `sigwait`.
fn block_signals() -> libc::sigset_t {
    unsafe {
        let mut set = mem::zeroed();
        libc::sigemptyset(&mut set);
        libc::sigaddset(&mut set, libc::SIGTERM);
        libc::sigaddset(&mut set, libc::SIGINT);
        libc::pthread_sigmask(libc::SIG_BLOCK, &set, ptr::null_mut());
        set
    }
}

fn run() -> io::Result<()> {
    if unsafe { libc::geteuid() } == 0 {
        return Err(io::Error::new(io::ErrorKind::PermissionDenied, "no se ejecuta como root"));
    }
    let path =
        paths::daemon_socket().ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "falta XDG_RUNTIME_DIR"))?;
    let signals = block_signals();
    let (_lock, listener) = bind(&path)?;

    let mut hub = Hub::default();
    hub.add(Box::new(Daemon(Instant::now())));
    for reader in modules::ALL {
        hub.add(Box::new(reader));
    }
    hub.add(Box::new(modules::Actividad));
    hub.add(Box::new(modules::Pestanas));
    hub.add(Box::new(modules::Actualizaciones::new()));
    hub.add(Box::new(modules::Clima::new()));
    hub.add(Box::new(modules::Salud));
    hub.add(Box::new(modules::Equipo));
    hub.add(Box::new(modules::Hyprland));
    let vigilancia = Arc::new(power::Status::default());
    hub.add(Box::new(power::Energia(vigilancia.clone())));
    hub.add(Box::new(theme::Tema::new()));
    hub.add(Box::new(settings::Ajustes::new(paths::config_home().join("quantum").join("settings.json"))));
    let copias = backup::Backups::new(paths::config_home().join("quantum").join("settings.json"));
    hub.add(Box::new(backup::Copias(copias.clone())));
    let hub = Arc::new(hub);
    // con un socket de pruebas no se tocan la suspensión ni la inactividad de la sesión real
    if std::env::var_os("QUANTUMD_SOCKET").is_none() {
        power::start(vigilancia, paths::config_home().join("quantum").join("settings.json"));
        copias.schedule();
    }
    let shared = hub.clone();
    thread::spawn(move || server::serve(&listener, &shared));

    let mut signal = 0;
    unsafe { libc::sigwait(&signals, &mut signal) };
    let _ = fs::remove_file(&path);
    if !hub.stop(Duration::from_secs(2)) {
        eprintln!("quantumd: un módulo no paró a tiempo");
    }
    Ok(())
}

fn main() {
    if let Err(e) = run() {
        eprintln!("quantumd: {e}");
        std::process::exit(1);
    }
}
