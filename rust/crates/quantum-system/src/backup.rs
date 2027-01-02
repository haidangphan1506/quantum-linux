//! Copia de seguridad tipo Time Machine (antes scripts/backup.sh): una carpeta por copia; lo que no
//! cambió son enlaces duros a la copia anterior (rsync --link-dest).

use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;

/// Punto de montaje que /etc/fstab declara para `dest` (o una carpeta que lo contiene) y que ahora
/// no está montado: escribir ahí llenaría el disco del sistema.
fn unmounted(dest: &Path, fstab: &str, mounts: &str) -> Option<PathBuf> {
    let field = |line: &str| line.split_whitespace().nth(1).map(|p| PathBuf::from(p.replace("\\040", " ")));
    let mounted: Vec<PathBuf> = mounts.lines().filter_map(field).collect();
    fstab
        .lines()
        .filter(|l| !l.trim_start().starts_with('#'))
        .filter_map(field)
        .find(|p| p.is_absolute() && p != Path::new("/") && dest.starts_with(p) && !mounted.contains(p))
}

fn check(dest: &Path, src: &Path) -> Result<(PathBuf, PathBuf), String> {
    let missing = || format!("El destino no existe (¿disco sin montar?): {}", dest.display());
    if !dest.is_dir() {
        return Err(missing());
    }
    let dest = fs::canonicalize(dest).map_err(|_| missing())?;
    let read = |p: &str| fs::read_to_string(p).unwrap_or_default();
    if unmounted(&dest, &read("/etc/fstab"), &read("/proc/self/mounts")).is_some() {
        return Err(missing());
    }
    let src = fs::canonicalize(src).map_err(|e| format!("{}: {e}", src.display()))?;
    if dest == src {
        return Err("El destino no puede ser el origen".into());
    }
    Ok((dest, src))
}

/// «  1,234,567  42%  …» → 42
fn percent(line: &str) -> Option<u8> {
    line.split_whitespace().find_map(|w| w.strip_suffix('%')?.parse().ok()).filter(|p| *p <= 100)
}

fn previous(base: &Path) -> Option<PathBuf> {
    fs::read_dir(base)
        .ok()?
        .flatten()
        .filter(|e| {
            let name = e.file_name().to_string_lossy().into_owned();
            name.starts_with("20") && !name.ends_with(".partial") && e.path().is_dir()
        })
        .map(|e| e.path())
        .max()
}

/// Hace una copia de `src` en `dest` y devuelve su ruta. `stamp` es su nombre (AAAA-MM-DD_HHMMSS).
pub fn run(dest: &Path, src: &Path, stamp: &str, mut progress: impl FnMut(u8)) -> Result<PathBuf, String> {
    let (dest, src) = check(dest, src)?;
    let host = fs::read_to_string("/proc/sys/kernel/hostname").unwrap_or_default();
    let base = dest.join("quantum-backup").join(host.trim());
    fs::create_dir_all(&base).map_err(|e| format!("{}: {e}", base.display()))?;
    let lock = File::create(base.join(".lock")).map_err(|e| e.to_string())?;
    lock.try_lock().map_err(|_| "Ya hay una copia en marcha".to_string())?;

    let tmp = base.join(format!("{stamp}.partial"));
    let mut rsync = Command::new("rsync");
    rsync.args(["-a", "--info=progress2", "--no-inc-recursive"]);
    rsync.args(["--exclude=/.cache/", "--exclude=/.local/share/Trash/", "--exclude=node_modules/"]);
    if let Ok(inside) = dest.strip_prefix(&src) {
        rsync.arg(format!("--exclude=/{}/", inside.display()));
    }
    if let Some(last) = previous(&base) {
        rsync.arg(format!("--link-dest={}", last.display()));
    }
    let slash = |p: &Path| format!("{}/", p.display());
    let mut child = rsync
        .arg(slash(&src))
        .arg(slash(&tmp))
        .env("LC_ALL", "C.UTF-8")
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("rsync: {e}"))?;

    let stderr = child.stderr.take();
    // se lee aparte: con la tubería llena rsync se quedaría parado
    let errors = thread::spawn(move || {
        let mut last = String::new();
        for line in stderr.into_iter().flat_map(|s| BufReader::new(s).split(b'\n')).map_while(Result::ok) {
            if !line.is_empty() {
                last = String::from_utf8_lossy(&line).into_owned();
            }
        }
        last
    });
    if let Some(mut out) = child.stdout.take() {
        let (mut buf, mut line) = ([0; 4096], Vec::new());
        while let Ok(n @ 1..) = out.read(&mut buf) {
            for &b in &buf[..n] {
                if b == b'\r' || b == b'\n' {
                    if let Some(p) = percent(&String::from_utf8_lossy(&line)) {
                        progress(p);
                    }
                    line.clear();
                } else {
                    line.push(b);
                }
            }
        }
    }
    let status = child.wait().map_err(|e| e.to_string())?;
    let detail = errors.join().unwrap_or_default();
    // 24 = archivos que desaparecieron durante la copia: la copia sigue siendo válida
    if !matches!(status.code(), Some(0 | 24)) {
        return Err(format!("rsync falló ({}) {detail}", status.code().unwrap_or(-1)).trim_end().to_string());
    }
    let out = base.join(stamp);
    fs::rename(&tmp, &out).map_err(|e| format!("{}: {e}", out.display()))?;
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::MetadataExt;

    #[test]
    fn fstab_mount_points_must_be_mounted() {
        let fstab = "# /mnt/old\nUUID=x / ext4 rw 0 1\nUUID=y /mnt/disk ext4 noauto 0 2\n";
        let dest = Path::new("/mnt/disk/copias");
        assert_eq!(unmounted(dest, fstab, "/dev/a / ext4 rw 0 0\n"), Some("/mnt/disk".into()));
        assert_eq!(unmounted(dest, fstab, "/dev/b /mnt/disk ext4 rw 0 0\n"), None);
        assert_eq!(unmounted(Path::new("/mnt/old"), fstab, ""), None);
    }

    #[test]
    fn copies_are_dated_and_share_unchanged_files() {
        let dir = std::env::temp_dir().join(format!("quantum-backup-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let (src, dest) = (dir.join("home"), dir.join("home/disk"));
        fs::create_dir_all(src.join(".cache")).unwrap();
        fs::create_dir_all(&dest).unwrap();
        fs::write(src.join("a"), "uno").unwrap();
        fs::write(src.join(".cache/x"), "no").unwrap();

        let gone = dir.join("sin-montar");
        assert!(run(&gone, &src, "2027-01-01_000000", |_| {}).is_err());
        assert!(!gone.exists(), "no se crea el destino");

        let mut seen = Vec::new();
        let first = run(&dest, &src, "2027-01-01_000000", |p| seen.push(p)).unwrap();
        let second = run(&dest, &src, "2027-01-02_000000", |_| {}).unwrap();
        assert_eq!(seen.last(), Some(&100));
        assert_eq!(fs::metadata(first.join("a")).unwrap().ino(), fs::metadata(second.join("a")).unwrap().ino());
        assert!(!second.join(".cache").exists() && !second.join("disk").exists());
        fs::remove_dir_all(dir).unwrap();
    }
}
