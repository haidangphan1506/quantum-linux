//! Estado de los servicios de los que depende Quantum (antes services/Health.qml, que lanzaba
//! systemctl cada 30 s y pgrep). Ahora, systemd se consulta por D-Bus (LoadUnit +
//! Properties.Get) una vez al empezar y luego solo cuando cambia algo (PropertiesChanged): sin
//! preguntar cada 30 s. wl-paste no tiene señal, así que se busca en /proc cada 10 s (sin
//! procesos nuevos).
//!
//! El resultado es {unidad o proceso: active | inactive | failed | activating… | missing}. Una
//! unidad sin bus (p. ej. sin bus de sistema) no aparece en el resultado.

use quantum_core::Sink;
use serde_json::{json, Map, Value};
use std::fs;
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread;
use std::time::{Duration, Instant};
use zbus::blocking::{Connection, MessageIterator, Proxy};
use zbus::zvariant::{OwnedObjectPath, OwnedValue};

/// Unidades del bus de sistema y del de usuario (systemctl --user).
pub const SYSTEM_UNITS: [&str; 2] = ["iwd", "bluetooth"];
pub const USER_UNITS: [&str; 2] = ["pipewire", "wireplumber"];
/// Proceso que vigila el portapapeles (pgrep -f «wl-paste --watch»).
pub const PROC_MATCH: &str = "wl-paste --watch";

const SYSTEMD: &str = "org.freedesktop.systemd1";
const MANAGER: &str = "/org/freedesktop/systemd1";
const PROC_EVERY: Duration = Duration::from_secs(10);
const UNIT_IFACE: &str = "org.freedesktop.systemd1.Unit";

/// Una unidad ya cargada: su ruta en D-Bus y su nombre para el resultado.
#[derive(Clone)]
struct Unit {
    path: String,
    name: &'static str,
}

/// Cambio de un servicio, enviado desde el hilo que escucha D-Bus.
type Change = (&'static str, String);

fn unit_string(conn: &Connection, path: &str, prop: &str) -> Option<String> {
    let props = Proxy::new(conn, SYSTEMD, path, "org.freedesktop.DBus.Properties").ok()?;
    let v: OwnedValue = props.call("Get", &(UNIT_IFACE, prop)).ok()?;
    String::try_from(v).ok()
}

/// Carga la unidad (como systemctl show) y devuelve su ruta y su estado inicial.
fn load(conn: &Connection, name: &'static str) -> Option<(Unit, String)> {
    let mgr = Proxy::new(conn, SYSTEMD, MANAGER, "org.freedesktop.systemd1.Manager").ok()?;
    let path: OwnedObjectPath = mgr.call("LoadUnit", &format!("{name}.service")).ok()?;
    let path = path.as_str().to_string();
    let state = match unit_string(conn, &path, "LoadState")?.as_str() {
        "not-found" => "missing".to_string(),
        _ => unit_string(conn, &path, "ActiveState")?,
    };
    Some((Unit { path, name }, state))
}

/// Escucha PropertiesChanged de las unidades cargadas y manda cada nuevo estado. Termina cuando
/// el receptor ya no existe (el módulo paró) en el siguiente cambio.
fn listen(conn: Connection, units: Vec<Unit>, tx: Sender<Change>) {
    let rule = "type='signal',sender='org.freedesktop.systemd1',interface='org.freedesktop.DBus.Properties',\
                member='PropertiesChanged',path_namespace='/org/freedesktop/systemd1/unit'";
    if conn
        .call_method(
            Some("org.freedesktop.DBus"),
            "/org/freedesktop/DBus",
            Some("org.freedesktop.DBus"),
            "AddMatch",
            &rule,
        )
        .is_err()
    {
        return;
    }
    for msg in MessageIterator::from(&conn).flatten() {
        let header = msg.header();
        let Some(path) = header.path() else { continue };
        let Some(unit) = units.iter().find(|u| u.path == path.as_str()) else { continue };
        let Some(state) = unit_string(&conn, &unit.path, "ActiveState") else { continue };
        if tx.send((unit.name, state)).is_err() {
            return;
        }
    }
}

/// Procesos cuyo cmdline contiene `pattern` (lo mismo que pgrep -f, sin lanzar nada).
pub fn proc_running(pattern: &str) -> bool {
    let Ok(dir) = fs::read_dir("/proc") else { return false };
    dir.flatten().any(|e| {
        if !e.file_name().to_string_lossy().bytes().all(|b| b.is_ascii_digit()) {
            return false;
        }
        fs::read(e.path().join("cmdline")).is_ok_and(|raw| {
            let line = String::from_utf8_lossy(&raw).replace('\0', " ");
            line.contains(pattern)
        })
    })
}

/// Estado de los servicios hasta que `sink` pida parar. Publica al cambiar algo.
pub fn watch(sink: &mut dyn Sink) {
    let (tx, rx): (Sender<Change>, Receiver<Change>) = mpsc::channel();
    let mut state: Map<String, Value> = Map::new();
    let mut units: Vec<Unit> = Vec::new();
    for (names, bus) in [(&SYSTEM_UNITS[..], Connection::system()), (&USER_UNITS[..], Connection::session())] {
        let Ok(conn) = bus else { continue };
        for name in names {
            if let Some((unit, st)) = load(&conn, name) {
                state.insert(name.to_string(), json!(st));
                units.push(unit);
            }
        }
        // cada bus tiene su propio hilo; los cambios llegan por el mismo canal
        let mine: Vec<Unit> = units.clone();
        let tx = tx.clone();
        thread::spawn(move || listen(conn, mine, tx));
    }
    drop(tx);

    let mut last_proc = Instant::now() - PROC_EVERY;
    loop {
        let mut changed = false;
        while let Ok((name, st)) = rx.try_recv() {
            state.insert(name.to_string(), json!(st));
            changed = true;
        }
        if last_proc.elapsed() >= PROC_EVERY {
            last_proc = Instant::now();
            let st = if proc_running(PROC_MATCH) { "active" } else { "inactive" };
            changed |= state.insert(PROC_MATCH.to_string(), json!(st)).as_ref() != Some(&json!(st));
        }
        if changed {
            sink.publish(Value::Object(state.clone()));
        }
        if !sink.wait(Duration::from_millis(500)) {
            return;
        }
    }
}
