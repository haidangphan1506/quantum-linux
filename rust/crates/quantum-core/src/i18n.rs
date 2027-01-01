//! Tabla de traducciones que comparten QML y Rust: i18n/strings.json, con la forma
//! {"en": {"<español original>": "<inglés>"}, "vi": {...}}. Las claves son el texto español del código.

use serde_json::{Map, Value};

pub struct Tables {
    en: Map<String, Value>,
    vi: Map<String, Value>,
}

impl Tables {
    pub fn parse(text: &str) -> Option<Tables> {
        let root: Value = serde_json::from_str(text).ok()?;
        let table = |lang: &str| root.get(lang)?.as_object().cloned();
        Some(Tables { en: table("en")?, vi: table("vi")? })
    }

    /// Texto en `lang` ("en" o "vi"). Sin traducción, el texto original.
    pub fn t<'a>(&'a self, lang: &str, key: &'a str) -> &'a str {
        let table = if lang == "en" { &self.en } else { &self.vi };
        table.get(key).and_then(Value::as_str).unwrap_or(key)
    }

    /// Claves que están en un idioma y faltan en el otro. Debe quedar vacío.
    /// (Un texto vacío es otro problema: no lo mira esta función.)
    pub fn missing(&self) -> Vec<String> {
        let mut out = Vec::new();
        for (name, this, other) in [("en", &self.en, &self.vi), ("vi", &self.vi, &self.en)] {
            for key in this.keys().filter(|k| !other.contains_key(*k)) {
                out.push(format!("{name}: falta en el otro idioma: {key}"));
            }
        }
        out
    }

    pub fn len(&self) -> (usize, usize) {
        (self.en.len(), self.vi.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn real() -> Tables {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../i18n/strings.json");
        Tables::parse(&std::fs::read_to_string(path).unwrap()).expect("strings.json válido")
    }

    #[test]
    fn both_languages_have_the_same_keys() {
        let t = real();
        assert_eq!(t.missing(), Vec::<String>::new());
        let (en, vi) = t.len();
        assert_eq!(en, vi);
        assert!(en > 1500, "la tabla perdió claves: {en}");
    }

    #[test]
    fn reports_missing_keys() {
        let t = Tables::parse(r#"{"en":{"Hola":"Hi","Adiós":"Bye"},"vi":{"Hola":"Chào","Sí":"Vâng"}}"#).unwrap();
        assert_eq!(
            t.missing(),
            vec!["en: falta en el otro idioma: Adiós".to_string(), "vi: falta en el otro idioma: Sí".to_string()]
        );
    }

    #[test]
    fn falls_back_to_the_original_text() {
        let t = Tables::parse(r#"{"en":{"Hola":"Hi"},"vi":{"Hola":"Chào"}}"#).unwrap();
        assert_eq!(t.t("en", "Hola"), "Hi");
        assert_eq!(t.t("vi", "Hola"), "Chào");
        assert_eq!(t.t("en", "Nuevo"), "Nuevo");
        assert!(Tables::parse(r#"{"en":{}}"#).is_none(), "falta vi");
    }

    #[test]
    fn values_the_qml_shows() {
        let t = real();
        // workspace (Overview, Launchpad) y tipo de máquina (FetchCard) tienen claves separadas
        assert_eq!(t.t("vi", "Escritorio"), "Màn hình");
        assert_eq!(t.t("vi", "PC de escritorio"), "Máy để bàn");
        // Updates.qml: I18n.t("Hay ") + n + I18n.t(" actualizaciones")
        assert_eq!(format!("{}3{}", t.t("vi", "Hay "), t.t("vi", " actualizaciones")), "Có 3 bản cập nhật");
        assert_eq!(format!("{}3{}", t.t("en", "Hay "), t.t("en", " actualizaciones")), "There are 3 updates");
    }
}
