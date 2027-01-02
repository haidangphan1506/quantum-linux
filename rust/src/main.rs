//! Backend en Rust de Quantum Shell. La interfaz sigue en QML; cada subcomando
//! sustituye a un script y escribe su resultado como JSON en stdout.

mod files;
mod iwd;
mod settings_pages;
mod statusline;
mod store;

use quantum_claude::claude_usage;
use quantum_core::Sink;
use quantum_system::{activity, idle, sysinfo};
use serde_json::Value;
use std::io::Write;
use std::os::unix::process::parent_id;
use std::time::Duration;

const USAGE: &str =
    "uso: quantum-helper claude-usage [--watch] | sysinfo [detail] | idle | activity | iwd | files | wallpapers | datetime | locale | privacy | keybinds | statusline | store";

/// Lectores residentes sin quantumd: una línea por cada cambio.
struct Stdout {
    parent: u32,
    last: Value,
    closed: bool,
}

impl Stdout {
    fn new() -> Self {
        Stdout { parent: parent_id(), last: Value::Null, closed: false }
    }
}

impl Sink for Stdout {
    fn publish(&mut self, data: Value) {
        if data != self.last {
            let mut out = std::io::stdout().lock();
            self.closed = writeln!(out, "{data}").and_then(|()| out.flush()).is_err();
            self.last = data;
        }
    }

    fn wait(&mut self, time: Duration) -> bool {
        if !self.closed {
            std::thread::sleep(time);
        }
        // si quien lo lanzó se cerró, no dejar el proceso huérfano
        !self.closed && parent_id() == self.parent
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match args[..] {
        ["claude-usage"] => println!("{}", claude_usage::once()),
        ["claude-usage", "--watch"] => claude_usage::watch(&mut Stdout::new()),
        ["sysinfo"] => sysinfo::watch(&mut Stdout::new()),
        ["sysinfo", "detail"] => sysinfo::watch_detail(&mut Stdout::new()),
        ["idle"] => std::process::exit(idle::run()),
        ["activity"] => activity::watch(&mut Stdout::new()),
        ["iwd"] => std::process::exit(iwd::run()),
        ["files", ref rest @ ..] => std::process::exit(files::run(rest)),
        ["wallpapers" | "datetime" | "locale" | "privacy" | "keybinds", ..] => {
            std::process::exit(settings_pages::run(&args))
        }
        ["store", ref rest @ ..] => std::process::exit(store::run(rest)),
        ["statusline"] => statusline::run(),
        _ => {
            eprintln!("{USAGE}");
            std::process::exit(2);
        }
    }
}
