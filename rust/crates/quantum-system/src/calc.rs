//! Calculadora y conversor de unidades de Spotlight (antes modules/launcher/calc.js, que corría en
//! el hilo de la UI). Analizador propio, sin eval. Los números se escriben como los escribe JS
//! (String(parseFloat(x.toPrecision(12)))), para que el resultado sea el mismo que antes.

use regex::Regex;
use std::sync::OnceLock;

/// Texto del resultado para una consulta: primero conversión («10 km to mi»), luego cálculo.
pub fn compute(query: &str) -> Option<String> {
    convert(query).or_else(|| evaluate(query))
}

/// Número como lo escribe JS (String(n)): notación exponencial fuera de [1e-7, 1e21).
fn js_num(x: f64) -> String {
    if x == 0.0 {
        return "0".into();
    }
    let sci = format!("{:e}", x.abs());
    let (mant, exp) = sci.split_once('e').unwrap_or((&sci, "0"));
    let digits: String = mant.chars().filter(|c| *c != '.').collect();
    let e: i32 = exp.parse().unwrap_or(0);
    let k = digits.len() as i32;
    let n = e + 1;
    let body = if k <= n && n <= 21 {
        format!("{digits}{}", "0".repeat((n - k) as usize))
    } else if 0 < n && n <= 21 {
        format!("{}.{}", &digits[..n as usize], &digits[n as usize..])
    } else if -6 < n && n <= 0 {
        format!("0.{}{digits}", "0".repeat((-n) as usize))
    } else {
        let m = n - 1;
        let sign = if m < 0 { '-' } else { '+' };
        let rest = if k > 1 { format!(".{}", &digits[1..]) } else { String::new() };
        format!("{}{rest}e{sign}{}", &digits[..1], m.abs())
    };
    if x < 0.0 {
        format!("-{body}")
    } else {
        body
    }
}

/// x.toPrecision(p) leído otra vez como número.
fn to_prec(x: f64, p: usize) -> f64 {
    format!("{:.*e}", p - 1, x).parse().unwrap_or(x)
}

/// Igual que `format` de calc.js: parseFloat(n.toPrecision(12)) escrito como JS.
fn format(n: f64) -> String {
    js_num(to_prec(n, 12))
}

/// Math.round de JS (los .5 van hacia +∞).
fn js_round(x: f64) -> f64 {
    (x + 0.5).floor()
}

struct Parser {
    s: Vec<u8>,
    i: usize,
}

impl Parser {
    /// Carácter en la posición p, 0 si no hay (como charAt de JS dentro del texto).
    fn at(&self, p: usize) -> u8 {
        self.s.get(p).copied().unwrap_or(0)
    }

    fn peek(&self) -> u8 {
        self.at(self.i)
    }

    /// ¿Sigue un número o un paréntesis? (así «%» es resto y no porcentaje)
    fn operand_follows(&self) -> bool {
        let c = self.at(self.i + 1);
        c.is_ascii_digit() || c == b'('
    }

    fn expr(&mut self) -> Result<f64, ()> {
        let mut v = self.term()?;
        while matches!(self.peek(), b'+' | b'-') {
            let op = self.peek();
            self.i += 1;
            let r = self.term()?;
            v = if op == b'+' { v + r } else { v - r };
        }
        Ok(v)
    }

    fn term(&mut self) -> Result<f64, ()> {
        let mut v = self.unary()?;
        loop {
            let c = self.peek();
            let is_mod = c == b'%' && self.operand_follows();
            if !(c == b'*' || c == b'/' || is_mod) {
                break;
            }
            self.i += 1;
            let r = self.unary()?;
            v = match c {
                b'*' => v * r,
                b'/' => v / r,
                _ => v % r,
            };
        }
        Ok(v)
    }

    fn unary(&mut self) -> Result<f64, ()> {
        match self.peek() {
            b'-' => {
                self.i += 1;
                Ok(-self.unary()?)
            }
            b'+' => {
                self.i += 1;
                self.unary()
            }
            _ => {
                let mut v = self.postfix()?;
                if self.peek() == b'^' {
                    self.i += 1;
                    v = v.powf(self.unary()?);
                }
                Ok(v)
            }
        }
    }

    fn postfix(&mut self) -> Result<f64, ()> {
        let mut v = self.atom()?;
        // «50%» = 0.5 (si detrás no viene un número, que sería el resto)
        while self.peek() == b'%' && !self.operand_follows() {
            self.i += 1;
            v /= 100.0;
        }
        Ok(v)
    }

    /// Número de la forma `[0-9]*\.?[0-9]+(e[-+]?[0-9]+)?`, sin mirar más allá: su longitud o None.
    fn number_len(&self) -> Option<usize> {
        let rest = &self.s[self.i..];
        let digits = |from: usize| rest[from..].iter().take_while(|c| c.is_ascii_digit()).count();
        let int = digits(0);
        let mut end = int;
        if rest.get(int) == Some(&b'.') {
            let frac = digits(int + 1);
            if frac > 0 {
                end = int + 1 + frac;
            }
        }
        if end == 0 || (int == 0 && end == int) {
            return None;
        }
        if matches!(rest.get(end), Some(b'e' | b'E')) {
            let mut j = end + 1;
            if matches!(rest.get(j), Some(b'+' | b'-')) {
                j += 1;
            }
            let ex = digits(j);
            if ex > 0 {
                end = j + ex;
            }
        }
        Some(end)
    }

    fn atom(&mut self) -> Result<f64, ()> {
        if let Some(len) = self.number_len() {
            let text = std::str::from_utf8(&self.s[self.i..self.i + len]).map_err(|_| ())?;
            let v: f64 = text.parse().map_err(|_| ())?;
            self.i += len;
            return Ok(v);
        }
        if self.peek() == b'(' {
            self.i += 1;
            let v = self.expr()?;
            if self.peek() != b')' {
                return Err(());
            }
            self.i += 1;
            return Ok(v);
        }
        let start = self.i;
        while self.peek().is_ascii_alphabetic() {
            self.i += 1;
        }
        if self.i == start {
            return Err(());
        }
        let name = String::from_utf8_lossy(&self.s[start..self.i]).to_ascii_lowercase();
        match name.as_str() {
            "pi" => Ok(std::f64::consts::PI),
            "e" => Ok(std::f64::consts::E),
            "sqrt" | "abs" | "sin" | "cos" | "tan" | "ln" | "log" | "round" if self.peek() == b'(' => {
                let x = self.atom()?;
                Ok(match name.as_str() {
                    "sqrt" => x.sqrt(),
                    "abs" => x.abs(),
                    "sin" => x.sin(),
                    "cos" => x.cos(),
                    "tan" => x.tan(),
                    "ln" => x.ln(),
                    "log" => x.ln() / std::f64::consts::LN_10,
                    _ => js_round(x),
                })
            }
            _ => Err(()),
        }
    }
}

/// Cálculo: «2+3*4», «2^10», «sqrt(16)», «50%», «10 % 3». None si no es una expresión válida.
pub fn evaluate(src: &str) -> Option<String> {
    let s: String = src
        .chars()
        .filter(|c| !c.is_whitespace())
        .map(|c| match c {
            '×' => '*',
            '÷' => '/',
            ',' => '.',
            c => c,
        })
        .collect();
    let bare = s.strip_prefix('-').unwrap_or(&s);
    let has_digit = s.bytes().any(|b| b.is_ascii_digit());
    let has_op = bare.bytes().any(|b| b"-+*/^%(".contains(&b));
    let charset = s.bytes().all(|b| b.is_ascii_alphanumeric() || b"+-*/^%().".contains(&b));
    if !has_digit || !has_op || !charset {
        return None;
    }
    let mut p = Parser { s: s.into_bytes(), i: 0 };
    let out = p.expr().ok()?;
    if p.i != p.s.len() || !out.is_finite() {
        return None;
    }
    Some(format(out))
}

/// Unidades por magnitud: factor respecto a la unidad base (en el mismo orden que UNITS de calc.js).
const UNITS: &[(&str, &[(&str, f64)])] = &[
    (
        "length",
        &[
            ("mm", 0.001),
            ("cm", 0.01),
            ("m", 1.0),
            ("km", 1000.0),
            ("in", 0.0254),
            ("ft", 0.3048),
            ("yd", 0.9144),
            ("mi", 1609.344),
        ],
    ),
    ("mass", &[("mg", 1e-6), ("g", 0.001), ("kg", 1.0), ("t", 1000.0), ("oz", 0.028349523125), ("lb", 0.45359237)]),
    (
        "data",
        &[
            ("b", 1.0),
            ("kb", 1e3),
            ("mb", 1e6),
            ("gb", 1e9),
            ("tb", 1e12),
            ("kib", 1024.0),
            ("mib", 1048576.0),
            ("gib", 1073741824.0),
            ("tib", 1099511627776.0),
        ],
    ),
    ("time", &[("ms", 0.001), ("s", 1.0), ("min", 60.0), ("h", 3600.0), ("day", 86400.0), ("week", 604800.0)]),
    ("speed", &[("m/s", 1.0), ("km/h", 1.0 / 3.6), ("mph", 0.44704), ("kn", 0.514444)]),
    ("volume", &[("ml", 0.001), ("l", 1.0), ("gal", 3.785411784), ("cup", 0.2365882365)]),
];

fn factor(table: &[(&str, f64)], unit: &str) -> Option<f64> {
    table.iter().find(|(u, _)| *u == unit).map(|(_, f)| *f)
}

/// «10 km to mi», «72 f in c», «5 kg sang lb», «-5 c a f». None si no es una conversión.
pub fn convert(src: &str) -> Option<String> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"(?i)^\s*(-?[0-9]+(?:[.,][0-9]+)?)\s*°?([a-z/]+)\s+(?:to|in|sang|a|en)\s+°?([a-z/]+)\s*$")
            .expect("regex válida")
    });
    let m = re.captures(src)?;
    let v: f64 = m[1].replace(',', ".").parse().ok()?;
    let from = m[2].to_lowercase();
    let to = m[3].to_lowercase();
    let temp = |u: &str| matches!(u, "c" | "f" | "k");
    if temp(&from) && temp(&to) {
        let c = match from.as_str() {
            "c" => v,
            "f" => (v - 32.0) * 5.0 / 9.0,
            _ => v - 273.15,
        };
        let r = match to.as_str() {
            "c" => c,
            "f" => c * 9.0 / 5.0 + 32.0,
            _ => c + 273.15,
        };
        let suffix = if to == "k" { " K".to_string() } else { format!(" °{}", to.to_uppercase()) };
        return Some(format!("{}{suffix}", format(js_round(r * 100.0) / 100.0)));
    }
    for (_, table) in UNITS {
        if let (Some(f), Some(t)) = (factor(table, &from), factor(table, &to)) {
            return Some(format!("{} {to}", format(to_prec(v * f / t, 8))));
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn evaluates_arithmetic() {
        assert_eq!(evaluate("2+3*4").as_deref(), Some("14"));
        assert_eq!(evaluate("2^10").as_deref(), Some("1024"));
        assert_eq!(evaluate("-2^2").as_deref(), Some("-4"));
        assert_eq!(evaluate("50%").as_deref(), Some("0.5"));
        assert_eq!(evaluate("10 % 3").as_deref(), Some("1"));
        assert_eq!(evaluate("sqrt(16)+1").as_deref(), Some("5"));
        assert_eq!(evaluate("1/3").as_deref(), Some("0.333333333333"));
        assert_eq!(evaluate("2 × 3 ÷ 4").as_deref(), Some("1.5"));
        assert_eq!(evaluate("1,5*2").as_deref(), Some("3"));
    }

    #[test]
    fn rejects_what_is_not_math() {
        assert_eq!(evaluate("hola"), None);
        assert_eq!(evaluate("12"), None);
        assert_eq!(evaluate("1/0"), None);
        assert_eq!(evaluate("sqrt(-1)"), None);
        assert_eq!(evaluate("(2+3"), None);
        assert_eq!(evaluate("2+3)"), None);
        assert_eq!(evaluate("2 3"), None);
    }

    #[test]
    fn converts_units_and_temperatures() {
        assert_eq!(convert("1 kg to lb").as_deref(), Some("2.2046226 lb"));
        assert_eq!(convert("100 c to f").as_deref(), Some("212 °F"));
        assert_eq!(convert("0 c a k").as_deref(), Some("273.15 K"));
        assert_eq!(convert("1 gb in mib").as_deref(), Some("953.67432 mib"));
        assert_eq!(convert("10 km to hola"), None);
        assert_eq!(convert("km to mi"), None);
    }

    #[test]
    fn numbers_print_like_js() {
        assert_eq!(js_num(1e21), "1e+21");
        assert_eq!(js_num(1e-7), "1e-7");
        assert_eq!(js_num(0.000001), "0.000001");
        assert_eq!(js_num(-1.5), "-1.5");
        assert_eq!(js_num(123456789012345680000.0), "123456789012345680000");
    }
}
