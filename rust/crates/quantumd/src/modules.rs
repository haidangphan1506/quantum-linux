//! Temas que solo leen y publican: cada uno es una función que corre hasta que se le dice basta.

use crate::hub::{Feed, Module};
use quantum_claude::claude_usage;
use quantum_core::proto::{Code, Error};
use quantum_core::Sink;
use quantum_system::activity::{self, Target};
use quantum_system::apps;
use quantum_system::browser;
use quantum_system::calc;
use quantum_system::health;
use quantum_system::hypr;
use quantum_system::hyprcfg;
use quantum_system::info;
use quantum_system::record;
use quantum_system::search;
use quantum_system::sysinfo;
use quantum_system::updates;
use quantum_system::weather;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

pub struct Reader {
    topic: &'static str,
    watch: fn(&mut dyn Sink),
}

pub const ALL: [Reader; 4] = [
    Reader { topic: "record", watch: record::watch },
    Reader { topic: "claude-usage", watch: claude_usage::watch },
    Reader { topic: "sysinfo", watch: sysinfo::watch },
    Reader { topic: "sysinfo-detail", watch: sysinfo::watch_detail },
];

impl Module for Reader {
    fn topic(&self) -> &'static str {
        self.topic
    }

    fn run(&self, feed: &Feed) {
        (self.watch)(&mut Out(feed));
    }
}

/// Monitor de actividad: publica cada 2 s; `term` y `kill` señalan procesos por su pid, hora de
/// inicio y nombre (ver quantum_system::activity::signal).
pub struct Actividad;

impl Module for Actividad {
    fn topic(&self) -> &'static str {
        "activity"
    }

    fn run(&self, feed: &Feed) {
        activity::watch(&mut Out(feed));
    }

    fn call(&self, method: &str, params: &Value) -> Result<Value, Error> {
        let kill = match method {
            "term" => false,
            "kill" => true,
            _ => return Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        };
        let list = params
            .get("procs")
            .and_then(Value::as_array)
            .ok_or_else(|| Error::new(Code::BadParams, "falta la lista procs"))?;
        let targets: Vec<Target> = list
            .iter()
            .filter_map(|t| {
                Some(Target {
                    pid: i32::try_from(t.get("pid")?.as_i64()?).ok()?,
                    start: t.get("start")?.as_i64()?,
                    name: t.get("name")?.as_str()?.to_string(),
                })
            })
            .collect();
        Ok(json!({ "sent": activity::signal(&targets, kill) }))
    }
}

/// Actualizaciones pendientes (checkupdates y paru -Qua) y paquetes que piden reinicio. Revisa la
/// primera vez 2 min después de empezar a escuchar y luego cada 3 días; `check` fuerza una
/// revisión. El aviso de reinicio se lee cada segundo, sin proceso aparte.
pub struct Actualizaciones {
    pedir: AtomicBool,
    estado: Mutex<Estado>,
}

#[derive(Default)]
struct Estado {
    /// Cuándo toca la siguiente revisión; se conserva si el módulo para.
    proxima: Option<Instant>,
    lista: Value,
}

const PRIMERA_REVISION: Duration = Duration::from_secs(120);
const CADA_REVISION: Duration = Duration::from_secs(3 * 24 * 3600);

impl Actualizaciones {
    pub fn new() -> Self {
        Actualizaciones { pedir: AtomicBool::new(false), estado: Mutex::default() }
    }

    fn datos(&self, checking: bool) -> Value {
        let st = self.estado.lock().unwrap_or_else(PoisonError::into_inner);
        let mut out =
            if st.lista.is_object() { st.lista.clone() } else { json!({ "count": 0, "quantumCount": 0, "list": [] }) };
        out["checking"] = json!(checking);
        out["rebootPackages"] = json!(updates::reboot_packages(&updates::reboot_file()));
        out
    }
}

impl Module for Actualizaciones {
    fn topic(&self) -> &'static str {
        "updates"
    }

    fn run(&self, feed: &Feed) {
        let mut next = {
            let st = self.estado.lock().unwrap_or_else(PoisonError::into_inner);
            st.proxima.unwrap_or_else(|| Instant::now() + PRIMERA_REVISION)
        };
        loop {
            if self.pedir.swap(false, Ordering::SeqCst) || Instant::now() >= next {
                next = Instant::now() + CADA_REVISION;
                feed.publish(self.datos(true));
                let lista = updates::parse(&updates::fetch());
                self.estado.lock().unwrap_or_else(PoisonError::into_inner).lista = lista;
            }
            feed.publish(self.datos(false));
            if !feed.wait(Duration::from_secs(1)) {
                break;
            }
        }
        self.estado.lock().unwrap_or_else(PoisonError::into_inner).proxima = Some(next);
    }

    fn call(&self, method: &str, _params: &Value) -> Result<Value, Error> {
        match method {
            "check" => {
                self.pedir.store(true, Ordering::SeqCst);
                Ok(json!({ "queued": true }))
            }
            _ => Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        }
    }
}

/// Pestañas de Brave por el puerto de depuración local. Solo llamadas: `list` no abre nada;
/// `map` abre una pestaña temporal y la cierra siempre (quantum_system::browser).
pub struct Pestanas;

impl Module for Pestanas {
    fn topic(&self) -> &'static str {
        "browser"
    }

    fn run(&self, feed: &Feed) {
        while feed.wait(Duration::from_secs(3600)) {}
    }

    fn call(&self, method: &str, _params: &Value) -> Result<Value, Error> {
        match method {
            "list" => Ok(browser::list_tabs()),
            "map" => Ok(browser::map_tabs()),
            _ => Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        }
    }
}

/// Servicios de los que depende Quantum (tema «health»): solo publica cambios; ver quantum_system::health.
pub struct Salud;

impl Module for Salud {
    fn topic(&self) -> &'static str {
        "health"
    }

    fn run(&self, feed: &Feed) {
        health::watch(&mut Out(feed));
    }
}

/// Datos fijos del equipo, búsqueda de apps y cálculos (tema «info», solo llamadas): about, battery, users, storage, disks, apps, search, calc, icon_packs.
pub struct Equipo;

impl Module for Equipo {
    fn topic(&self) -> &'static str {
        "info"
    }

    fn run(&self, feed: &Feed) {
        while feed.wait(Duration::from_secs(3600)) {}
    }

    fn call(&self, method: &str, params: &Value) -> Result<Value, Error> {
        match method {
            "about" => Ok(info::about()),
            "battery" => Ok(info::battery()),
            "users" => Ok(info::users()),
            "storage" => Ok(info::storage()),
            "disks" => Ok(info::disks()),
            "apps" => Ok(apps::packages()),
            "search" => search::from_params(params).ok_or_else(|| Error::new(Code::BadParams, "faltan q o apps")),
            "icon_packs" => Ok(info::icon_packs(params.get("packs").unwrap_or(&Value::Null))),
            "calc" => {
                let q =
                    params.get("q").and_then(Value::as_str).ok_or_else(|| Error::new(Code::BadParams, "falta q"))?;
                Ok(calc::compute(q).map_or(Value::Null, Value::from))
            }
            _ => Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        }
    }
}

/// Clima (tema «weather»): solo llamadas, `get` {city, save}; city vacía = ubicación por IP;
/// save = false no actualiza la ubicación de la luz nocturna (widgets de otra ciudad). Un dato
/// vale 30 min por ciudad. Si la red falla, se devuelve el último dato bueno de esa ciudad.
pub struct Clima {
    ultimos: Mutex<HashMap<String, (Instant, Value)>>,
}

const VIGENCIA_CLIMA: Duration = Duration::from_secs(30 * 60);

impl Clima {
    pub fn new() -> Self {
        Clima { ultimos: Mutex::default() }
    }
}

impl Module for Clima {
    fn topic(&self) -> &'static str {
        "weather"
    }

    fn run(&self, feed: &Feed) {
        while feed.wait(Duration::from_secs(3600)) {}
    }

    fn call(&self, method: &str, params: &Value) -> Result<Value, Error> {
        if method != "get" {
            return Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}")));
        }
        let city = params.get("city").and_then(Value::as_str).unwrap_or("").trim().to_string();
        let save = params.get("save").and_then(Value::as_bool).unwrap_or(true);
        let mut last = self.ultimos.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some((when, data)) = last.get(&city) {
            if when.elapsed() < VIGENCIA_CLIMA {
                return Ok(data.clone());
            }
        }
        match weather::fetch(&city, save) {
            Ok(data) => {
                last.insert(city, (Instant::now(), data.clone()));
                Ok(data)
            }
            // sin red: el último dato bueno de esta ciudad, si lo hay
            Err(why) => match last.get(&city) {
                Some((_, data)) => Ok(data.clone()),
                None => Err(Error::new(Code::Failed, why)),
            },
        }
    }
}

/// Órdenes a Hyprland (tema «hypr», solo llamadas); ver quantum_system::hypr.
pub struct Hyprland;

impl Module for Hyprland {
    fn topic(&self) -> &'static str {
        "hypr"
    }

    fn run(&self, feed: &Feed) {
        while feed.wait(Duration::from_secs(3600)) {}
    }

    fn call(&self, method: &str, params: &Value) -> Result<Value, Error> {
        if !hypr::METHODS.contains(&method) && !hyprcfg::METHODS.contains(&method) {
            return Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}")));
        }
        let socket = hypr::socket_path().ok_or_else(|| Error::new(Code::Failed, "no hay sesión de Hyprland"))?;
        hypr::call(&socket, method, params).map_err(|e| match e {
            hypr::Error::Params(why) => Error::new(Code::BadParams, why),
            hypr::Error::Failed(why) => Error::new(Code::Failed, why),
        })
    }
}

struct Out<'a>(&'a Feed);

impl Sink for Out<'_> {
    fn publish(&mut self, data: Value) {
        self.0.publish(data);
    }

    fn wait(&mut self, time: Duration) -> bool {
        self.0.wait(time)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use quantum_core::proto::TOPICS;

    // quantumctl decide con TOPICS si habla con el daemon o reenvía a qs
    #[test]
    fn topics_match_the_protocol_list() {
        // «daemon», «activity», «settings» y «theme» no son lectores simples: están en main.rs y aquí
        let mut ours: Vec<_> = ALL
            .iter()
            .map(|r| r.topic)
            .chain([
                "daemon", "activity", "browser", "settings", "theme", "updates", "weather", "health", "info", "hypr",
                "guard", "backup",
            ])
            .collect();
        let mut listed = TOPICS.to_vec();
        ours.sort_unstable();
        listed.sort_unstable();
        assert_eq!(ours, listed);
    }
}
