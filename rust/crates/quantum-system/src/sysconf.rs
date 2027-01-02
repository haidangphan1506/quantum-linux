//! Lo que las páginas de Ajustes leían con `sh -c` y *ctl: fecha y hora (timedate1), idioma del
//! sistema (locale1), estado de seguridad y los atajos que Hyprland tiene registrados.

use serde_json::{json, Value};
use std::fs;
use std::process::Command;
use zbus::blocking::{Connection, Proxy};
use zbus::proxy::MethodFlags;

fn proxy<'a>(connection: &'a Connection, name: &'static str, path: &'static str) -> zbus::Result<Proxy<'a>> {
    Proxy::new(connection, name, path, name)
}

fn timedate(connection: &Connection) -> zbus::Result<Proxy<'_>> {
    proxy(connection, "org.freedesktop.timedate1", "/org/freedesktop/timedate1")
}

pub fn datetime() -> zbus::Result<Value> {
    let connection = Connection::system()?;
    let p = timedate(&connection)?;
    Ok(json!({
        "timezone": p.get_property::<String>("Timezone")?,
        "ntp": p.get_property::<bool>("NTP")?,
        "synced": p.get_property::<bool>("NTPSynchronized")?,
    }))
}

pub fn timezones() -> zbus::Result<Vec<String>> {
    let connection = Connection::system()?;
    let zones = timedate(&connection)?.call("ListTimezones", &())?;
    Ok(zones)
}

/// Cambios del sistema: polkit puede pedir la contraseña.
fn set<B>(method: &'static str, body: &B) -> zbus::Result<()>
where
    B: zbus::export::serde::Serialize + zbus::zvariant::DynamicType,
{
    let connection = Connection::system()?;
    timedate(&connection)?.call_with_flags::<_, _, ()>(method, MethodFlags::AllowInteractiveAuth.into(), body)?;
    Ok(())
}

pub fn set_ntp(on: bool) -> zbus::Result<()> {
    set("SetNTP", &(on, true))
}

pub fn set_timezone(zone: &str) -> zbus::Result<()> {
    set("SetTimezone", &(zone, true))
}

/// LANG del sistema ("" si no está puesto).
pub fn lang() -> zbus::Result<String> {
    let connection = Connection::system()?;
    let p = proxy(&connection, "org.freedesktop.locale1", "/org/freedesktop/locale1")?;
    let locale: Vec<String> = p.get_property("Locale")?;
    Ok(locale.iter().find_map(|l| l.strip_prefix("LANG=")).unwrap_or("").to_string())
}

fn output(program: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(program).args(args).output().ok().filter(|o| o.status.success())?;
    Some(String::from_utf8_lossy(&out.stdout).into_owned())
}

/// {luks: 0|1, secure: 0|1, mic: n}; falta la clave que no se puede leer.
pub fn privacy() -> Value {
    let mut out = serde_json::Map::new();
    if let Some(types) = output("lsblk", &["-rno", "FSTYPE"]) {
        out.insert("luks".into(), u8::from(types.lines().any(|l| l == "crypto_LUKS")).into());
    }
    let secure = fs::read_dir("/sys/firmware/efi/efivars")
        .into_iter()
        .flatten()
        .flatten()
        .find(|e| e.file_name().to_string_lossy().starts_with("SecureBoot-"))
        // 4 bytes de atributos y el valor
        .and_then(|e| fs::read(e.path()).ok()?.get(4).copied());
    if let Some(value) = secure {
        out.insert("secure".into(), value.into());
    }
    if let Some(list) = output("pactl", &["list", "short", "source-outputs"]) {
        out.insert("mic".into(), list.lines().count().into());
    }
    out.into()
}

fn combo(modmask: u64, key: &str, keycode: u64) -> String {
    let mut parts: Vec<String> = [(64, "Super"), (4, "Ctrl"), (8, "Alt"), (1, "Shift")]
        .iter()
        .filter(|(bit, _)| modmask & bit != 0)
        .map(|(_, name)| name.to_string())
        .collect();
    match key {
        "" => parts.push(format!("code:{keycode}")),
        "SUPER_L" if modmask & 64 != 0 => {}
        "grave" => parts.push("`".into()),
        _ => parts.push(key.into()),
    }
    parts.join(" + ")
}

/// Atajos con descripción de `hyprctl binds -j`, como [{k, a}].
pub fn shortcuts(binds: &Value) -> Vec<(String, String)> {
    binds
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            let action = b["description"].as_str().filter(|d| !d.is_empty())?;
            let keys =
                combo(b["modmask"].as_u64()?, b["key"].as_str().unwrap_or(""), b["keycode"].as_u64().unwrap_or(0));
            Some((keys, action.to_string()))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_described_binds_with_readable_keys() {
        let binds = json!([
            {"modmask": 65, "key": "left", "keycode": 0, "description": "Mover"},
            {"modmask": 64, "key": "SUPER_L", "keycode": 0, "description": "Launchpad"},
            {"modmask": 0, "key": "", "keycode": 121, "description": "Silencio"},
            {"modmask": 8, "key": "ALT_L", "keycode": 0, "description": ""},
        ]);
        let found = shortcuts(&binds);
        let keys: Vec<&str> = found.iter().map(|(k, _)| k.as_str()).collect();
        assert_eq!(keys, ["Super + Shift + left", "Super", "code:121"]);
    }
}
