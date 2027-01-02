//! Clima para la pantalla de bloqueo (antes services/Weather.qml). Open-Meteo: gratis y sin cuenta.
//! La ubicación sale de la ciudad escrita en Personalizar o, si no hay, de la IP (ipapi.co y, de
//! respaldo, ipwho.is). Además escribe la ubicación en `<estado>/location` para la luz nocturna.

use quantum_core::paths;
use serde_json::{json, Value};
use std::fs;
use std::path::PathBuf;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const TIMEOUT: Duration = Duration::from_secs(10);

/// Carpeta de estado de Quantum (igual que Theme.stateDir en QML).
pub fn state_dir() -> PathBuf {
    paths::state_home().join("quantum")
}

fn get_json(url: &str, query: &[(&str, &str)]) -> Option<Value> {
    let mut req = ureq::get(url).timeout(TIMEOUT);
    for (k, v) in query {
        req = req.query(k, v);
    }
    req.call().ok()?.into_json().ok()
}

/// Ciudad escrita → (nombre, latitud, longitud) con el buscador de Open-Meteo.
fn geocode(city: &str) -> Option<(String, f64, f64)> {
    let j = get_json(
        "https://geocoding-api.open-meteo.com/v1/search",
        &[("name", city), ("count", "1"), ("language", "es")],
    )?;
    let r = j.get("results")?.get(0)?;
    Some((city.to_string(), r.get("latitude")?.as_f64()?, r.get("longitude")?.as_f64()?))
}

/// Por IP: primero ipapi.co, luego ipwho.is.
fn by_ip() -> Option<(String, f64, f64)> {
    for url in ["https://ipapi.co/json/", "https://ipwho.is/"] {
        if let Some(j) = get_json(url, &[]) {
            if let (Some(lat), Some(lon)) =
                (j.get("latitude").and_then(Value::as_f64), j.get("longitude").and_then(Value::as_f64))
            {
                let city = j.get("city").and_then(Value::as_str).unwrap_or("").to_string();
                return Some((city, lat, lon));
            }
        }
    }
    None
}

/// Pronóstico actual y del día. Error si no hay ubicación o la red falla; el llamador conserva
/// entonces el último dato bueno.
pub fn fetch(city: &str, save_location: bool) -> Result<Value, String> {
    let city = city.trim();
    let (name, lat, lon) = if city.is_empty() { by_ip() } else { geocode(city) }.ok_or("sin ubicación")?;
    if save_location {
        let _ = fs::create_dir_all(state_dir())
            .and_then(|()| fs::write(state_dir().join("location"), format!("{lat} {lon}\n")));
    }

    let lat_s = lat.to_string();
    let lon_s = lon.to_string();
    let j = get_json(
        "https://api.open-meteo.com/v1/forecast",
        &[
            ("latitude", &lat_s),
            ("longitude", &lon_s),
            ("current", "temperature_2m,apparent_temperature,weather_code,is_day"),
            ("daily", "temperature_2m_max,temperature_2m_min"),
            ("timezone", "auto"),
            ("forecast_days", "1"),
        ],
    )
    .ok_or("pronóstico no disponible")?;
    let c = j.get("current").ok_or("respuesta inválida")?;
    let d = j.get("daily").ok_or("respuesta inválida")?;
    let num = |v: &Value| v.as_f64().ok_or("respuesta inválida");
    let first = |k: &str| d.get(k).and_then(|a| a.get(0)).and_then(Value::as_f64).ok_or("respuesta inválida");
    Ok(json!({
        "place": name,
        "temp": num(&c["temperature_2m"])?,
        "feels": num(&c["apparent_temperature"])?,
        "high": first("temperature_2m_max")?,
        "low": first("temperature_2m_min")?,
        "code": c["weather_code"].as_i64().unwrap_or(0),
        "day": c["is_day"].as_i64() == Some(1),
        "updated": SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |t| t.as_millis() as u64),
    }))
}
