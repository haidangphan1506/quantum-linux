//! Cliente de línea de órdenes de quantumd.
//!
//!   quantumctl call <tema> <método> [parámetros en JSON]
//!   quantumctl call <destino> <función> [argumentos]   lo que aún vive en QML: `qs ipc call`
//!   quantumctl watch <tema>        una línea JSON por cada cambio
//!
//! La configuración de Quickshell es «caelestia»; QS_CONFIG la cambia.

use quantum_core::paths;
use quantum_core::proto::{self, Reply, Request};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::os::unix::process::CommandExt;
use std::process::{Command, ExitCode};

const USAGE: &str = "uso: quantumctl call <destino> <método> [argumentos] | watch <tema>";

/// `qs ipc call` para un destino que sigue en el shell. Los argumentos van tal cual, sin shell.
fn qs_ipc(config: &str, args: &[&str]) -> Command {
    let mut command = Command::new("qs");
    command.args(["-c", config, "ipc", "call"]).args(args);
    command
}

/// Sustituye este proceso por qs: su salida y su código de salida llegan intactos.
fn forward(args: &[&str]) -> ExitCode {
    let config = std::env::var("QS_CONFIG").ok().filter(|c| !c.is_empty()).unwrap_or_else(|| "caelestia".into());
    let error = qs_ipc(&config, args).exec();
    eprintln!("quantumctl: qs: {error}");
    ExitCode::FAILURE
}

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
    if let ["call", target, _, ..] = args[..] {
        if !proto::TOPICS.contains(&target) {
            return forward(&args[1..]);
        }
    }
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn forwards_arguments_untouched() {
        let command = qs_ipc("quantum", &["shell", "open", "a b; $(x)"]);
        let args: Vec<_> = command.get_args().collect();
        assert_eq!(command.get_program(), "qs");
        assert_eq!(args, ["-c", "quantum", "ipc", "call", "shell", "open", "a b; $(x)"]);
    }
}
