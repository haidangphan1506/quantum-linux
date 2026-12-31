//! Lectura incremental de los registros .jsonl de Claude Code (solo crecen por el final).
//! La comparten claude-usage y agenthq.

use serde::{Deserialize, Serialize};
use std::fs::{File, Metadata};
use std::io::{self, BufRead, BufReader, Seek, SeekFrom};
use std::os::unix::fs::MetadataExt;
use std::path::Path;

/// Hasta dónde se ha leído un registro: siempre el final de una línea completa.
#[derive(Serialize, Deserialize, Default, Clone, Copy)]
pub struct Tail {
    ino: u64,
    pos: u64,
}

impl Tail {
    /// El archivo se sustituyó o se recortó: lo leído ya no vale y hay que empezar de cero.
    pub fn stale(&self, st: &Metadata) -> bool {
        self.ino != 0 && (st.ino() != self.ino || st.len() < self.pos)
    }

    /// Pasa a `each` las líneas completas añadidas (con su posición). Devuelve si hubo alguna;
    /// una línea a medio escribir se deja para la próxima vez.
    pub fn read(&mut self, path: &Path, st: &Metadata, mut each: impl FnMut(u64, &[u8])) -> io::Result<bool> {
        self.ino = st.ino();
        if st.len() <= self.pos {
            return Ok(false);
        }
        let mut reader = BufReader::new(File::open(path)?);
        reader.seek(SeekFrom::Start(self.pos))?;
        let start = self.pos;
        let mut line = Vec::new();
        loop {
            line.clear();
            if reader.read_until(b'\n', &mut line)? == 0 || !line.ends_with(b"\n") {
                return Ok(self.pos != start);
            }
            let pos = self.pos;
            self.pos += line.len() as u64;
            each(pos, &line);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::io::Write;

    fn lines(tail: &mut Tail, path: &Path) -> Vec<String> {
        let mut out = Vec::new();
        let st = fs::metadata(path).unwrap();
        tail.read(path, &st, |_, l| out.push(String::from_utf8_lossy(l).trim_end().to_string())).unwrap();
        out
    }

    #[test]
    fn reads_only_new_complete_lines() {
        let path = std::env::temp_dir().join(format!("quantum-tail-{}.jsonl", std::process::id()));
        let append = |s: &str| {
            let mut f = fs::OpenOptions::new().create(true).append(true).open(&path).unwrap();
            f.write_all(s.as_bytes()).unwrap();
        };
        let _ = fs::remove_file(&path);
        let mut tail = Tail::default();
        append("a\nb\nmed");
        assert_eq!(lines(&mut tail, &path), ["a", "b"]);
        assert!(lines(&mut tail, &path).is_empty());
        append("ia\n");
        assert_eq!(lines(&mut tail, &path), ["media"]);
        assert!(!tail.stale(&fs::metadata(&path).unwrap()));
        fs::write(&path, "z\n").unwrap(); // recortado
        assert!(tail.stale(&fs::metadata(&path).unwrap()));
        let _ = fs::remove_file(&path);
    }
}
