//! Backend en Rust de Quantum Shell. La interfaz sigue en QML; cada subcomando
//! sustituye a un script y escribe su resultado como JSON en stdout.

mod activity;
mod agenthq;
mod claude_usage;
mod idle;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("claude-usage") => claude_usage::run(),
        Some("agenthq") => agenthq::run(&args[1..]),
        Some("idle") => std::process::exit(idle::run()),
        Some("activity") => std::process::exit(activity::run()),
        _ => {
            eprintln!("uso: quantum-helper claude-usage | agenthq [--watch|--pretty] | idle | activity");
            std::process::exit(2);
        }
    }
}
