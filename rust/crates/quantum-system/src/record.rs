//! Estado de la grabación de pantalla (tema «record»), sin preguntar cada pocos segundos:
//! screen-record.sh deja el pid de gpu-screen-recorder en `$XDG_RUNTIME_DIR/screen-record.pid`;
//! aquí se vigila ese archivo con inotify y el proceso con un pidfd, así que el aviso se apaga en
//! el acto aunque el grabador muera solo. El grabador no es hijo del daemon: reiniciar quantumd
//! no corta la grabación.

use quantum_core::watch::Watch;
use quantum_core::Sink;
use serde_json::json;
use std::fs;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::path::Path;
use std::time::{Duration, UNIX_EPOCH};

const PID_FILE: &str = "screen-record.pid";
/// /proc/<pid>/comm corta el nombre a 15 caracteres.
const COMM: &str = "gpu-screen-reco";

struct Recording {
    pidfd: OwnedFd,
    started_ms: u64,
}

/// La grabación en curso según el archivo de pid, si ese proceso sigue vivo y es el grabador.
fn current(dir: &Path) -> Option<Recording> {
    let file = dir.join(PID_FILE);
    let pid: i32 = fs::read_to_string(&file).ok()?.trim().parse().ok().filter(|p| *p > 0)?;
    // SAFETY: llamada sin punteros; el descriptor nuevo pasa a OwnedFd.
    let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, pid, 0) };
    if fd < 0 {
        return None;
    }
    // SAFETY: fd acaba de crearse y nadie más lo usa.
    let pidfd = unsafe { OwnedFd::from_raw_fd(fd as i32) };
    // se mira después de tener el pidfd: así el nombre es el de este mismo proceso
    let comm = fs::read_to_string(format!("/proc/{pid}/comm")).ok()?;
    if comm.trim() != COMM || exited(&pidfd) {
        return None;
    }
    let started = fs::metadata(&file).and_then(|m| m.modified()).ok()?;
    let started_ms = started.duration_since(UNIX_EPOCH).ok()?.as_millis() as u64;
    Some(Recording { pidfd, started_ms })
}

fn exited(pidfd: &OwnedFd) -> bool {
    let mut fd = libc::pollfd { fd: pidfd.as_raw_fd(), events: libc::POLLIN, revents: 0 };
    // SAFETY: un pollfd válido durante toda la llamada.
    unsafe { libc::poll(&mut fd, 1, 0) > 0 }
}

/// Publica `{active, startedAt}` hasta que `sink` pida parar.
pub fn watch(sink: &mut dyn Sink) {
    let Some(dir) = quantum_core::paths::runtime_dir() else { return };
    watch_in(sink, &dir);
}

fn watch_in(sink: &mut dyn Sink, dir: &Path) {
    let mut files = match Watch::new().and_then(|mut w| w.add(dir).map(|()| w)) {
        Ok(w) => w,
        Err(e) => {
            eprintln!("record: {}: {e}", dir.display());
            return;
        }
    };
    let mut recording = current(dir);
    loop {
        let started = recording.as_ref().map_or(0, |r| r.started_ms);
        sink.publish(json!({ "active": recording.is_some(), "startedAt": started }));
        let mut fds = [
            libc::pollfd { fd: files.fd(), events: libc::POLLIN, revents: 0 },
            // un fd negativo se ignora
            libc::pollfd {
                fd: recording.as_ref().map_or(-1, |r| r.pidfd.as_raw_fd()),
                events: libc::POLLIN,
                revents: 0,
            },
        ];
        // SAFETY: fds tiene dos elementos válidos durante toda la llamada.
        unsafe { libc::poll(fds.as_mut_ptr(), 2, 1000) };
        if !sink.wait(Duration::ZERO) {
            return;
        }
        if files.changed(&[PID_FILE]) || fds[1].revents != 0 {
            recording = current(dir);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::{Command, Stdio};

    #[test]
    fn follows_only_a_live_recorder() {
        let dir = std::env::temp_dir().join(format!("quantum-record-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        assert!(current(&dir).is_none());

        // un proceso cualquiera no cuenta, aunque su pid esté en el archivo
        fs::write(dir.join(PID_FILE), std::process::id().to_string()).unwrap();
        assert!(current(&dir).is_none());

        let fake = dir.join("gpu-screen-recorder");
        fs::copy("/usr/bin/sleep", &fake).unwrap();
        let mut child = Command::new(&fake).arg("30").stdout(Stdio::null()).spawn().unwrap();
        fs::write(dir.join(PID_FILE), child.id().to_string()).unwrap();
        // comm cambia al terminar el exec
        std::thread::sleep(Duration::from_millis(100));
        let recording = current(&dir).expect("grabando");
        assert!(!exited(&recording.pidfd) && recording.started_ms > 0);

        child.kill().unwrap();
        child.wait().unwrap();
        assert!(exited(&recording.pidfd));
        assert!(current(&dir).is_none());
        let _ = fs::remove_dir_all(&dir);
    }
}
