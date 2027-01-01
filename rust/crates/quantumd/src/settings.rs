//! Tema «settings»: el único proceso que escribe ~/.config/quantum/settings.json. QML
//! (services/Settings.qml) recibe el árbol completo por suscripción y cambia valores con `call`.
//! Un cambio hecho a mano en el archivo también llega: el tema vigila el archivo con inotify.

use crate::hub::{Feed, Module};
use quantum_core::proto::{Code, Error};
use quantum_core::settings::{defaults, Settings};
use quantum_core::watch::Watch;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::Duration;

const FILE: &str = "settings.json";

pub struct Ajustes {
    path: PathBuf,
    state: Mutex<Settings>,
}

impl Ajustes {
    /// Lee el archivo al arrancar. Si falta, lo crea con los valores de fábrica; si la barra de
    /// tareas es la de fábrica de la 1.0, la migra (antes lo hacía Settings.qml al cargar).
    pub fn new(path: PathBuf) -> Ajustes {
        let mut state = Settings::load(&path).unwrap_or_default();
        let missing = !path.exists();
        if state.migrate_dock() || missing {
            if missing {
                state = Settings::from_value(state.with_defaults());
            }
            if let Err(e) = state.save(&path) {
                eprintln!("quantumd: no se pudo guardar {}: {e}", path.display());
            }
        }
        Ajustes { path, state: Mutex::new(state) }
    }

    fn state(&self) -> MutexGuard<'_, Settings> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Vuelve a leer el archivo si cambió por fuera. Un archivo a medias o borrado no cuenta.
    fn reread(&self) {
        if !self.path.exists() {
            return;
        }
        if let Some(s) = Settings::load(&self.path) {
            *self.state() = s;
        }
    }

    /// Cambia el árbol y lo guarda. Se guarda completo, con los valores de fábrica, como escribía
    /// Settings.qml (otras herramientas esperan esas claves). Si no se puede guardar, no cambia nada.
    fn edit(&self, change: impl FnOnce(&mut Settings)) -> Result<Value, Error> {
        let mut state = self.state();
        let mut next = state.clone();
        change(&mut next);
        let full = Settings::from_value(next.with_defaults());
        full.save(&self.path).map_err(|e| Error::new(Code::Failed, format!("no se pudo guardar: {e}")))?;
        *state = full;
        Ok(Value::Null)
    }
}

fn arg<'a>(params: &'a Value, key: &str) -> Result<&'a Value, Error> {
    params.get(key).ok_or_else(|| Error::new(Code::BadParams, format!("falta {key}")))
}

fn text<'a>(params: &'a Value, key: &str) -> Result<&'a str, Error> {
    arg(params, key)?.as_str().ok_or_else(|| Error::new(Code::BadParams, format!("{key} debe ser texto")))
}

impl Module for Ajustes {
    fn topic(&self) -> &'static str {
        "settings"
    }

    fn run(&self, feed: &Feed) {
        let Some(dir) = self.path.parent() else { return };
        let _ = std::fs::create_dir_all(dir);
        let mut watch = match Watch::new().and_then(|mut w| w.add(dir).map(|()| w)) {
            Ok(w) => w,
            Err(e) => {
                eprintln!("quantumd: no se puede vigilar {}: {e}", dir.display());
                return;
            }
        };
        self.reread();
        feed.publish(self.state().with_defaults());
        let mut fds = [libc::pollfd { fd: watch.fd(), events: libc::POLLIN, revents: 0 }];
        loop {
            // SAFETY: fds tiene un elemento y vive durante toda la llamada.
            unsafe { libc::poll(fds.as_mut_ptr(), 1, 1000) };
            // Con el timeout se revisa si hay que parar (feed.wait sin esperar).
            if !feed.wait(Duration::ZERO) {
                return;
            }
            if watch.changed(&[FILE]) {
                self.reread();
                feed.publish(self.state().with_defaults());
            }
        }
    }

    fn call(&self, method: &str, params: &Value) -> Result<Value, Error> {
        match method {
            "get" => Ok(self.state().with_defaults()),
            // Las mismas reglas que Settings.qml: set, setPath, setMany, setUi, setPinned, setStacks, setUsage.
            "set" => {
                let section = text(params, "section")?;
                let key = text(params, "key")?;
                let value = arg(params, "value")?.clone();
                if defaults().get(section).is_none() {
                    return Ok(Value::Null);
                }
                self.edit(|s| s.set_path(&format!("{section}.{key}"), value))
            }
            "setPath" => {
                let path = text(params, "path")?;
                let value = arg(params, "value")?.clone();
                self.edit(|s| {
                    s.put(path, value);
                    s.put("ui.style", json!("custom"));
                })
            }
            "setMany" => {
                let patch = arg(params, "obj")?.clone();
                self.edit(|s| s.merge(&patch))
            }
            "setUi" => {
                let key = text(params, "key")?;
                let value = arg(params, "value")?.clone();
                self.edit(|s| s.put(&format!("ui.{key}"), value))
            }
            "setPinned" => {
                let list = arg(params, "list")?.clone();
                self.edit(|s| s.put("dock.pinned", list))
            }
            "setStacks" => {
                let list = arg(params, "list")?.clone();
                self.edit(|s| s.put("dock.stacks", list))
            }
            "setUsage" => {
                let usage = arg(params, "usage")?.clone();
                self.edit(|s| s.put("apps.usage", usage))
            }
            _ => Err(Error::new(Code::UnknownMethod, format!("no existe el método {method}"))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("quantumd-settings-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        dir.join("quantum").join(FILE)
    }

    fn file(path: &PathBuf) -> Value {
        serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
    }

    #[test]
    fn missing_file_is_created_with_defaults() {
        let path = temp("missing");
        let a = Ajustes::new(path.clone());
        assert_eq!(file(&path)["appearance"]["accent"], json!("#6A5CFF"));
        assert_eq!(a.state().with_defaults(), defaults());
        let _ = std::fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
    }

    #[test]
    fn calls_write_the_file_with_the_same_rules_as_qml() {
        let path = temp("calls");
        let a = Ajustes::new(path.clone());
        // set: cambiar algo visual pasa a «personalizado»
        a.call("set", &json!({"section": "appearance", "key": "accent", "value": "#111111"})).unwrap();
        assert_eq!(file(&path)["appearance"]["accent"], json!("#111111"));
        assert_eq!(file(&path)["ui"]["style"], json!("custom"));
        // set de una sección inexistente no hace nada
        a.call("set", &json!({"section": "nope", "key": "x", "value": 1})).unwrap();
        assert!(file(&path).get("nope").is_none());
        // wallpaper no cambia el estilo
        a.call("setUi", &json!({"key": "style", "value": "quantum"})).unwrap();
        a.call("set", &json!({"section": "appearance", "key": "wallpaper", "value": "a.png"})).unwrap();
        assert_eq!(file(&path)["ui"]["style"], json!("quantum"));
        // setMany con claves que no son de estilo
        a.call("setMany", &json!({"obj": {"power": {"lockAfter": 60}}})).unwrap();
        assert_eq!(file(&path)["ui"]["style"], json!("quantum"));
        assert_eq!(file(&path)["power"]["lockAfter"], json!(60));
        // setPath siempre pasa a «personalizado»
        a.call("setPath", &json!({"path": "clock.format24h", "value": false})).unwrap();
        assert_eq!(file(&path)["ui"]["style"], json!("custom"));
        a.call("setPinned", &json!({"list": ["kitty"]})).unwrap();
        a.call("setStacks", &json!({"list": ["/tmp"]})).unwrap();
        a.call("setUsage", &json!({"usage": {"kitty": 3}})).unwrap();
        assert_eq!(file(&path)["dock"]["pinned"], json!(["kitty"]));
        assert_eq!(file(&path)["apps"]["usage"]["kitty"], json!(3));
        // claves de fábrica que el archivo no trae siguen apareciendo en el árbol
        assert_eq!(a.call("get", &Value::Null).unwrap()["lock"]["city"], json!(""));
        let _ = std::fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
    }

    #[test]
    fn bad_params_are_refused() {
        let path = temp("params");
        let a = Ajustes::new(path.clone());
        assert_eq!(a.call("set", &json!({"section": "appearance"})).unwrap_err().code, Code::BadParams);
        assert_eq!(a.call("nope", &Value::Null).unwrap_err().code, Code::UnknownMethod);
        let _ = std::fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
    }

    #[test]
    fn external_edit_is_read_and_broken_file_is_kept() {
        let path = temp("external");
        let a = Ajustes::new(path.clone());
        std::fs::write(&path, r#"{"clock":{"format24h":false}}"#).unwrap();
        a.reread();
        assert_eq!(a.state().with_defaults()["clock"]["format24h"], json!(false));
        std::fs::write(&path, r#"{"clock":{"form"#).unwrap();
        a.reread();
        assert_eq!(a.state().with_defaults()["clock"]["format24h"], json!(false), "a medio escribir: se conserva");
        let _ = std::fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
    }
}
