//! Tema «theme»: la paleta de la interfaz (quantum_core::theme), calculada con colors.json de
//! quantum-theme y con el modo y el acento de los ajustes. Se recalcula cuando cambia cualquiera de
//! los dos archivos.

use crate::hub::{Feed, Module};
use quantum_core::json;
use quantum_core::paths;
use quantum_core::settings::Settings;
use quantum_core::theme::{palette, Inputs};
use quantum_core::watch::Watch;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::time::Duration;

const COLORS: &str = "colors.json";
const SETTINGS: &str = "settings.json";

pub struct Tema {
    state_dir: PathBuf,
    config_dir: PathBuf,
}

impl Tema {
    pub fn new() -> Tema {
        Tema { state_dir: paths::state_home().join("quantum"), config_dir: paths::config_home().join("quantum") }
    }

    fn compute(&self) -> Value {
        let colors: Value = json::read(&self.state_dir.join(COLORS)).unwrap_or_else(|| json!({}));
        let ajustes = Settings::load(&self.config_dir.join(SETTINGS)).unwrap_or_default().with_defaults();
        let text =
            |key: &str, fallback: &str| ajustes.pointer(key).and_then(Value::as_str).unwrap_or(fallback).to_string();
        let flag = |key: &str| ajustes.pointer(key).and_then(Value::as_bool).unwrap_or(true);
        let mode = text("/appearance/mode", "dark");
        let accent = text("/appearance/accent", "#007aff");
        palette(&Inputs {
            colors: &colors,
            mode: &mode,
            accent: &accent,
            liquid: flag("/appearance/liquid"),
            blur: flag("/appearance/blur"),
        })
    }
}

impl Module for Tema {
    fn topic(&self) -> &'static str {
        "theme"
    }

    fn run(&self, feed: &Feed) {
        for dir in [&self.state_dir, &self.config_dir] {
            let _ = std::fs::create_dir_all(dir);
        }
        let mut watch = match Watch::new().and_then(|mut w| {
            w.add(&self.state_dir)?;
            w.add(&self.config_dir)?;
            Ok(w)
        }) {
            Ok(w) => w,
            Err(e) => {
                eprintln!("quantumd: no se puede vigilar los colores: {e}");
                return;
            }
        };
        feed.publish(self.compute());
        let mut fds = [libc::pollfd { fd: watch.fd(), events: libc::POLLIN, revents: 0 }];
        loop {
            // SAFETY: fds tiene un elemento y vive durante toda la llamada.
            unsafe { libc::poll(fds.as_mut_ptr(), 1, 1000) };
            if !feed.wait(Duration::ZERO) {
                return;
            }
            if watch.changed(&[COLORS, SETTINGS]) {
                feed.publish(self.compute());
            }
        }
    }
}
