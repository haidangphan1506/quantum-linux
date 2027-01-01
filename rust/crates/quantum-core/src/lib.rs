//! Lo que comparten quantum-helper, quantumd y quantumctl.

pub mod i18n;
pub mod json;
pub mod jsonl;
pub mod paths;
pub mod proto;
pub mod settings;
pub mod theme;
pub mod watch;

use serde_json::Value;
use std::time::Duration;

/// Adónde manda sus datos un lector residente y cuándo tiene que parar.
pub trait Sink {
    /// Estado completo; quien lo recibe descarta los repetidos.
    fn publish(&mut self, data: Value);
    /// Espera; false si hay que terminar.
    fn wait(&mut self, time: Duration) -> bool;
}
