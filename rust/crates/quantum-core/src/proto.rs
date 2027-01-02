//! Protocolo de quantumd: un objeto JSON por línea. Documentado en rust/PROTOCOL.md.

/// Temas que atiende quantumd. quantumctl reenvía cualquier otro destino a `qs ipc`.
pub const TOPICS: [&str; 16] = [
    "daemon",
    "claude-usage",
    "sysinfo",
    "sysinfo-detail",
    "activity",
    "browser",
    "settings",
    "theme",
    "updates",
    "weather",
    "health",
    "info",
    "hypr",
    "guard",
    "record",
    "backup",
];

use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const VERSION: u64 = 1;
/// Una petición más larga cierra la conexión.
pub const MAX_REQUEST: usize = 1024 * 1024;

/// Del cliente al daemon.
#[derive(Serialize, Deserialize, Debug, PartialEq)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum Request {
    Subscribe {
        topic: String,
    },
    Unsubscribe {
        topic: String,
    },
    Call {
        id: u64,
        topic: String,
        method: String,
        #[serde(default)]
        params: Value,
    },
}

/// Del daemon al cliente.
#[derive(Serialize, Deserialize, Debug, PartialEq)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum Reply {
    /// Primera línea de cada conexión.
    Hello {
        server: String,
    },
    /// Estado completo del tema.
    Event {
        topic: String,
        data: Value,
    },
    Result {
        id: u64,
        data: Value,
    },
    Error(Error),
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Clone)]
pub struct Error {
    pub code: Code,
    pub message: String,
    /// La llamada que falló.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<u64>,
    /// El tema afectado.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub topic: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Clone, Copy)]
#[serde(rename_all = "kebab-case")]
pub enum Code {
    BadRequest,
    BadVersion,
    UnknownTopic,
    UnknownMethod,
    BadParams,
    /// Demasiadas llamadas o clientes a la vez.
    Busy,
    /// El módulo falló durante una llamada.
    Failed,
    /// El módulo dejó de publicar; la suscripción ya no existe.
    Stopped,
}

impl Error {
    pub fn new(code: Code, message: impl Into<String>) -> Self {
        Error { code, message: message.into(), id: None, topic: None }
    }

    pub fn id(mut self, id: u64) -> Self {
        self.id = Some(id);
        self
    }

    pub fn topic(mut self, topic: &str) -> Self {
        self.topic = Some(topic.to_string());
        self
    }
}

#[derive(Serialize)]
struct Envelope<'a, T> {
    v: u64,
    #[serde(flatten)]
    msg: &'a T,
}

/// La línea, con su salto final.
pub fn encode<T: Serialize>(msg: &T) -> String {
    let mut line = serde_json::to_string(&Envelope { v: VERSION, msg }).unwrap_or_default();
    line.push('\n');
    line
}

fn decode<T: for<'a> Deserialize<'a>>(line: &[u8]) -> Result<T, Error> {
    let value: Value = serde_json::from_slice(line).map_err(|e| Error::new(Code::BadRequest, format!("JSON: {e}")))?;
    let with_id = |mut e: Error| {
        e.id = value.get("id").and_then(Value::as_u64);
        e
    };
    if value.get("v").and_then(Value::as_u64) != Some(VERSION) {
        return Err(with_id(Error::new(Code::BadVersion, format!("se espera \"v\": {VERSION}"))));
    }
    T::deserialize(&value).map_err(|e| with_id(Error::new(Code::BadRequest, e.to_string())))
}

pub fn decode_request(line: &[u8]) -> Result<Request, Error> {
    decode(line)
}

pub fn decode_reply(line: &[u8]) -> Result<Reply, Error> {
    decode(line)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn requests_round_trip() {
        for r in [
            Request::Subscribe { topic: "sysinfo".into() },
            Request::Unsubscribe { topic: "sysinfo".into() },
            Request::Call { id: 7, topic: "wifi".into(), method: "scan".into(), params: json!({"a": "é\n"}) },
        ] {
            let line = encode(&r);
            assert_eq!(line.matches('\n').count(), 1);
            assert_eq!(decode_request(line.as_bytes()), Ok(r));
        }
    }

    #[test]
    fn replies_round_trip() {
        for r in [
            Reply::Hello { server: "0.1.0".into() },
            Reply::Event { topic: "t".into(), data: json!({"n": 1.5}) },
            Reply::Result { id: 1, data: Value::Null },
            Reply::Error(Error::new(Code::UnknownMethod, "x").id(3).topic("t")),
        ] {
            assert_eq!(decode_reply(encode(&r).as_bytes()), Ok(r));
        }
    }

    #[test]
    fn wire_format() {
        let sub = decode_request(br#"{"v":1,"type":"subscribe","topic":"daemon"}"#);
        assert_eq!(sub, Ok(Request::Subscribe { topic: "daemon".into() }));
        let call = decode_request(br#"{"v":1,"type":"call","id":1,"topic":"a","method":"b","extra":0}"#);
        assert!(matches!(call, Ok(Request::Call { params: Value::Null, .. })));
        assert_eq!(
            encode(&Reply::Error(Error::new(Code::BadRequest, "x"))),
            "{\"v\":1,\"type\":\"error\",\"code\":\"bad-request\",\"message\":\"x\"}\n"
        );
    }

    #[test]
    fn rejects_bad_input() {
        let code = |s: &str| decode_request(s.as_bytes()).unwrap_err();
        assert_eq!(code("{").code, Code::BadRequest);
        assert_eq!(code("[]").code, Code::BadVersion);
        assert_eq!(code(r#"{"type":"subscribe","topic":"a"}"#).code, Code::BadVersion);
        let e = code(r#"{"v":2,"type":"call","id":9,"topic":"a","method":"b"}"#);
        assert_eq!((e.code, e.id), (Code::BadVersion, Some(9)));
        assert_eq!(code(r#"{"v":1,"type":"otro"}"#).code, Code::BadRequest);
        assert_eq!(code(r#"{"v":1,"type":"call","id":-1,"topic":"a","method":"b"}"#).code, Code::BadRequest);
    }
}
