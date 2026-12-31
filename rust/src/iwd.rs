//! Puente con iwd por D-Bus para services/Net.qml.
//!
//! stdout: una línea JSON por evento.
//!   {"type":"state","available":…,"wired":…,"device":{…}|null,"networks":[…]}
//!   {"type":"result","op":"connect|disconnect|forget|power|scan","path":…,"ok":…,"reason":…}
//! stdin: una orden JSON por línea. La contraseña llega por aquí y se entrega a iwd con un
//! agente D-Bus, así que nunca aparece en los argumentos de un proceso.
//!   {"cmd":"scan"} {"cmd":"connect","path":…,"psk":…} {"cmd":"disconnect"}
//!   {"cmd":"forget","path":…} {"cmd":"power","on":true}

use std::collections::HashMap;
use std::io::{BufRead, Write};
use std::sync::mpsc::{channel, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use serde::Deserialize;
use serde_json::{json, Value as Json};
use zbus::blocking::{fdo::DBusProxy, Connection, MessageIterator};
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value};
use zbus::{MatchRule, Message};

const IWD: &str = "net.connman.iwd";
const DEVICE: &str = "net.connman.iwd.Device";
const STATION: &str = "net.connman.iwd.Station";
const NETWORK: &str = "net.connman.iwd.Network";
const AGENT_PATH: &str = "/org/quantum/iwd/agent";
/// La señal no emite eventos: se vuelve a leer con este intervalo.
const REFRESH: Duration = Duration::from_secs(10);
/// iwd manda ráfagas de señales D-Bus al terminar un escaneo; se agrupan.
const SETTLE: Duration = Duration::from_millis(150);

type Props = HashMap<String, OwnedValue>;
type Objects = HashMap<OwnedObjectPath, HashMap<String, Props>>;

enum Event {
    Changed,
    /// iwd apareció o desapareció del bus: hay que registrar el agente otra vez
    OwnerChanged,
    Command(String),
    Closed,
}

#[derive(Deserialize)]
struct Command {
    cmd: String,
    #[serde(default)]
    path: String,
    #[serde(default)]
    psk: String,
    #[serde(default)]
    on: bool,
}

// ---------------------------------------------------------------- agente

#[derive(Default)]
struct Secret {
    path: String,
    psk: String,
    /// iwd pidió una contraseña que no teníamos
    missing: bool,
}

struct Agent(Arc<Mutex<Secret>>);

#[derive(Debug, zbus::DBusError)]
#[zbus(prefix = "net.connman.iwd.Agent.Error")]
enum AgentError {
    #[zbus(error)]
    ZBus(zbus::Error),
    Canceled(String),
}

#[zbus::interface(name = "net.connman.iwd.Agent")]
impl Agent {
    fn release(&self) {}

    fn request_passphrase(&self, network: OwnedObjectPath) -> Result<String, AgentError> {
        let mut s = self.0.lock().unwrap();
        if s.path == network.as_str() && !s.psk.is_empty() {
            return Ok(std::mem::take(&mut s.psk));
        }
        s.missing = true;
        Err(AgentError::Canceled("sin contraseña".into()))
    }

    fn cancel(&self, _reason: String) {}
}

// ---------------------------------------------------------------- lectura

fn text(p: &Props, key: &str) -> String {
    match p.get(key).map(|v| &**v) {
        Some(Value::Str(s)) => s.to_string(),
        Some(Value::ObjectPath(o)) => o.to_string(),
        _ => String::new(),
    }
}

fn flag(p: &Props, key: &str) -> bool {
    matches!(p.get(key).map(|v| &**v), Some(Value::Bool(true)))
}

fn call<B>(conn: &Connection, path: &str, iface: &str, method: &str, body: &B) -> zbus::Result<Message>
where
    B: serde::Serialize + zbus::zvariant::DynamicType,
{
    conn.call_method(Some(IWD), path, Some(iface), method, body)
}

/// Sin esto, cualquier llamada arrancaría iwd por activación D-Bus aunque el usuario lo haya parado.
fn running(conn: &Connection) -> bool {
    DBusProxy::new(conn).and_then(|p| Ok(p.name_has_owner(IWD.try_into()?)?)).unwrap_or(false)
}

fn objects(conn: &Connection) -> zbus::Result<Objects> {
    call(conn, "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects", &())?.body().deserialize()
}

/// Dispositivo Wi-Fi: el que está en modo station; si no hay, el primero.
fn device(objs: &Objects) -> Option<(&OwnedObjectPath, &HashMap<String, Props>)> {
    objs.iter()
        .filter(|(_, i)| i.contains_key(DEVICE))
        .min_by_key(|(p, i)| (!i.contains_key(STATION), text(&i[DEVICE], "Mode") != "station", p.as_str().to_owned()))
}

/// dBm × 100 → 0..100, con la misma escala que usaba NetworkManager.
fn percent(centi_dbm: i16) -> i32 {
    (2 * (i32::from(centi_dbm) / 100 + 100)).clamp(0, 100)
}

fn security(kind: &str) -> &'static str {
    match kind {
        "open" => "open",
        "psk" => "psk",
        "8021x" | "hotspot" => "enterprise",
        "wep" => "wep",
        _ => "unknown",
    }
}

/// ¿Hay una interfaz Ethernet física con cable? (sin puentes, veth ni Wi-Fi)
fn wired() -> bool {
    let Ok(dir) = std::fs::read_dir("/sys/class/net") else { return false };
    dir.flatten().any(|e| {
        let p = e.path();
        let is = |f: &str| std::fs::read_to_string(p.join(f)).is_ok_and(|s| s.trim() == "1");
        p.join("device").exists() && !p.join("phy80211").exists() && is("type") && is("carrier")
    })
}

fn snapshot(conn: &Connection) -> Json {
    let none = json!({"type": "state", "available": false, "wired": wired(), "device": null, "networks": []});
    if !running(conn) {
        return none;
    }
    let Ok(objs) = objects(conn) else { return none };
    let Some((path, ifaces)) = device(&objs) else {
        return json!({"type": "state", "available": true, "wired": wired(), "device": null, "networks": []});
    };
    let dev = &ifaces[DEVICE];
    let station = ifaces.get(STATION);

    let mut nets: Vec<(bool, bool, i32, String, Json)> = Vec::new();
    if station.is_some() {
        let ordered: Vec<(OwnedObjectPath, i16)> = call(conn, path.as_str(), STATION, "GetOrderedNetworks", &())
            .and_then(|m| m.body().deserialize())
            .unwrap_or_default();
        for (np, dbm) in ordered {
            let Some(n) = objs.get(&np).and_then(|i| i.get(NETWORK)) else { continue };
            let (name, connected, known) = (text(n, "Name"), flag(n, "Connected"), n.contains_key("KnownNetwork"));
            let signal = percent(dbm);
            nets.push((
                connected,
                known,
                signal,
                name.clone(),
                json!({"path": np.as_str(), "name": name, "security": security(&text(n, "Type")),
                       "signal": signal, "connected": connected, "known": known}),
            ));
        }
    }
    // Conectada, luego conocidas, luego por señal. La interfaz busca por nombre: si un SSID existe
    // con dos tipos de seguridad se queda el primero (un clon abierto no tapa a la red guardada).
    nets.sort_by(|a, b| (b.0, b.1, b.2, &a.3).cmp(&(a.0, a.1, a.2, &b.3)));
    let mut seen = std::collections::HashSet::new();
    nets.retain(|n| !n.3.is_empty() && seen.insert(n.3.clone()));

    json!({
        "type": "state",
        "available": true,
        "wired": wired(),
        "device": {
            "name": text(dev, "Name"),
            "mac": text(dev, "Address"),
            "powered": flag(dev, "Powered"),
            "scanning": station.is_some_and(|s| flag(s, "Scanning")),
            "state": station.map(|s| text(s, "State")).unwrap_or_default(),
        },
        "networks": nets.into_iter().map(|n| n.4).collect::<Vec<_>>(),
    })
}

// ---------------------------------------------------------------- órdenes

fn emit(v: &Json) {
    let mut out = std::io::stdout().lock();
    if writeln!(out, "{v}").and_then(|_| out.flush()).is_err() {
        std::process::exit(0); // el shell ya no está leyendo
    }
}

fn error_name(e: &zbus::Error) -> String {
    match e {
        zbus::Error::MethodError(name, _, _) => name.rsplit('.').next().unwrap_or_default().to_owned(),
        _ => String::new(),
    }
}

fn reason(e: &zbus::Error) -> &'static str {
    match error_name(e).as_str() {
        "Aborted" => "aborted",
        "NotConfigured" => "not-configured",
        "NotSupported" => "not-supported",
        "InvalidFormat" | "InvalidArguments" => "bad-password",
        "NotFound" | "UnknownObject" | "UnknownMethod" => "not-found",
        "AccessDenied" => "denied",
        _ => "failed",
    }
}

fn connect(conn: &Connection, secret: &Mutex<Secret>, path: &str, psk: String) -> Result<(), &'static str> {
    let had_psk = !psk.is_empty();
    *secret.lock().unwrap() = Secret { path: path.to_owned(), psk, missing: false };
    let res = call(conn, path, NETWORK, "Connect", &());
    let missing = {
        let mut s = secret.lock().unwrap();
        // otra conexión pudo empezar mientras tanto: no borrar su contraseña
        if s.path == path {
            s.psk.clear();
            s.missing
        } else {
            false
        }
    };
    match res {
        Ok(_) => Ok(()),
        Err(_) if missing => Err("need-password"),
        Err(e) => match reason(&e) {
            // iwd no distingue la clave errónea de otros fallos del protocolo de enlace
            "failed" if had_psk => Err("bad-password"),
            r => Err(r),
        },
    }
}

fn set_powered(conn: &Connection, path: &str, iface: &str, on: bool) -> zbus::Result<()> {
    call(conn, path, "org.freedesktop.DBus.Properties", "Set", &(iface, "Powered", Value::from(on))).map(drop)
}

fn power(conn: &Connection, on: bool) -> zbus::Result<()> {
    let objs = objects(conn)?;
    if on {
        // el adaptador también puede estar apagado (rfkill, iwctl)
        for (p, i) in &objs {
            if i.get("net.connman.iwd.Adapter").is_some_and(|a| !flag(a, "Powered")) {
                set_powered(conn, p.as_str(), "net.connman.iwd.Adapter", true)?;
            }
        }
    }
    let objs = objects(conn)?;
    match device(&objs) {
        Some((p, _)) => set_powered(conn, p.as_str(), DEVICE, on),
        None => Err(zbus::Error::Failure("sin adaptador".into())),
    }
}

fn station_call(conn: &Connection, method: &str) -> zbus::Result<()> {
    let objs = objects(conn)?;
    match device(&objs) {
        Some((p, i)) if i.contains_key(STATION) => call(conn, p.as_str(), STATION, method, &()).map(drop),
        _ => Err(zbus::Error::Failure("sin adaptador".into())),
    }
}

fn forget(conn: &Connection, path: &str) -> zbus::Result<()> {
    let objs = objects(conn)?;
    let known = objs
        .iter()
        .find(|(p, _)| p.as_str() == path)
        .and_then(|(_, i)| i.get(NETWORK))
        .map(|n| text(n, "KnownNetwork"))
        .unwrap_or_default();
    if known.is_empty() {
        return Ok(());
    }
    call(conn, &known, "net.connman.iwd.KnownNetwork", "Forget", &()).map(drop)
}

/// Cada orden va en su hilo: Connect tarda segundos y no debe frenar los estados.
fn execute(conn: &Connection, secret: &Arc<Mutex<Secret>>, tx: &Sender<Event>, line: &str) {
    let Ok(c) = serde_json::from_str::<Command>(line) else {
        eprintln!("iwd: orden no válida"); // sin repetirla: puede llevar la contraseña
        return;
    };
    let (conn, secret, tx) = (conn.clone(), secret.clone(), tx.clone());
    thread::spawn(move || {
        let res = if !running(&conn) {
            Err("unavailable")
        } else {
            match c.cmd.as_str() {
                "connect" => connect(&conn, &secret, &c.path, c.psk),
                "disconnect" => station_call(&conn, "Disconnect").map_err(|e| reason(&e)),
                "forget" => forget(&conn, &c.path).map_err(|e| reason(&e)),
                "power" => power(&conn, c.on).map_err(|e| reason(&e)),
                // InProgress/Busy: ya hay un escaneo en marcha, que es lo que se quería
                "scan" => match station_call(&conn, "Scan") {
                    Err(e) if !matches!(error_name(&e).as_str(), "InProgress" | "Busy") => Err(reason(&e)),
                    _ => Ok(()),
                },
                _ => Err("not-supported"),
            }
        };
        emit(
            &json!({"type": "result", "op": c.cmd, "path": c.path, "ok": res.is_ok(), "reason": res.err().unwrap_or("")}),
        );
        let _ = tx.send(Event::Changed);
    });
}

// ---------------------------------------------------------------- bucle

fn watch(conn: &Connection, rule: MatchRule<'static>, tx: Sender<Event>, make: fn() -> Event) -> zbus::Result<()> {
    let it = MessageIterator::for_match_rule(rule, conn, Some(256))?;
    thread::spawn(move || {
        for _ in it {
            if tx.send(make()).is_err() {
                return;
            }
        }
        let _ = tx.send(Event::Closed); // se cayó el bus
    });
    Ok(())
}

fn register_agent(conn: &Connection) {
    if !running(conn) {
        return;
    }
    let Ok(path) = OwnedObjectPath::try_from(AGENT_PATH) else { return };
    if let Err(e) = call(conn, "/net/connman/iwd", "net.connman.iwd.AgentManager", "RegisterAgent", &(path,)) {
        if error_name(&e) != "AlreadyExists" {
            eprintln!("iwd: no se pudo registrar el agente: {e}");
        }
    }
}

fn serve() -> zbus::Result<()> {
    let conn = Connection::system()?;
    let secret = Arc::new(Mutex::new(Secret::default()));
    conn.object_server().at(AGENT_PATH, Agent(secret.clone()))?;

    let (tx, rx) = channel();
    let signals = || MatchRule::builder().msg_type(zbus::message::Type::Signal);
    watch(&conn, signals().sender(IWD)?.build(), tx.clone(), || Event::Changed)?;
    let owner = signals().sender("org.freedesktop.DBus")?.member("NameOwnerChanged")?.arg(0, IWD)?.build();
    watch(&conn, owner, tx.clone(), || Event::OwnerChanged)?;
    register_agent(&conn);

    let stdin_tx = tx.clone();
    thread::spawn(move || {
        for line in std::io::stdin().lock().lines().map_while(Result::ok) {
            if stdin_tx.send(Event::Command(line)).is_err() {
                return;
            }
        }
        let _ = stdin_tx.send(Event::Closed);
    });

    let mut last = Json::Null;
    loop {
        let now = snapshot(&conn);
        if now != last {
            emit(&now);
            last = now;
        }
        // Espera el primer cambio y luego deja que termine la ráfaga.
        let mut deadline = Instant::now() + REFRESH;
        let mut settling = false;
        loop {
            match rx.recv_timeout(deadline.saturating_duration_since(Instant::now())) {
                Ok(Event::Closed) | Err(RecvTimeoutError::Disconnected) => return Ok(()),
                Err(RecvTimeoutError::Timeout) => break,
                Ok(Event::Command(line)) => {
                    execute(&conn, &secret, &tx, &line);
                    continue;
                }
                Ok(Event::OwnerChanged) => register_agent(&conn),
                Ok(Event::Changed) => {}
            }
            if !settling {
                settling = true;
                deadline = Instant::now() + SETTLE;
            }
        }
    }
}

pub fn run() -> i32 {
    match serve() {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("iwd: {e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn signal_scale() {
        assert_eq!(percent(-5700), 86);
        assert_eq!(percent(-3000), 100);
        assert_eq!(percent(-10000), 0);
    }
}
