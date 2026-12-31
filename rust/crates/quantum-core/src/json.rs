//! Archivos JSON: lectura tolerante y escritura atómica.

use serde::de::DeserializeOwned;
use serde::Serialize;
use std::path::Path;
use std::{fs, io};

/// None si falta, no se puede leer o no tiene la forma esperada.
pub fn read<T: DeserializeOwned>(path: &Path) -> Option<T> {
    serde_json::from_slice(&fs::read(path).ok()?).ok()
}

/// Escribe en un temporal de la misma carpeta y lo renombra: nunca queda un archivo a medias.
pub fn write_atomic<T: Serialize>(path: &Path, value: &T) -> io::Result<()> {
    let (Some(dir), Some(name)) = (path.parent(), path.file_name()) else {
        return Err(io::ErrorKind::InvalidInput.into());
    };
    fs::create_dir_all(dir)?;
    let tmp = dir.join(format!("{}.{}.tmp", name.to_string_lossy(), std::process::id()));
    let result = serde_json::to_vec(value)
        .map_err(io::Error::from)
        .and_then(|data| fs::write(&tmp, data))
        .and_then(|()| fs::rename(&tmp, path));
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    #[test]
    fn round_trip_and_broken_file() {
        let dir = std::env::temp_dir().join(format!("quantum-json-{}", std::process::id()));
        let path = dir.join("a/b.json");
        assert_eq!(read::<Value>(&path), None);
        write_atomic(&path, &json!({"x": 1})).unwrap();
        assert_eq!(read::<Value>(&path), Some(json!({"x": 1})));
        assert_eq!(fs::read_dir(path.parent().unwrap()).unwrap().count(), 1); // sin temporales
        fs::write(&path, "{").unwrap();
        assert_eq!(read::<Value>(&path), None);
        let _ = fs::remove_dir_all(&dir);
    }
}
