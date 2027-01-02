//! `quantum-helper files …`: las operaciones del escritorio (quantum_system::files).
//!   files newfolder <carpeta> <nombre>      → imprime la ruta creada
//!   files rename <ruta> <nombre nuevo>      → imprime la ruta nueva
//!   files copy|move <carpeta> <ruta>...     → copia o mueve dentro de la carpeta
//!   files launch <archivo.desktop> <aviso>  → lo abre solo si es de confianza

use quantum_system::files::{self, Error};
use std::path::{Path, PathBuf};
use std::process::Command;

fn execute(args: &[&str]) -> Result<(), Error> {
    match *args {
        ["newfolder", dir, name] => println!("{}", files::new_folder(Path::new(dir), name)?.display()),
        ["rename", src, name] => {
            if let Some(out) = files::rename(Path::new(src), name)? {
                println!("{}", out.display());
            }
        }
        [op @ ("copy" | "move"), dir, ref sources @ ..] => {
            let sources: Vec<PathBuf> = sources.iter().map(PathBuf::from).collect();
            let problems = files::transfer(Path::new(dir), &sources, op == "move")?;
            for problem in problems {
                eprintln!("{problem}");
            }
        }
        ["launch", file, warning] => {
            let path = Path::new(file);
            let status = if files::trusted(path) {
                Command::new("gio").arg("launch").arg(path).status()
            } else {
                let id = path.file_name().and_then(|n| n.to_str()).unwrap_or(file);
                Command::new("notify-send").args(["-a", "Quantum", "-i", "dialog-warning", "--", id, warning]).status()
            };
            status.map_err(|e| Error::Failed(e.to_string()))?;
        }
        _ => return Err(Error::Invalid("uso: quantum-helper files newfolder|rename|copy|move|launch …".into())),
    }
    Ok(())
}

pub fn run(args: &[&str]) -> i32 {
    match execute(args) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("{}", e.message());
            e.code()
        }
    }
}
