//! Cliente de línea de órdenes de quantumd.
//!
//!   quantumctl call <tema> <método> [parámetros en JSON]
//!   quantumctl watch <tema>        una línea JSON por cada cambio

use quantum_core::paths;
use quantum_core::proto::{self, Reply, Request};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::process::ExitCode;

const USAGE: &str = "uso: quantumctl call <tema> <método> [JSON] | watch <tema>";

fn run(request: &Request) -> Result<(), String> {
    let path = paths::daemon_socket().ok_or("falta XDG_RUNTIME_DIR")?;
    let mut stream = UnixStream::connect(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    stream.write_all(proto::encode(request).as_bytes()).map_err(|e| e.to_string())?;
    for line in BufReader::new(stream).split(b'\n') {
        let line = line.map_err(|e| e.to_string())?;
        match proto::decode_reply(&line).map_err(|e| e.message)? {
            Reply::Hello { .. } => {}
            Reply::Event { data, .. } => {
                if writeln!(std::io::stdout(), "{data}").is_err() {
                    return Ok(()); // p. ej. «| head»
                }
            }
            Reply::Result { data, .. } => {
                let _ = writeln!(std::io::stdout(), "{data}");
                return Ok(());
            }
            Reply::Error(e) => return Err(e.message),
        }
    }
    Err("quantumd cerró la conexión".into())
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let request = match args[..] {
        ["watch", topic] => Request::Subscribe { topic: topic.into() },
        ["call", topic, method, ref rest @ ..] if rest.len() <= 1 => {
            match serde_json::from_str(rest.first().unwrap_or(&"null")) {
                Ok(params) => Request::Call { id: 1, topic: topic.into(), method: method.into(), params },
                Err(e) => {
                    eprintln!("quantumctl: parámetros: {e}");
                    return ExitCode::from(2);
                }
            }
        }
        _ => {
            eprintln!("{USAGE}");
            return ExitCode::from(2);
        }
    };
    match run(&request) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("quantumctl: {e}");
            ExitCode::FAILURE
        }
    }
}
