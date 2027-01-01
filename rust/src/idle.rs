//! Detección de inactividad (antes tools/idle/shell.qml, un segundo proceso de Quickshell).
//! Usa ext-idle-notify-v1 y avisa al shell por IPC:
//!   qs -c caelestia ipc call screensaver idle true|false
//!   qs -c caelestia ipc call power idle lock|screen|sleep true|false

use quantum_core::settings::{Idle, Settings};
use quantum_core::watch::Watch;
use std::fs;
use std::os::fd::AsRawFd;
use std::path::{Path, PathBuf};
use std::process::Command;
use wayland_client::globals::{registry_queue_init, GlobalListContents};
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{delegate_noop, Connection, Dispatch, Proxy, QueueHandle};
use wayland_protocols::ext::idle_notify::v1::client::{
    ext_idle_notification_v1::{self, ExtIdleNotificationV1},
    ext_idle_notifier_v1::ExtIdleNotifierV1,
};

/// El compositor no ofrece el protocolo: el lanzador usa entonces la versión QML.
const UNSUPPORTED: i32 = 3;

/// Segundos (0 = nunca) de cada vigilancia.
#[derive(PartialEq, Clone, Copy)]
struct Config {
    saver: u32,
    lock: u32,
    screen: u32,
    sleep: u32,
}

impl From<Idle> for Config {
    /// Los mínimos son del vigilante: 5 s el salvapantallas y 60 s la suspensión.
    fn from(i: Idle) -> Config {
        Config {
            saver: if i.screensaver { i.saver_timeout.max(5) } else { 0 },
            lock: i.lock_after,
            screen: i.screen_off_after,
            sleep: if i.sleep_after > 0 { i.sleep_after.max(60) } else { 0 },
        }
    }
}

/// Ajustes de inactividad; None si el archivo está a medio escribir (se conserva lo anterior).
fn read_config(path: &Path) -> Option<Config> {
    Settings::load(path).map(|s| Config::from(s.idle()))
}

impl Config {
    fn watches(&self) -> [(u32, &'static [&'static str]); 4] {
        [
            (self.saver, &["screensaver", "idle"]),
            (self.lock, &["power", "idle", "lock"]),
            (self.screen, &["power", "idle", "screen"]),
            (self.sleep, &["power", "idle", "sleep"]),
        ]
    }
}

struct State {
    config: Config,
    idle: [bool; 4],
}

impl State {
    fn set(&mut self, index: usize, on: bool) {
        self.idle[index] = on;
        let args = self.config.watches()[index].1;
        // se espera a que termine para que "true" y "false" no se crucen
        let result = Command::new("qs")
            .args(["-c", "caelestia", "ipc", "call"])
            .args(args)
            .arg(if on { "true" } else { "false" })
            .status();
        if let Err(e) = result {
            eprintln!("quantum-helper idle: qs: {e}");
        }
    }
}

impl Dispatch<ExtIdleNotificationV1, usize> for State {
    fn event(
        state: &mut Self,
        _: &ExtIdleNotificationV1,
        event: ext_idle_notification_v1::Event,
        index: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            ext_idle_notification_v1::Event::Idled => state.set(*index, true),
            ext_idle_notification_v1::Event::Resumed => state.set(*index, false),
            _ => {}
        }
    }
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(
        _: &mut Self,
        _: &wl_registry::WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

delegate_noop!(State: ignore wl_seat::WlSeat);
delegate_noop!(State: ExtIdleNotifierV1);

fn create(
    notifier: &ExtIdleNotifierV1,
    seat: &wl_seat::WlSeat,
    qh: &QueueHandle<State>,
    config: &Config,
) -> Vec<ExtIdleNotificationV1> {
    let mut out = Vec::new();
    for (index, (seconds, _)) in config.watches().into_iter().enumerate() {
        if seconds == 0 {
            continue;
        }
        let ms = seconds.max(5).saturating_mul(1000);
        // El salvapantallas ignora los inhibidores (desde la versión 2 del protocolo);
        // bloquear, apagar y suspender los respetan.
        out.push(if index == 0 && notifier.version() >= 2 {
            notifier.get_input_idle_notification(ms, seat, qh, index)
        } else {
            notifier.get_idle_notification(ms, seat, qh, index)
        });
    }
    out
}

/// Una sola instancia por sesión de Wayland.
fn single_instance() -> Option<fs::File> {
    let dir = quantum_core::paths::runtime_dir()?;
    let display = std::env::var("WAYLAND_DISPLAY").unwrap_or_default();
    let name = format!("quantum-idle-{}.lock", display.replace('/', "_"));
    let file = fs::File::create(dir.join(name)).ok()?;
    file.try_lock().ok()?;
    Some(file)
}

/// Nombres que cambian la configuración: el archivo y la carpeta quantum/ (para cuando se crea).
const WANTED: [&str; 2] = ["settings.json", "quantum"];

/// Vigila ~/.config (para ver crear quantum/) y quantum/ (para ver cambiar settings.json).
fn watch_settings(files: &mut Watch, dir: &Path) {
    if let Some(parent) = dir.parent() {
        if let Err(e) = files.add(parent) {
            eprintln!("quantum-helper idle: {}: {e}", parent.display());
        }
    }
    if dir.is_dir() {
        if let Err(e) = files.add(dir) {
            eprintln!("quantum-helper idle: {}: {e}", dir.display());
        }
    }
}

fn watch() -> Result<(), Box<dyn std::error::Error>> {
    let dir: PathBuf = quantum_core::paths::config_home().join("quantum");
    let settings = dir.join("settings.json");

    let conn = Connection::connect_to_env()?;
    let (globals, mut queue) = registry_queue_init::<State>(&conn)?;
    let qh = queue.handle();
    let seat: wl_seat::WlSeat = globals.bind(&qh, 1..=1, ())?;
    let notifier: ExtIdleNotifierV1 = globals.bind(&qh, 1..=2, ())?;

    let mut state =
        State { config: read_config(&settings).unwrap_or_else(|| Config::from(Idle::default())), idle: [false; 4] };
    let mut notifications = create(&notifier, &seat, &qh, &state.config);
    eprintln!("quantum-helper idle: ext-idle-notify v{}", notifier.version());

    let mut files = Watch::new()?;
    watch_settings(&mut files, &dir);

    loop {
        queue.dispatch_pending(&mut state)?;
        queue.flush()?;
        let Some(guard) = queue.prepare_read() else { continue };
        let mut fds = [
            libc::pollfd { fd: guard.connection_fd().as_raw_fd(), events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: files.fd(), events: libc::POLLIN, revents: 0 },
        ];
        // SAFETY: `fds` es un arreglo de 2 pollfd válidos durante toda la llamada; sin tiempo límite:
        // solo despierta por el compositor o por un cambio en los ajustes.
        let ready = unsafe { libc::poll(fds.as_mut_ptr(), 2, -1) };
        if ready < 0 {
            let e = std::io::Error::last_os_error();
            if e.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(e.into());
        }
        if fds[0].revents != 0 {
            guard.read()?;
        } else {
            drop(guard);
        }
        if fds[1].revents == 0 || !files.changed(&WANTED) {
            continue;
        }
        // la carpeta pudo crearse después: se añade su vigilancia
        watch_settings(&mut files, &dir);
        if let Some(next) = read_config(&settings).filter(|c| *c != state.config) {
            for n in notifications.drain(..) {
                n.destroy();
            }
            for index in 0..state.idle.len() {
                if state.idle[index] {
                    state.set(index, false);
                }
            }
            state.config = next;
            notifications = create(&notifier, &seat, &qh, &state.config);
        }
    }
}

pub fn run() -> i32 {
    let Some(_lock) = single_instance() else { return 0 };
    match watch() {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("quantum-helper idle: {e}");
            // errores de arranque (sin protocolo, sin seat) -> respaldo en QML
            let startup = e.is::<wayland_client::globals::BindError>();
            if startup {
                UNSUPPORTED
            } else {
                1
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seconds(text: &str) -> Option<[u32; 4]> {
        Settings::parse(text).map(|s| {
            let c = Config::from(s.idle());
            [c.saver, c.lock, c.screen, c.sleep]
        })
    }

    #[test]
    fn settings() {
        // mismos valores por defecto que tools/idle/shell.qml
        assert_eq!(seconds("{}"), Some([600, 900, 1200, 0]));
        assert_eq!(
            seconds(
                r#"{"dock":{"x":1},"screensaver":{"timeout":120},"power":{"lockAfter":0,"screenOffAfter":60,"sleepAfter":1800}}"#
            ),
            Some([120, 0, 60, 1800])
        );
        // mínimos: 5 s el salvapantallas y 60 s la suspensión
        assert_eq!(seconds(r#"{"screensaver":{"timeout":1},"power":{"sleepAfter":3}}"#), Some([5, 900, 1200, 60]));
        assert_eq!(seconds(r#"{"screensaver":{"enabled":false,"timeout":120}}"#), Some([0, 900, 1200, 0]));
        // tipos raros: valor por defecto; negativos: nunca
        assert_eq!(
            seconds(r#"{"screensaver":[],"power":{"lockAfter":"x","screenOffAfter":-5}}"#),
            Some([600, 900, 0, 0])
        );
    }

    #[test]
    fn broken_or_missing_file() {
        let path = std::env::temp_dir().join(format!("quantum-idle-{}.json", std::process::id()));
        let _ = fs::remove_file(&path);
        assert!(read_config(&path).is_some_and(|c| c.lock == 900));
        fs::write(&path, r#"{"power":{"lockAf"#).unwrap(); // a medio escribir: se conserva lo anterior
        assert!(read_config(&path).is_none());
        let _ = fs::remove_file(&path);
    }
}
