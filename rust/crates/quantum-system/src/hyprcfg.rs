//! Lleva los Ajustes a Hyprland (antes lo montaba services/HyprApply.qml): recibe valores con
//! tipo, los comprueba y escribe el Lua o el shader. Nada del texto recibido llega a Lua sin
//! pasar por una lista de caracteres permitidos.

use serde::de::DeserializeOwned;
use serde::Deserialize;
use serde_json::Value;
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};

type Result<T> = std::result::Result<T, &'static str>;

fn parse<T: DeserializeOwned>(params: &Value) -> Result<T> {
    T::deserialize(params).map_err(|_| "faltan valores o son de otro tipo")
}

fn only(value: &str, extra: &str) -> Result<()> {
    let ok = value.chars().all(|c| c.is_ascii_alphanumeric() || extra.contains(c));
    ok.then_some(()).ok_or("texto con caracteres no permitidos")
}

fn num(v: f64, min: f64, max: f64) -> String {
    format!("{:.3}", v.clamp(min, max))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Mouse {
    speed: f64,
    accel: bool,
    natural: bool,
    scroll_speed: f64,
    left_handed: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Touchpad {
    speed: f64,
    tap_to_click: bool,
    natural: bool,
    disable_while_typing: bool,
    scroll_speed: f64,
    click_method: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Keyboard {
    layout: String,
    variant: String,
    options: String,
    repeat_rate: f64,
    repeat_delay: f64,
}

#[derive(Deserialize)]
struct Input {
    mouse: Mouse,
    touchpad: Touchpad,
    keyboard: Keyboard,
}

/// `touchpads`: nombres de los dispositivos (salen de `devices`); los raros se saltan.
fn input(params: &Value, touchpads: &[String]) -> Result<String> {
    let Input { mouse: m, touchpad: t, keyboard: k } = parse(params)?;
    let layout = if k.layout.is_empty() {
        String::new() // sin distribución elegida manda la config de Hyprland
    } else {
        for v in [&k.layout, &k.variant, &k.options] {
            only(v, "_-,:()+")?;
        }
        format!(r#"kb_layout = "{}", kb_variant = "{}", kb_options = "{}", "#, k.layout, k.variant, k.options)
    };
    let mut lua = format!(
        concat!(
            r#"hl.config({{ input = {{ sensitivity = {}, accel_profile = "{}", natural_scroll = {}, scroll_factor = {}, "#,
            "left_handed = {}, repeat_rate = {}, repeat_delay = {}, {}touchpad = {{ natural_scroll = {}, ",
            "tap_to_click = {}, disable_while_typing = {}, scroll_factor = {}, clickfinger_behavior = {} }} }} }})"
        ),
        num(m.speed, -1.0, 1.0),
        if m.accel { "adaptive" } else { "flat" },
        m.natural,
        num(m.scroll_speed, 0.05, 10.0),
        m.left_handed,
        k.repeat_rate.round().clamp(1.0, 200.0),
        k.repeat_delay.round().clamp(100.0, 5000.0),
        layout,
        t.natural,
        t.tap_to_click,
        t.disable_while_typing,
        num(t.scroll_speed, 0.05, 10.0),
        t.click_method == "clickfinger",
    );
    // la velocidad del trackpad en Hyprland va por dispositivo
    for name in touchpads.iter().filter(|n| only(n, "_.:+/()-").is_ok()) {
        lua.push_str(&format!(r#"; hl.device({{ name = "{name}", sensitivity = {} }})"#, num(t.speed, -1.0, 1.0)));
    }
    Ok(lua)
}

/// Nombres de los touchpads en la respuesta de `j/devices`.
pub fn touchpads(devices: &Value) -> Vec<String> {
    let mice = devices.get("mice").and_then(Value::as_array);
    mice.into_iter()
        .flatten()
        .filter_map(|m| m.get("name").and_then(Value::as_str))
        .filter(|n| {
            let low = n.to_ascii_lowercase();
            low.contains("touchpad") || low.contains("trackpad")
        })
        .map(String::from)
        .collect()
}

#[derive(Deserialize)]
struct Monitor {
    output: String,
    mode: String,
    /// "" | left | right | up | down | mirror:SALIDA
    place: String,
    /// 0 = automática
    scale: f64,
}

fn monitor(params: &Value) -> Result<String> {
    let m: Monitor = parse(params)?;
    only(&m.output, "_-.")?;
    only(&m.mode, "@.")?;
    let (position, mirror) = match m.place.strip_prefix("mirror:") {
        Some(other) => {
            only(other, "_-.")?;
            ("auto".to_string(), format!(r#", mirror = "{other}""#))
        }
        None if m.place.is_empty() => ("auto".into(), String::new()),
        None => {
            only(&m.place, "-")?;
            (format!("auto-{}", m.place), String::new())
        }
    };
    let scale = if m.scale > 0.0 { num(m.scale, 0.25, 8.0) } else { r#""auto""#.into() };
    Ok(format!(
        r#"hl.monitor({{ output = "{}", mode = "{}", position = "{position}", scale = {scale}{mirror} }})"#,
        m.output, m.mode
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Look {
    animations: bool,
    border_size: f64,
    opacity: f64,
    blur: bool,
}

fn look(params: &Value) -> Result<String> {
    let l: Look = parse(params)?;
    let op = num(l.opacity, 0.1, 1.0);
    Ok(format!(
        "hl.config({{ animations = {{ enabled = {} }}, general = {{ border_size = {} }}, \
         decoration = {{ active_opacity = {op}, inactive_opacity = {op}, blur = {{ enabled = {} }} }} }})",
        l.animations,
        l.border_size.round().clamp(0.0, 20.0),
        l.blur
    ))
}

/// Opciones de hyprbars; sin el plugin cargado no se toca nada.
fn hyprbars(options: &str) -> String {
    format!("if hl.plugin.hyprbars then hl.config({{ plugin = {{ hyprbars = {{ {options} }} }} }}) end")
}

fn double_click(params: &Value) -> Result<String> {
    let command = match params.get("action").and_then(Value::as_str) {
        Some("minimize") => "hyprctl eval 'cael_minimize()'",
        Some("none") => "true",
        Some("fill") => "hyprctl eval 'cael_toggle_size()'",
        _ => return Err("action desconocida"),
    };
    Ok(hyprbars(&format!(r#"on_double_click = "{command}""#)))
}

#[derive(Deserialize)]
struct Bar {
    bar: String,
    text: String,
    idle: String,
}

fn bar_colors(params: &Value) -> Result<String> {
    let b: Bar = parse(params)?;
    for c in [&b.bar, &b.text, &b.idle] {
        let hex = c.strip_prefix("rgba(").and_then(|c| c.strip_suffix(')'));
        if !hex.is_some_and(|h| h.len() == 8 && h.bytes().all(|b| b.is_ascii_hexdigit())) {
            return Err("color no válido");
        }
    }
    Ok(hyprbars(&format!(
        r#"bar_color = "{}", ["col.text"] = "{}", inactive_button_color = "{}""#,
        b.bar, b.text, b.idle
    )))
}

#[derive(Deserialize)]
struct Shader {
    /// kelvin de Night Shift; null = apagado
    temperature: Option<f64>,
    brightness: f64,
    contrast: f64,
    gamma: f64,
    saturation: f64,
}

/// Kelvin → multiplicadores RGB (aproximación de Tanner Helland).
fn kelvin_rgb(kelvin: f64) -> [f64; 3] {
    let t = kelvin.clamp(1000.0, 40000.0) / 100.0;
    let (r, g, b) = if t <= 66.0 {
        let b = if t <= 19.0 { 0.0 } else { 138.517_731_223_1 * (t - 10.0).ln() - 305.044_792_730_7 };
        (255.0, 99.470_802_586_1 * t.ln() - 161.119_568_166_1, b)
    } else {
        (
            329.698_727_446 * (t - 60.0).powf(-0.133_204_759_2),
            288.122_169_528_3 * (t - 60.0).powf(-0.075_514_849_2),
            255.0,
        )
    };
    [r, g, b].map(|x| x.clamp(0.0, 255.0) / 255.0)
}

/// El GLSL del screen shader, o None si no hay nada que cambiar.
fn shader_source(params: &Value) -> Result<Option<String>> {
    let s: Shader = parse(params)?;
    let neutral = [s.brightness, s.contrast, s.gamma, s.saturation].iter().all(|v| (v - 1.0).abs() < 1e-9);
    if s.temperature.is_none() && neutral {
        return Ok(None);
    }
    let [r, g, b] = s.temperature.map_or([1.0; 3], kelvin_rgb);
    Ok(Some(format!(
        "#version 300 es
precision highp float;
in vec2 v_texcoord;
uniform sampler2D tex;
out vec4 fragColor;
void main() {{
    vec4 c = texture(tex, v_texcoord);
    vec3 col = c.rgb * vec3({:.3}, {:.3}, {:.3});
    float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
    col = mix(vec3(l), col, {});
    col = (col - 0.5) * {} + 0.5;
    col = pow(max(col, 0.0), vec3({}));
    col *= {};
    fragColor = vec4(clamp(col, 0.0, 1.0), c.a);
}}
",
        r,
        g,
        b,
        num(s.saturation, 0.0, 4.0),
        num(s.contrast, 0.0, 4.0),
        num(1.0 / s.gamma.clamp(0.1, 10.0), 0.1, 10.0),
        num(s.brightness, 0.05, 2.0),
    )))
}

/// Escribe el shader en `cache` (dos archivos alternos: Hyprland recarga al cambiar la ruta) y
/// devuelve el Lua que lo activa; neutro = lo quita.
fn shader(params: &Value, cache: &Path) -> Result<String> {
    static SLOT: AtomicUsize = AtomicUsize::new(0);
    let path = match shader_source(params)? {
        None => String::new(),
        Some(source) => {
            let slot = SLOT.fetch_add(1, Ordering::Relaxed) % 2;
            let path = cache.join(format!("screen-{slot}.frag"));
            let path = path.to_str().filter(|p| !p.contains(['"', '\\', '\n'])).ok_or("ruta de caché no válida")?;
            let tmp = format!("{path}.tmp");
            fs::create_dir_all(cache)
                .and_then(|()| fs::write(&tmp, source))
                .and_then(|()| fs::rename(&tmp, path))
                .map_err(|_| "no se pudo escribir el shader")?;
            path.to_string()
        }
    };
    Ok(format!(r#"hl.config({{ decoration = {{ screen_shader = "{path}" }} }})"#))
}

pub const METHODS: [&str; 6] = ["input", "monitor", "shader", "look", "double_click", "bar_colors"];

/// Lua de `method`. `touchpads` solo lo usa `input` y `cache` solo `shader`.
pub fn lua(method: &str, params: &Value, touchpads: &[String], cache: &Path) -> Result<String> {
    match method {
        "input" => input(params, touchpads),
        "monitor" => monitor(params),
        "shader" => shader(params, cache),
        "look" => look(params),
        "double_click" => double_click(params),
        "bar_colors" => bar_colors(params),
        _ => Err("método desconocido"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn input_params() -> Value {
        json!({
            "mouse": {"speed": 0.25, "accel": false, "natural": true, "scrollSpeed": 1, "leftHanded": false},
            "touchpad": {"speed": -0.5, "tapToClick": true, "natural": true, "disableWhileTyping": false,
                         "scrollSpeed": 1.5, "clickMethod": "clickfinger"},
            "keyboard": {"layout": "us,vn", "variant": "", "options": "grp:alt_shift_toggle",
                         "repeatRate": 25, "repeatDelay": 600}
        })
    }

    #[test]
    fn input_builds_config_and_skips_odd_device_names() {
        let pads = ["elan-touchpad".to_string(), "x\" }) os.exit() --".to_string()];
        let lua = input(&input_params(), &pads).unwrap();
        assert!(lua.contains(r#"sensitivity = 0.250, accel_profile = "flat""#), "{lua}");
        assert!(lua.contains(r#"kb_layout = "us,vn""#) && lua.contains("clickfinger_behavior = true"));
        assert!(lua.contains(r#"hl.device({ name = "elan-touchpad", sensitivity = -0.500 })"#));
        assert!(!lua.contains("os.exit"));
        let mut bad = input_params();
        bad["keyboard"]["layout"] = json!("us\" })");
        assert!(input(&bad, &[]).is_err());
    }

    #[test]
    fn monitor_positions_and_rejects_injection() {
        let m = |place: &str, scale: f64| {
            monitor(&json!({"output": "eDP-1", "mode": "1920x1080@60.00", "place": place, "scale": scale}))
        };
        assert!(m("left", 1.25).unwrap().contains(r#"position = "auto-left", scale = 1.250 }"#));
        assert!(m("mirror:HDMI-A-1", 0.0).unwrap().contains(r#"scale = "auto", mirror = "HDMI-A-1""#));
        assert!(m("mirror:a\"", 1.0).is_err());
        assert!(m("left\" })", 1.0).is_err());
    }

    #[test]
    fn shader_only_when_something_changes() {
        let p = |t: Option<f64>, b: f64| json!({"temperature": t, "brightness": b, "contrast": 1, "gamma": 1, "saturation": 1});
        assert_eq!(shader_source(&p(None, 1.0)).unwrap(), None);
        assert!(shader_source(&p(None, 0.8)).unwrap().unwrap().contains("col *= 0.800"));
        assert!(shader_source(&p(Some(6600.0), 1.0)).unwrap().unwrap().contains("vec3(1.000, 1.000, 0.9"));
        let [r, g, b] = kelvin_rgb(4000.0);
        assert!(r == 1.0 && g > b && b > 0.5);
    }

    #[test]
    fn hyprbars_values_are_closed_sets() {
        assert!(double_click(&json!({"action": "none"})).unwrap().starts_with("if hl.plugin.hyprbars"));
        assert!(double_click(&json!({"action": "rm"})).is_err());
        let ok = "rgba(11223344)";
        assert!(bar_colors(&json!({"bar": ok, "text": ok, "idle": ok})).is_ok());
        assert!(bar_colors(&json!({"bar": "red\"", "text": ok, "idle": ok})).is_err());
    }
}
