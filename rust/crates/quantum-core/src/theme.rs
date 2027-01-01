//! Colores de la interfaz: el mismo cálculo que services/Theme.qml, sobre colors.json de
//! quantum-theme y, sin ese archivo, la paleta de fábrica de cada modo. Los valores se comprueban
//! contra el propio Qt en tools/theme-ref (expected.jsonl): mismas entradas, mismo texto de salida.

use serde_json::{json, Map, Value};

/// Color RGBA con componentes de 0 a 1, como `color` de QML.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rgba {
    pub r: f64,
    pub g: f64,
    pub b: f64,
    pub a: f64,
}

impl Rgba {
    pub fn new(r: f64, g: f64, b: f64, a: f64) -> Rgba {
        Rgba { r: r.clamp(0.0, 1.0), g: g.clamp(0.0, 1.0), b: b.clamp(0.0, 1.0), a: a.clamp(0.0, 1.0) }
    }

    /// Color de fábrica (literal fijo de Theme.qml). Pánico solo con una constante mal escrita.
    pub fn hex(text: &str) -> Rgba {
        Rgba::parse(text).unwrap_or_else(|| panic!("color fijo inválido: {text}"))
    }

    /// «#rgb», «#rrggbb» o «#aarrggbb», como los acepta QML. Otra cosa: None.
    pub fn parse(text: &str) -> Option<Rgba> {
        let hex = text.strip_prefix('#')?;
        let digits: Vec<u8> = hex.chars().map(|c| c.to_digit(16).map(|d| d as u8)).collect::<Option<_>>()?;
        let (a, r, g, b) = match digits.len() {
            3 => (255, digits[0] * 17, digits[1] * 17, digits[2] * 17),
            6 => (255, byte(&digits[0..2]), byte(&digits[2..4]), byte(&digits[4..6])),
            8 => (byte(&digits[0..2]), byte(&digits[2..4]), byte(&digits[4..6]), byte(&digits[6..8])),
            _ => return None,
        };
        let unit = |v: u8| f64::from(v) / 255.0;
        Some(Rgba::new(unit(r), unit(g), unit(b), unit(a)))
    }

    /// El mismo color con otra opacidad (`alpha(base, a)` en Theme.qml).
    pub fn alpha(self, a: f64) -> Rgba {
        Rgba::new(self.r, self.g, self.b, a)
    }

    /// Qt.lighter(color, factor): sube el brillo en HSV; lo que pasa de 1 resta saturación.
    pub fn lighter(self, factor: f64) -> Rgba {
        if factor <= 0.0 {
            return self;
        }
        let (h, s, v) = to_hsv(self);
        let mut value = v * factor;
        let mut sat = s;
        if value > 1.0 {
            sat = (sat - (value - 1.0)).max(0.0);
            value = 1.0;
        }
        let (r, g, b) = from_hsv(h, sat, value);
        Rgba::new(r, g, b, self.a)
    }

    /// Qt.tint(base, over): mezcla `over` encima de `self` según la opacidad de `over`.
    /// Conserva la opacidad de la base.
    pub fn tint(self, over: Rgba) -> Rgba {
        let mix = |base: f64, top: f64| (top * 255.0 * over.a + base * 255.0 * (1.0 - over.a)).round() / 255.0;
        Rgba::new(mix(self.r, over.r), mix(self.g, over.g), mix(self.b, over.b), self.a)
    }

    /// Texto como QML: «#rrggbb» si es opaco, si no «#aarrggbb».
    pub fn to_qml(self) -> String {
        let ch = |v: f64| (v * 255.0).round() as u8;
        if self.a >= 1.0 {
            format!("#{:02x}{:02x}{:02x}", ch(self.r), ch(self.g), ch(self.b))
        } else {
            format!("#{:02x}{:02x}{:02x}{:02x}", ch(self.a), ch(self.r), ch(self.g), ch(self.b))
        }
    }
}

fn byte(pair: &[u8]) -> u8 {
    pair[0] * 16 + pair[1]
}

fn to_hsv(c: Rgba) -> (f64, f64, f64) {
    let max = c.r.max(c.g).max(c.b);
    let min = c.r.min(c.g).min(c.b);
    let d = max - min;
    let v = max;
    let s = if max == 0.0 { 0.0 } else { d / max };
    let h = if d == 0.0 {
        0.0
    } else if max == c.r {
        ((c.g - c.b) / d).rem_euclid(6.0)
    } else if max == c.g {
        (c.b - c.r) / d + 2.0
    } else {
        (c.r - c.g) / d + 4.0
    };
    (h * 60.0, s, v)
}

fn from_hsv(h: f64, s: f64, v: f64) -> (f64, f64, f64) {
    let c = v * s;
    let x = c * (1.0 - ((h / 60.0).rem_euclid(2.0) - 1.0).abs());
    let m = v - c;
    let (r, g, b) = match (h / 60.0) as u8 % 6 {
        0 => (c, x, 0.0),
        1 => (x, c, 0.0),
        2 => (0.0, c, x),
        3 => (0.0, x, c),
        4 => (x, 0.0, c),
        _ => (c, 0.0, x),
    };
    (r + m, g + m, b + m)
}

/// Entradas de la paleta: colors.json (`c`), el modo y el acento de los ajustes, y si hay vidrio.
pub struct Inputs<'a> {
    pub colors: &'a Value,
    pub mode: &'a str,
    pub accent: &'a str,
    pub liquid: bool,
    pub blur: bool,
}

/// Paleta completa como `{ "dark": bool, "colors": { nombre: texto } }`: los nombres son los de
/// las propiedades de services/Theme.qml.
pub fn palette(input: &Inputs) -> Value {
    let c = input.colors;
    let dark = c.get("mode").and_then(Value::as_str).unwrap_or(input.mode) != "light";
    let pick = |d: &str, l: &str| Rgba::hex(if dark { d } else { l });
    // colors.json (c[name]) o el valor de fábrica del modo
    let token = |key: &str| c.get(key).and_then(Value::as_str).and_then(Rgba::parse);
    let col = |key: &str, d: &str, l: &str| token(key).unwrap_or_else(|| pick(d, l));

    let accent = Rgba::parse(input.accent).unwrap_or(Rgba::hex("#007aff"));
    let frosted = input.liquid && input.blur;
    let surface = col("surface", "#1c1c1e", "#f5f5f7");
    let fg = col("on_surface", "#f5f5f7", "#1d1d1f");
    let primary = token("primary").unwrap_or(if dark { accent.lighter(1.18) } else { accent });
    let secondary = token("secondary_container").unwrap_or(surface.tint(accent.alpha(0.22)));

    let colors = [
        ("surface", surface),
        ("surfaceLow", col("surface_container_low", "#232325", "#f0f0f2")),
        ("surfaceContainer", col("surface_container", "#2c2c2e", "#ebebed")),
        ("surfaceHigh", col("surface_container_high", "#3a3a3c", "#e5e5e7")),
        ("surfaceHighest", col("surface_container_highest", "#48484a", "#dcdcde")),
        ("fg", fg),
        ("fgMuted", col("on_surface_variant", "#a1a1a6", "#6e6e73")),
        ("outline", col("outline", "#8e8e93", "#8e8e93")),
        ("outlineVariant", col("outline_variant", "#3a3a3c", "#d1d1d6")),
        ("scrim", col("scrim", "#000000", "#000000")),
        ("accent", accent),
        ("primary", primary),
        ("primaryFg", token("on_primary").unwrap_or(Rgba::hex("#ffffff"))),
        ("primaryContainer", token("primary_container").unwrap_or(accent)),
        ("primaryContainerFg", token("on_primary_container").unwrap_or(Rgba::hex("#ffffff"))),
        ("secondaryContainer", secondary),
        ("secondaryContainerFg", token("on_secondary_container").unwrap_or(fg)),
        ("tertiary", col("tertiary", "#ffb340", "#c76a00")),
        ("error", col("error", "#ff6961", "#d70015")),
        ("success", col("success", "#30d158", "#248a3d")),
        ("macGreen", pick("#30d158", "#34c759")),
        ("macOrange", pick("#ff9f0a", "#ff9500")),
        ("macRed", pick("#ff453a", "#ff3b30")),
        ("macBlue", pick("#0a84ff", "#007aff")),
        (
            "popover",
            pick_liquid(
                dark,
                input.liquid,
                (0.17, 0.17, 0.18, 0.62),
                (0.97, 0.97, 0.98, 0.58),
                (0.17, 0.17, 0.18, 0.92),
                (0.96, 0.96, 0.97, 0.92),
            ),
        ),
        (
            "popoverBorder",
            pick_liquid(
                dark,
                input.liquid,
                (1.0, 1.0, 1.0, 0.16),
                (1.0, 1.0, 1.0, 0.6),
                (1.0, 1.0, 1.0, 0.14),
                (0.0, 0.0, 0.0, 0.12),
            ),
        ),
        ("popoverCard", rgba_if(dark, (1.0, 1.0, 1.0, 0.07), (1.0, 1.0, 1.0, 0.7))),
        ("popoverCardBorder", rgba_if(dark, (1.0, 1.0, 1.0, 0.06), (0.0, 0.0, 0.0, 0.06))),
        ("errorFg", col("on_error", "#ffffff", "#ffffff")),
        (
            "glassPanel",
            surface.alpha(match (frosted, dark) {
                (true, true) => 0.42,
                (true, false) => 0.38,
                (false, true) => 0.82,
                (false, false) => 0.85,
            }),
        ),
        (
            "barTint",
            surface.alpha(match (frosted, dark) {
                (true, true) => 0.34,
                (true, false) => 0.48,
                (false, true) => 0.85,
                (false, false) => 0.88,
            }),
        ),
        (
            "dockTint",
            if frosted {
                rgba_if(dark, (0.14, 0.14, 0.17, 0.26), (1.0, 1.0, 1.0, 0.22))
            } else {
                surface.alpha(if dark { 0.8 } else { 0.82 })
            },
        ),
        ("glassTile", rgba_if(dark, (1.0, 1.0, 1.0, 0.08), (1.0, 1.0, 1.0, 0.5))),
        ("glassTileHover", rgba_if(dark, (1.0, 1.0, 1.0, 0.14), (1.0, 1.0, 1.0, 0.68))),
        ("glassBorder", rgba_if(dark, (1.0, 1.0, 1.0, 0.12), (1.0, 1.0, 1.0, 0.55))),
    ];

    let mut out = Map::new();
    for (name, color) in colors {
        out.insert(name.into(), json!(color.to_qml()));
    }
    json!({ "dark": dark, "colors": out })
}

fn rgba_if(dark: bool, d: Quad, l: Quad) -> Rgba {
    let (r, g, b, a) = if dark { d } else { l };
    Rgba::new(r, g, b, a)
}

/// Como `liquid ? (dark ? dl : ll) : (dark ? dn : ln)` en Theme.qml.
fn pick_liquid(dark: bool, liquid: bool, dl: Quad, ll: Quad, dn: Quad, ln: Quad) -> Rgba {
    let quad = match (liquid, dark) {
        (true, true) => dl,
        (true, false) => ll,
        (false, true) => dn,
        (false, false) => ln,
    };
    Rgba::new(quad.0, quad.1, quad.2, quad.3)
}

type Quad = (f64, f64, f64, f64);

#[cfg(test)]
mod tests {
    use super::*;

    fn run(line: &Value) -> Value {
        let input = &line["input"];
        palette(&Inputs {
            colors: &input["c"],
            mode: input["mode"].as_str().unwrap(),
            accent: input["accent"].as_str().unwrap(),
            liquid: input["liquid"].as_bool().unwrap(),
            blur: input["blur"].as_bool().unwrap(),
        })
    }

    /// Los escenarios de tools/theme-ref/expected.jsonl salen de Qt (services/Theme.qml).
    #[test]
    fn matches_qt_reference() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../tools/theme-ref/expected.jsonl");
        let text = std::fs::read_to_string(path).unwrap();
        let mut n = 0;
        for line in text.lines().filter(|l| !l.trim().is_empty()) {
            let want: Value = serde_json::from_str(line).unwrap();
            let got = run(&want);
            let name = want["name"].as_str().unwrap();
            assert_eq!(got["dark"], want["dark"], "{name}: modo");
            for (key, expect) in want["colors"].as_object().unwrap() {
                assert_eq!(got["colors"][key], *expect, "{name}: {key}");
            }
            n += 1;
        }
        assert!(n >= 6);
    }

    #[test]
    fn parses_qml_color_strings() {
        assert_eq!(Rgba::parse("#fff").unwrap().to_qml(), "#ffffff");
        assert_eq!(Rgba::parse("#80112233").unwrap().to_qml(), "#80112233");
        assert_eq!(Rgba::parse("6a5cff"), None);
        assert_eq!(Rgba::parse("#12345"), None);
        assert_eq!(Rgba::parse("#zzzzzz"), None);
    }

    #[test]
    fn colors_json_wins_and_bad_values_fall_back() {
        let c = json!({ "surface": "rojo", "primary": "#8ab4ff" });
        let p = palette(&Inputs { colors: &c, mode: "light", accent: "", liquid: true, blur: true });
        assert_eq!(p["dark"], json!(false));
        assert_eq!(p["colors"]["surface"], json!("#f5f5f7"), "valor inválido: de fábrica");
        assert_eq!(p["colors"]["primary"], json!("#8ab4ff"));
        assert_eq!(p["colors"]["accent"], json!("#007aff"), "acento vacío: azul de fábrica");
    }
}
