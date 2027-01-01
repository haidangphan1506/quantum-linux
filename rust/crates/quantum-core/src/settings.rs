//! Ajustes del usuario (~/.config/quantum/settings.json) leídos y escritos desde Rust.
//! Los valores de fábrica son los de services/Settings.qml. Las claves que este código no
//! conoce se conservan tal cual al guardar.

use crate::json::write_atomic;
use serde_json::{json, Map, Value};
use std::io;
use std::path::Path;

/// Secciones que guarda «Deshacer» en Personalizar (Settings.qml: visualSections).
const VISUAL: [&str; 6] = ["appearance", "layout", "dock", "clock", "windows", "lock"];

/// Cambiarlas no pasa los estilos a «personalizado» (Settings.qml: set / setMany).
const NOT_STYLE: [&str; 14] = [
    "display",
    "mouse",
    "touchpad",
    "sounds",
    "apps",
    "notifications",
    "screensaver",
    "keyboard",
    "power",
    "assistant",
    "desktop",
    "corners",
    "backup",
    "privacy",
];

/// Lo que vigila quantum-helper idle. Mismos valores de fábrica que Settings.qml.
#[derive(Debug, PartialEq, Clone, Copy)]
pub struct Idle {
    pub screensaver: bool,
    pub saver_timeout: u32,
    pub lock_after: u32,
    pub screen_off_after: u32,
    pub sleep_after: u32,
}

impl Default for Idle {
    fn default() -> Self {
        Idle { screensaver: true, saver_timeout: 600, lock_after: 900, screen_off_after: 1200, sleep_after: 0 }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Settings {
    tree: Value,
}

impl Default for Settings {
    fn default() -> Self {
        Settings { tree: json!({}) }
    }
}

impl Settings {
    /// Texto JSON a ajustes. None si no es JSON válido.
    pub fn parse(text: &str) -> Option<Settings> {
        serde_json::from_str(text).ok().map(|tree| Settings { tree })
    }

    pub fn from_value(tree: Value) -> Settings {
        Settings { tree }
    }

    /// Árbol completo tal como lo ve QML: valores de fábrica con lo del archivo encima.
    /// Las claves que este código no conoce también salen.
    pub fn with_defaults(&self) -> Value {
        let mut out = defaults();
        overlay(&mut out, &self.tree);
        out
    }

    /// Archivo ausente o no leíble: valores de fábrica. Archivo a medias (JSON roto): None,
    /// para conservar lo que ya se tenía.
    pub fn load(path: &Path) -> Option<Settings> {
        match std::fs::read_to_string(path) {
            Ok(text) => Settings::parse(&text),
            Err(_) => Some(Settings { tree: json!({}) }),
        }
    }

    pub fn save(&self, path: &Path) -> io::Result<()> {
        write_atomic(path, &self.tree)
    }

    /// Valor en una ruta con puntos, p. ej. "layout.topBar.floating".
    pub fn get(&self, dotted: &str) -> Option<&Value> {
        dotted.split('.').try_fold(&self.tree, |node, key| node.get(key))
    }

    /// Segundos como número sin signo: negativos, texto o ausente dan el valor por defecto.
    fn seconds(&self, dotted: &str, default: u32) -> u32 {
        self.get(dotted).and_then(Value::as_f64).map_or(default, |v| v.max(0.0) as u32)
    }

    fn flag(&self, dotted: &str, default: bool) -> bool {
        self.get(dotted).and_then(Value::as_bool).unwrap_or(default)
    }

    pub fn idle(&self) -> Idle {
        let d = Idle::default();
        Idle {
            screensaver: self.flag("screensaver.enabled", d.screensaver),
            saver_timeout: self.seconds("screensaver.timeout", d.saver_timeout),
            lock_after: self.seconds("power.lockAfter", d.lock_after),
            screen_off_after: self.seconds("power.screenOffAfter", d.screen_off_after),
            sleep_after: self.seconds("power.sleepAfter", d.sleep_after),
        }
    }

    /// Di trú de la barra de tareas de la 1.0 (antes en Settings.qml, onLoaded). Devuelve si cambió algo.
    pub fn migrate_dock(&mut self) -> bool {
        let Some(pins) = self.tree.pointer_mut("/dock/pinned").and_then(Value::as_array_mut) else {
            return false;
        };
        let before = pins.clone();
        // Barra de fábrica de la 1.0 (con Fotón y la Store): si nadie la cambió, pasa a la nueva.
        if names(pins).join(",") == "org.gnome.Nautilus,firefox,foton,quantum-store,kitty,quantum-center" {
            *pins = ["org.gnome.Nautilus", "firefox", "kitty", "quantum-center"].map(|s| json!(s)).to_vec();
        }
        // Personalizar se fija por su .desktop (quantum-personalize), no por la ventana org.quickshell.
        let names_now = names(pins);
        if names_now.contains(&"org.quickshell") && !names_now.contains(&"quantum-personalize") {
            for p in pins.iter_mut().filter(|p| p.as_str() == Some("org.quickshell")) {
                *p = json!("quantum-personalize");
            }
        }
        *pins != before
    }

    /// Copia de lo visual para «Deshacer»: solo las claves que tienen valor de fábrica.
    pub fn visual_state(&self) -> Value {
        let defaults = visual_defaults();
        let mut out = Map::new();
        for sec in VISUAL {
            out.insert(sec.into(), self.pick(sec, &defaults[sec]));
        }
        let wallpaper = self.get("appearance.wallpaper").cloned().unwrap_or(json!("quantum:live"));
        out["appearance"]["wallpaper"] = wallpaper;
        let style = self.get("ui.style").cloned().unwrap_or(json!("quantum"));
        out.insert("ui".into(), json!({ "style": style }));
        Value::Object(out)
    }

    /// Lee de la sección `sec` las mismas claves que tiene la plantilla de fábrica.
    fn pick(&self, dotted: &str, template: &Value) -> Value {
        let Some(map) = template.as_object() else {
            return self.get(dotted).cloned().unwrap_or_else(|| template.clone());
        };
        let mut out = Map::new();
        for (k, t) in map {
            let path = format!("{dotted}.{k}");
            out.insert(k.clone(), self.pick(&path, t));
        }
        Value::Object(out)
    }

    /// Mezcla un parche como Settings.setMany: solo cambia claves que existen en el archivo o
    /// en los valores de fábrica. Si el parche no trae `ui` y toca algo visual, pasa a «personalizado».
    pub fn merge(&mut self, patch: &Value) {
        let defaults = defaults();
        let Some(obj) = patch.as_object() else { return };
        for (sec, value) in obj {
            if self.tree.get(sec).is_none() && defaults.get(sec).is_none() {
                continue;
            }
            merge_node(self.tree_entry(sec), value, defaults.get(sec));
        }
        if !obj.contains_key("ui") && obj.keys().any(|k| !NOT_STYLE.contains(&k.as_str())) {
            self.tree_entry("ui").as_object_mut().map(|ui| ui.insert("style".into(), json!("custom")));
        }
    }

    /// Cambia una clave anidada, como Settings.setPath. Cambiar algo visual pasa los estilos a «personalizado».
    pub fn set_path(&mut self, dotted: &str, value: Value) {
        let leaf = dotted.rsplit('.').next().unwrap_or_default();
        self.put(dotted, value);
        let section = dotted.split('.').next().unwrap_or_default();
        if !NOT_STYLE.contains(&section) && !matches!(leaf, "wallpaper" | "iconTheme") {
            self.tree_entry("ui").as_object_mut().map(|ui| ui.insert("style".into(), json!("custom")));
        }
    }

    /// Escribe una clave sin tocar el estilo (`adapter[sec][key] = v` en Settings.qml).
    pub fn put(&mut self, dotted: &str, value: Value) {
        let mut parts: Vec<&str> = dotted.split('.').collect();
        let leaf = parts.pop().unwrap_or_default();
        let mut node = &mut self.tree;
        for part in parts {
            node = self_entry(node, part);
        }
        if let Some(map) = node.as_object_mut() {
            map.insert(leaf.into(), value);
        }
    }

    fn tree_entry(&mut self, key: &str) -> &mut Value {
        self_entry(&mut self.tree, key)
    }
}

/// Nodo `key` del objeto `node`, creándolo como objeto vacío si falta.
fn self_entry<'a>(node: &'a mut Value, key: &str) -> &'a mut Value {
    if !node.is_object() {
        *node = json!({});
    }
    node.as_object_mut().map(|m| m.entry(key).or_insert_with(|| json!({}))).expect("objeto")
}

fn merge_node(target: &mut Value, src: &Value, schema: Option<&Value>) {
    let Some(obj) = src.as_object() else { return };
    if !target.is_object() {
        *target = json!({});
    }
    for (k, v) in obj {
        let schema_child = schema.and_then(|s| s.get(k));
        let known = target.get(k).is_some() || schema_child.is_some();
        if !known {
            continue;
        }
        if v.is_object() {
            let child = self_entry(target, k);
            merge_node(child, v, schema_child);
        } else if let Some(map) = target.as_object_mut() {
            map.insert(k.clone(), v.clone());
        }
    }
}

/// Pone `over` encima de `base`: los objetos se mezclan, el resto (listas incluidas) se reemplaza.
fn overlay(base: &mut Value, over: &Value) {
    match (base, over) {
        (Value::Object(b), Value::Object(o)) => {
            for (k, v) in o {
                match b.get_mut(k) {
                    Some(child) => overlay(child, v),
                    None => {
                        b.insert(k.clone(), v.clone());
                    }
                }
            }
        }
        (b, o) => *b = o.clone(),
    }
}

fn names(pins: &[Value]) -> Vec<&str> {
    pins.iter().map(|v| v.as_str().unwrap_or("")).collect()
}

/// Valores de fábrica de todas las secciones, copia del JsonAdapter de Settings.qml
/// (un test comprueba que no se separen).
pub fn defaults() -> Value {
    serde_json::from_str(include_str!("settings_defaults.json")).expect("settings_defaults.json")
}

/// Valores de fábrica de lo visual (= estilo «Quantum»), copia de Settings.qml (defaults).
pub fn visual_defaults() -> Value {
    json!({
        "appearance": {
            "mode": "light", "dynamicColors": false, "accent": "#6A5CFF", "panelOpacity": 0.86, "blur": true,
            "textScale": 1.0, "glass": { "bar": true, "dock": true, "panels": true, "windows": false },
            "windowOpacity": 0.9
        },
        "layout": {
            "chromeHidden": false,
            "topBar": { "floating": false, "showApp": true, "showSysMon": true, "showNetSpeed": true, "showClaude": true }
        },
        "dock": {
            "hidden": false, "floating": true, "align": "center", "size": "medium", "autohide": false, "showSearch": false,
            "showStart": true, "showTray": true, "showUpdates": true, "showDownloads": true
        },
        "clock": { "format24h": true, "showDate": true, "showSeconds": false },
        "lock": { "left": ["weather", "fetch", "media"], "right": ["stats", "notifs"], "showNotifContent": false, "city": "" },
        "windows": {
            "tiling": false, "corners": "soft", "animations": "normal", "openAnimation": "zoom",
            "minimizeAnimation": "zoom", "buttonsLeft": false, "wobbly": false, "titleHeight": 34, "borderSize": 1
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn idle_defaults_match_qml() {
        assert_eq!(Settings::parse("{}").unwrap().idle(), Idle::default());
        assert_eq!(
            Idle::default(),
            Idle { screensaver: true, saver_timeout: 600, lock_after: 900, screen_off_after: 1200, sleep_after: 0 }
        );
        // tipos raros: valor por defecto; negativos: nunca
        let s = Settings::parse(r#"{"screensaver":[],"power":{"lockAfter":"x","screenOffAfter":-5}}"#).unwrap();
        assert_eq!(s.idle().lock_after, 900);
        assert_eq!(s.idle().screen_off_after, 0);
        assert_eq!(s.idle().saver_timeout, 600);
    }

    #[test]
    fn round_trip_keeps_unknown_keys() {
        let text =
            r#"{"custom":{"x":[1,2]},"power":{"lockAfter":120,"futuro":true},"dock":{"pinned":["a"],"extra":1}}"#;
        let dir = std::env::temp_dir().join(format!("quantum-settings-{}", std::process::id()));
        let path = dir.join("settings.json");
        let s = Settings::parse(text).unwrap();
        s.save(&path).unwrap();
        let back = Settings::load(&path).unwrap();
        assert_eq!(back, s);
        assert_eq!(back.get("custom.x"), Some(&json!([1, 2])));
        assert_eq!(back.get("power.futuro"), Some(&json!(true)));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn missing_file_is_defaults_and_broken_file_is_none() {
        let path = std::env::temp_dir().join(format!("quantum-settings-missing-{}.json", std::process::id()));
        let _ = std::fs::remove_file(&path);
        assert_eq!(Settings::load(&path).unwrap().idle(), Idle::default());
        std::fs::write(&path, r#"{"power":{"lockAf"#).unwrap();
        assert!(Settings::load(&path).is_none());
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn dock_migration_matches_qml() {
        let mut s = Settings::parse(
            r#"{"dock":{"pinned":["org.gnome.Nautilus","firefox","foton","quantum-store","kitty","quantum-center"]}}"#,
        )
        .unwrap();
        assert!(s.migrate_dock());
        assert_eq!(s.get("dock.pinned"), Some(&json!(["org.gnome.Nautilus", "firefox", "kitty", "quantum-center"])));
        assert!(!s.migrate_dock());

        let mut s = Settings::parse(r#"{"dock":{"pinned":["org.quickshell","kitty"]}}"#).unwrap();
        assert!(s.migrate_dock());
        assert_eq!(s.get("dock.pinned"), Some(&json!(["quantum-personalize", "kitty"])));

        // ya tiene quantum-personalize: no se toca org.quickshell
        let mut s = Settings::parse(r#"{"dock":{"pinned":["org.quickshell","quantum-personalize"]}}"#).unwrap();
        assert!(!s.migrate_dock());
        // sin la clave: nada que migrar
        assert!(!Settings::parse("{}").unwrap().migrate_dock());
    }

    #[test]
    fn undo_restores_only_visual_keys() {
        let mut s = Settings::parse(
            r##"{"appearance":{"accent":"#111111","mode":"dark","wallpaper":"a.png"},"ui":{"style":"quantum"},"power":{"lockAfter":60}}"##,
        )
        .unwrap();
        let snap = s.visual_state();
        assert_eq!(snap["appearance"]["accent"], json!("#111111"));
        assert_eq!(snap["appearance"]["wallpaper"], json!("a.png"));
        assert_eq!(snap["ui"]["style"], json!("quantum"));
        assert!(snap["appearance"].get("liquid").is_none(), "solo claves con valor de fábrica");

        s.set_path("appearance.accent", json!("#222222"));
        assert_eq!(s.get("ui.style"), Some(&json!("custom")));
        s.merge(&snap);
        assert_eq!(s.get("appearance.accent"), Some(&json!("#111111")));
        assert_eq!(s.get("ui.style"), Some(&json!("quantum")));
        assert_eq!(s.get("power.lockAfter"), Some(&json!(60)), "fuera de lo visual no se toca");
    }

    #[test]
    fn merge_ignores_unknown_sections_and_keys() {
        let mut s = Settings::parse(r#"{"clock":{"format24h":false}}"#).unwrap();
        s.merge(&json!({"clock": {"format24h": true, "nope": 1}, "inventada": {"a": 1}}));
        assert_eq!(s.get("clock.format24h"), Some(&json!(true)));
        assert!(s.get("clock.nope").is_none());
        assert!(s.get("inventada").is_none());
        // no es sección visual de estilo: sin tocar ui.style
        let mut p = Settings::parse("{}").unwrap();
        p.merge(&json!({"power": {"lockAfter": 30}}));
        assert!(p.get("ui.style").is_none());
        // sección que aún no está en el archivo pero sí de fábrica: se crea
        assert_eq!(p.get("power.lockAfter"), Some(&json!(30)));
        assert!(p.get("power.lockOnSleep").is_none(), "solo lo que trae el parche");
    }

    /// Lee los `property <tipo> nombre: valor` de un bloque JsonObject hasta su llave de cierre.
    fn qml_object<'a>(lines: &mut impl Iterator<Item = &'a str>) -> Value {
        let mut out = Map::new();
        while let Some(line) = lines.next() {
            let line = line.trim();
            if line == "}" {
                break;
            }
            let Some(rest) = line.strip_prefix("property ") else { continue };
            let (head, value) = rest.split_once(": ").expect("property sin valor");
            let name = head.split_whitespace().last().expect("nombre");
            let value = if value.starts_with("JsonObject {") {
                qml_object(lines)
            } else {
                // el primer valor JSON de la línea; detrás puede venir un comentario
                let text = value.replacen("({})", "{}", 1);
                let mut values = serde_json::Deserializer::from_str(&text).into_iter::<Value>();
                values.next().expect("valor").unwrap_or_else(|e| panic!("{name}: {e}"))
            };
            out.insert(name.into(), value);
        }
        Value::Object(out)
    }

    #[test]
    fn defaults_match_settings_qml() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../services/Settings.qml");
        let qml = std::fs::read_to_string(path).unwrap();
        let start = qml.find("JsonAdapter {").expect("JsonAdapter");
        assert_eq!(qml_object(&mut qml[start..].lines().skip(1)), defaults());
    }
}
