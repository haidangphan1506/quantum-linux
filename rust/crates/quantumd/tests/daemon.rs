//! El binario de verdad, con un HOME inventado y su propio socket.

use quantum_core::proto::{self, Reply, Request};
use serde_json::{json, Value};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::process::{Child, Command};
use std::thread::sleep;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

struct Daemon {
    dir: PathBuf,
    child: Child,
}

impl Daemon {
    fn command(dir: &PathBuf) -> Command {
        let mut c = Command::new(env!("CARGO_BIN_EXE_quantumd"));
        c.env("HOME", dir)
            .env("QUANTUMD_SOCKET", dir.join("d.sock"))
            .env_remove("CLAUDE_CONFIG_DIR")
            .env_remove("XDG_STATE_HOME");
        c
    }

    fn connect(&self) -> BufReader<UnixStream> {
        for _ in 0..200 {
            if let Ok(s) = UnixStream::connect(self.dir.join("d.sock")) {
                s.set_read_timeout(Some(Duration::from_secs(8))).unwrap();
                return BufReader::new(s);
            }
            sleep(Duration::from_millis(10));
        }
        panic!("quantumd no arranca");
    }
}

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn next(c: &mut BufReader<UnixStream>) -> Reply {
    let mut line = Vec::new();
    c.read_until(b'\n', &mut line).unwrap();
    proto::decode_reply(&line).unwrap()
}

fn event(c: &mut BufReader<UnixStream>, want: &str) -> Value {
    match next(c) {
        Reply::Event { topic, data } if topic == want => data,
        r => panic!("se esperaba «{want}»: {r:?}"),
    }
}

fn message(id: &str, output: u64) -> String {
    json!({"type": "assistant", "timestamp": "2026-01-01T00:00:00Z", "cwd": "/home/demo/x",
           "message": {"id": id, "model": "claude-opus-4-5", "usage": {"input_tokens": 1, "output_tokens": output}, "content": []}})
    .to_string()
        + "\n"
}

#[test]
fn claude_topics_and_shutdown() {
    let dir = std::env::temp_dir().join(format!("quantumd-e2e-{}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    let state = dir.join(".local/state/quantum/claude");
    let log = dir.join(".claude/projects/p/s.jsonl");
    fs::create_dir_all(log.parent().unwrap()).unwrap();
    fs::create_dir_all(&state).unwrap();
    // límites recién consultados: no se llama a la API
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs();
    fs::write(state.join("api-usage.cache"), json!({"tried": now}).to_string()).unwrap();
    fs::write(&log, message("a", 10)).unwrap();

    let mut d = Daemon { child: Daemon::command(&dir).spawn().unwrap(), dir: dir.clone() };
    let mut c = d.connect();
    assert!(matches!(next(&mut c), Reply::Hello { .. }));
    assert_eq!(fs::metadata(dir.join("d.sock")).unwrap().permissions().mode() & 0o777, 0o600);
    assert!(!Daemon::command(&dir).status().unwrap().success(), "dos daemons a la vez");

    c.get_mut().write_all(proto::encode(&Request::Subscribe { topic: "claude-usage".into() }).as_bytes()).unwrap();
    let usage = event(&mut c, "claude-usage");
    assert!(usage["week"]["tokens"].is_u64() && usage.get("updated").is_none() && usage["cache"].get("left").is_none());

    c.get_mut().write_all(proto::encode(&Request::Subscribe { topic: "agenthq".into() }).as_bytes()).unwrap();
    assert_eq!(event(&mut c, "agenthq")["totals"]["tokens"]["total"], 11);
    let mut f = fs::OpenOptions::new().append(true).open(&log).unwrap();
    f.write_all(message("b", 20).as_bytes()).unwrap();
    assert_eq!(event(&mut c, "agenthq")["totals"]["tokens"]["total"], 32); // solo lo añadido, al cabo de 2 s

    let kill = Command::new("kill").arg(d.child.id().to_string()).status().unwrap();
    assert!(kill.success() && d.child.wait().unwrap().success());
    assert!(!dir.join("d.sock").exists());
    assert!(state.join("log-usage.cache").exists()); // guardado al parar
}
