//! Cliente del socket de órdenes de Hyprland (`.socket.sock`): lo mismo que hace `hyprctl`, sin
//! abrir un proceso. Cada orden usa una conexión nueva, así que recargar Hyprland no deja nada
//! colgado. Las funciones de minimize.lua se montan aquí con sus argumentos ya comprobados.

use crate::hyprcfg;
use serde_json::Value;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

const TIMEOUT: Duration = Duration::from_secs(2);

#[derive(Debug, PartialEq)]
pub enum Error {
    /// Los parámetros no valen; no se ha enviado nada.
    Params(&'static str),
    /// No se pudo hablar con Hyprland o este rechazó la orden.
    Failed(String),
}

/// `$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock`
pub fn socket_path() -> Option<PathBuf> {
    let signature = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").filter(|v| !v.is_empty())?;
    Some(quantum_core::paths::runtime_dir()?.join("hypr").join(signature).join(".socket.sock"))
}

fn send(socket: &Path, command: &str) -> Result<String, Error> {
    let io = |e: std::io::Error| Error::Failed(format!("Hyprland: {e}"));
    let mut stream = UnixStream::connect(socket).map_err(io)?;
    stream.set_read_timeout(Some(TIMEOUT)).map_err(io)?;
    stream.set_write_timeout(Some(TIMEOUT)).map_err(io)?;
    stream.write_all(command.as_bytes()).map_err(io)?;
    let mut reply = Vec::new();
    stream.read_to_end(&mut reply).map_err(io)?;
    Ok(String::from_utf8_lossy(&reply).into_owned())
}

/// Una orden suelta al Hyprland de esta sesión.
pub fn request(command: &str) -> Result<String, Error> {
    let socket = socket_path().ok_or_else(|| Error::Failed("no hay sesión de Hyprland".into()))?;
    send(&socket, command)
}

/// Dirección de ventana («0x…» en hexadecimal) o, si `empty`, vacía = la ventana activa.
fn address(params: &Value, empty: bool) -> Result<&str, Error> {
    let a = params.get("address").and_then(Value::as_str).unwrap_or("");
    let hex =
        a.strip_prefix("0x").is_some_and(|h| (1..=16).contains(&h.len()) && h.bytes().all(|b| b.is_ascii_hexdigit()));
    if hex || (empty && a.is_empty()) {
        Ok(a)
    } else {
        Err(Error::Params("address no es una dirección de ventana"))
    }
}

fn text<'a>(params: &'a Value, key: &str, missing: &'static str) -> Result<&'a str, Error> {
    params.get(key).and_then(Value::as_str).filter(|s| !s.is_empty()).ok_or(Error::Params(missing))
}

/// La línea que hay que enviar a Hyprland para `method`.
fn command(method: &str, params: &Value) -> Result<String, Error> {
    let lua = match method {
        "eval" => text(params, "code", "falta code")?.to_string(),
        "dispatch" => return Ok(format!("dispatch {}", text(params, "code", "falta code")?)),
        "devices" => return Ok("j/devices".into()),
        "set_cursor" => {
            let theme = text(params, "theme", "falta theme")?;
            let size = params.get("size").and_then(Value::as_u64).filter(|s| (1..=512).contains(s));
            if theme.chars().any(char::is_control) {
                return Err(Error::Params("theme con caracteres de control"));
            }
            return Ok(format!("setcursor {theme} {}", size.ok_or(Error::Params("size fuera de rango"))?));
        }
        "activate" => {
            let warp = params.get("warp").and_then(Value::as_bool).unwrap_or(false);
            format!("cael_activate('{}', {warp})", address(params, false)?)
        }
        "minimize" => format!("cael_minimize('{}')", address(params, true)?),
        "toggle_size" => format!("cael_toggle_size('{}')", address(params, true)?),
        "close" => format!("cael_close('{}')", address(params, true)?),
        "hide_others" => format!("cael_hide_others('{}')", address(params, true)?),
        "show_all" => "cael_show_all()".into(),
        "refit" => {
            let side = text(params, "side", "falta side")?;
            if !["top", "bottom", "left", "right"].contains(&side) {
                return Err(Error::Params("side desconocido"));
            }
            let delta = params.get("delta").and_then(Value::as_i64).filter(|d| d.unsigned_abs() <= 10_000);
            format!("cael_refit('{side}', {})", delta.ok_or(Error::Params("delta fuera de rango"))?)
        }
        _ => return Err(Error::Params("método desconocido")),
    };
    Ok(format!("eval {lua}"))
}

pub const METHODS: [&str; 11] = [
    "eval",
    "dispatch",
    "devices",
    "set_cursor",
    "activate",
    "minimize",
    "toggle_size",
    "close",
    "hide_others",
    "show_all",
    "refit",
];

/// Ejecuta `method` en el Hyprland que escucha en `socket`. `devices` devuelve su JSON; el resto, `null`.
pub fn call(socket: &Path, method: &str, params: &Value) -> Result<Value, Error> {
    let command = if hyprcfg::METHODS.contains(&method) {
        let pads = match method {
            "input" => hyprcfg::touchpads(&call(socket, "devices", &Value::Null)?),
            _ => Vec::new(),
        };
        let cache = quantum_core::paths::cache_home().join("quantum");
        format!("eval {}", hyprcfg::lua(method, params, &pads, &cache).map_err(Error::Params)?)
    } else {
        command(method, params)?
    };
    let reply = send(socket, &command)?;
    if method == "devices" {
        return serde_json::from_str(&reply).map_err(|e| Error::Failed(format!("Hyprland: {e}")));
    }
    match reply.trim() {
        "ok" => Ok(Value::Null),
        other => Err(Error::Failed(other.to_string())),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::os::unix::net::UnixListener;
    use std::thread;

    #[test]
    fn builds_the_same_lua_as_the_shell() {
        let a = json!({"address": "0x55d1a2b3c4d0", "warp": true});
        assert_eq!(command("activate", &a).unwrap(), "eval cael_activate('0x55d1a2b3c4d0', true)");
        assert_eq!(command("toggle_size", &json!({})).unwrap(), "eval cael_toggle_size('')");
        let r = json!({"side": "top", "delta": -28});
        assert_eq!(command("refit", &r).unwrap(), "eval cael_refit('top', -28)");
        for method in METHODS {
            assert!(!matches!(command(method, &json!({})), Err(Error::Params("método desconocido"))), "{method}");
        }
    }

    #[test]
    fn rejects_anything_that_could_escape_the_lua_string() {
        for bad in ["0x1') os.execute('x", "1234", "0x", "0xzz", "address:0x1"] {
            assert!(matches!(command("activate", &json!({"address": bad})), Err(Error::Params(_))), "{bad}");
        }
        assert!(command("activate", &json!({})).is_err());
        assert!(command("refit", &json!({"side": "top') x('", "delta": 1})).is_err());
        assert!(command("set_cursor", &json!({"theme": "a\nb", "size": 24})).is_err());
    }

    #[test]
    fn talks_to_the_socket_and_reports_errors() {
        let path = std::env::temp_dir().join(format!("quantum-hypr-{}.sock", std::process::id()));
        let _ = std::fs::remove_file(&path);
        let listener = UnixListener::bind(&path).unwrap();
        let server = thread::spawn(move || {
            for reply in ["ok", "error: boom"] {
                let (mut s, _) = listener.accept().unwrap();
                let mut buf = [0; 256];
                assert!(s.read(&mut buf).unwrap() > 0);
                s.write_all(reply.as_bytes()).unwrap();
            }
        });
        assert_eq!(call(&path, "show_all", &Value::Null), Ok(Value::Null));
        assert_eq!(call(&path, "show_all", &Value::Null), Err(Error::Failed("error: boom".into())));
        server.join().unwrap();
        std::fs::remove_file(&path).unwrap();
        assert!(matches!(call(&path, "show_all", &Value::Null), Err(Error::Failed(_))));
    }
}
