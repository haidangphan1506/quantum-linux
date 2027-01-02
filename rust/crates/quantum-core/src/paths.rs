//! Rutas del usuario (XDG). Una variable vacía cuenta como no definida.

use std::ffi::OsString;
use std::path::PathBuf;

fn var(name: &str) -> Option<OsString> {
    std::env::var_os(name).filter(|v| !v.is_empty())
}

fn or_home(value: Option<OsString>, fallback: &str) -> PathBuf {
    value.map_or_else(|| home().join(fallback), PathBuf::from)
}

pub fn home() -> PathBuf {
    PathBuf::from(var("HOME").unwrap_or_default())
}

pub fn config_home() -> PathBuf {
    or_home(var("XDG_CONFIG_HOME"), ".config")
}

pub fn cache_home() -> PathBuf {
    or_home(var("XDG_CACHE_HOME"), ".cache")
}

pub fn state_home() -> PathBuf {
    or_home(var("XDG_STATE_HOME"), ".local/state")
}

/// Sin valor por defecto: fuera de una sesión no hay un sitio privado equivalente.
pub fn runtime_dir() -> Option<PathBuf> {
    var("XDG_RUNTIME_DIR").map(PathBuf::from)
}

/// Socket de quantumd; QUANTUMD_SOCKET lo cambia para pruebas.
pub fn daemon_socket() -> Option<PathBuf> {
    var("QUANTUMD_SOCKET").map(PathBuf::from).or_else(|| Some(runtime_dir()?.join("quantumd.sock")))
}
