//! Aviso de cambios en archivos con inotify. Sirve para que un proceso espere en poll() a que
//! cambie un archivo, en lugar de mirarlo cada cierto tiempo.

use std::ffi::{CString, OsStr};
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

const EVENTS: u32 = libc::IN_CLOSE_WRITE
    | libc::IN_MOVED_TO
    | libc::IN_MOVED_FROM
    | libc::IN_CREATE
    | libc::IN_DELETE
    | libc::IN_DELETE_SELF
    | libc::IN_MOVE_SELF;

/// Tamaño fijo de cabecera de struct inotify_event (wd, mask, cookie, len).
const HEADER: usize = 16;

pub struct Watch {
    fd: OwnedFd,
    dirs: Vec<(i32, PathBuf)>,
}

impl Watch {
    pub fn new() -> io::Result<Watch> {
        // SAFETY: llamada sin punteros; el descriptor nuevo pasa a OwnedFd.
        let fd = unsafe { libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK) };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: fd acaba de crearse y nadie más lo usa.
        Ok(Watch { fd: unsafe { OwnedFd::from_raw_fd(fd) }, dirs: Vec::new() })
    }

    pub fn fd(&self) -> RawFd {
        self.fd.as_raw_fd()
    }

    /// Vigila una carpeta (sus archivos y su propia existencia). Repetirlo no hace nada.
    pub fn add(&mut self, dir: &Path) -> io::Result<()> {
        if self.dirs.iter().any(|(_, p)| p == dir) {
            return Ok(());
        }
        let c = CString::new(dir.as_os_str().as_bytes()).map_err(|_| io::ErrorKind::InvalidInput)?;
        // SAFETY: `c` es una cadena terminada en NUL válida durante toda la llamada.
        let wd = unsafe { libc::inotify_add_watch(self.fd(), c.as_ptr(), EVENTS) };
        if wd < 0 {
            return Err(io::Error::last_os_error());
        }
        self.dirs.push((wd, dir.to_path_buf()));
        Ok(())
    }

    /// Lee los eventos pendientes sin bloquear. True si alguno trae uno de los nombres `names`,
    /// o si es un evento de la propia carpeta (borrada o desmontada).
    pub fn changed(&mut self, names: &[&str]) -> bool {
        let mut buf = [0u8; 4096];
        let mut hit = false;
        loop {
            // SAFETY: buf es un bloque de memoria válido de buf.len() bytes.
            let n = unsafe { libc::read(self.fd(), buf.as_mut_ptr().cast(), buf.len()) };
            if n <= 0 {
                break; // EAGAIN: no hay más eventos
            }
            let data = &buf[..n as usize];
            let mut off = 0;
            while off + HEADER <= data.len() {
                let wd = i32::from_ne_bytes(data[off..off + 4].try_into().unwrap_or([0; 4]));
                let mask = u32::from_ne_bytes(data[off + 4..off + 8].try_into().unwrap_or([0; 4]));
                let len = u32::from_ne_bytes(data[off + 12..off + 16].try_into().unwrap_or([0; 4])) as usize;
                let end = (off + HEADER + len).min(data.len());
                let raw = &data[off + HEADER..end];
                let name = raw.split(|&b| b == 0).next().unwrap_or_default();
                if mask & libc::IN_IGNORED != 0 {
                    // la carpeta ya no existe: se olvida y se avisa
                    self.dirs.retain(|(w, _)| *w != wd);
                    hit = true;
                }
                if name.is_empty() || names.iter().any(|n| OsStr::new(n).as_bytes() == name) {
                    hit = true;
                }
                off = off + HEADER + len;
            }
        }
        hit
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sees_atomic_replace_of_named_file() {
        let dir = std::env::temp_dir().join(format!("quantum-watch-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let mut w = Watch::new().unwrap();
        w.add(&dir).unwrap();
        w.add(&dir).unwrap(); // repetir no duplica
        assert!(!w.changed(&["settings.json"]), "sin cambios no avisa");

        std::fs::write(dir.join("otro.txt"), "x").unwrap();
        assert!(!w.changed(&["settings.json"]), "otro archivo no avisa");

        crate::json::write_atomic(&dir.join("settings.json"), &serde_json::json!({"a": 1})).unwrap();
        assert!(w.changed(&["settings.json"]));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
