//! `quantum-helper store …`: los datos de Quantum Store (quantum_system::store), un JSON por llamada.
//!   store catalog [idioma]   → paquetes de los repos e instalados, y aplicaciones de AppStream
//!   store info <paquete>     → ficha de pacman o, si no lo conoce, de AUR
//!   store aur <texto>        → búsqueda en AUR
//!   store popularity         → actualiza la popularidad (pkgstats) si tiene más de 7 días
//!   store desktop            → {paquete: [ids de sus .desktop]}

use quantum_system::{apps, store};
use serde::Serialize;
use std::io::{BufWriter, Write};

fn print(value: &impl Serialize) -> i32 {
    let mut out = BufWriter::new(std::io::stdout().lock());
    let done = serde_json::to_writer(&mut out, value).is_ok() && writeln!(out).is_ok() && out.flush().is_ok();
    i32::from(!done)
}

pub fn run(args: &[&str]) -> i32 {
    match *args {
        ["catalog"] => print(&store::catalog("")),
        ["catalog", lang] => print(&store::catalog(lang)),
        ["info", pkg] => print(&store::info(pkg)),
        ["aur", query] => print(&store::aur(query)),
        ["popularity"] => print(&store::popularity()),
        ["desktop"] => print(&apps::by_package()),
        _ => {
            eprintln!(
                "uso: quantum-helper store catalog [idioma] | info <paquete> | aur <texto> | popularity | desktop"
            );
            2
        }
    }
}
