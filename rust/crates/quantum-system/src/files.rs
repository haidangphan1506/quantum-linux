//! Operaciones de archivos del escritorio (antes scripts/desktop-files.sh). Nunca sobrescribe: si
//! el nombre existe se añade un número, y el paso final es siempre un rename que falla si el
//! destino apareció entretanto. Lo copiado se arma en un nombre temporal: no se ven copias a medias.

use std::ffi::{CString, OsStr, OsString};
use std::fs;
use std::io;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};

#[derive(Debug)]
pub enum Error {
    /// Nombre o carpeta no válidos (salida 2).
    Invalid(String),
    /// Ya existe (salida 3).
    Exists(String),
    Failed(String),
}

impl Error {
    pub fn code(&self) -> i32 {
        match self {
            Error::Invalid(_) => 2,
            Error::Exists(_) => 3,
            Error::Failed(_) => 1,
        }
    }

    pub fn message(&self) -> &str {
        match self {
            Error::Invalid(m) | Error::Exists(m) | Error::Failed(m) => m,
        }
    }
}

fn failed(path: &Path, e: io::Error) -> Error {
    Error::Failed(format!("{}: {e}", path.display()))
}

fn exists(path: &Path) -> bool {
    path.symlink_metadata().is_ok() // un enlace roto también ocupa el nombre
}

/// «a.txt» → «a 2.txt», «a 3.txt»…; las carpetas y los ocultos sin extensión no se parten.
fn free_name(dir: &Path, name: &OsStr) -> PathBuf {
    let bytes = name.as_bytes();
    let dot = bytes.iter().rposition(|&b| b == b'.').filter(|&i| i > 0 && !dir.join(name).is_dir());
    let (base, ext) = bytes.split_at(dot.unwrap_or(bytes.len()));
    let mut out = dir.join(name);
    let mut n = 2;
    while exists(&out) {
        out = dir.join(OsString::from_vec([base, format!(" {n}").as_bytes(), ext].concat()));
        n += 1;
    }
    out
}

fn rename_noreplace(from: &Path, to: &Path) -> io::Result<()> {
    let c = |p: &Path| CString::new(p.as_os_str().as_bytes()).map_err(|_| io::Error::from(io::ErrorKind::InvalidInput));
    let (a, b) = (c(from)?, c(to)?);
    // SAFETY: dos cadenas terminadas en NUL válidas durante la llamada.
    let r = unsafe { libc::renameat2(libc::AT_FDCWD, a.as_ptr(), libc::AT_FDCWD, b.as_ptr(), libc::RENAME_NOREPLACE) };
    if r == 0 {
        return Ok(());
    }
    let e = io::Error::last_os_error();
    // sistemas de archivos sin RENAME_NOREPLACE (algunos FUSE)
    if e.raw_os_error() == Some(libc::EINVAL) && !exists(to) {
        return fs::rename(from, to);
    }
    Err(e)
}

/// Mueve `from` al primer nombre libre de `dir` parecido a `name`.
fn place(from: &Path, dir: &Path, name: &OsStr) -> io::Result<PathBuf> {
    loop {
        let out = free_name(dir, name);
        match rename_noreplace(from, &out) {
            Ok(()) => return Ok(out),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(e),
        }
    }
}

fn temp_in(dir: &Path) -> PathBuf {
    static N: AtomicUsize = AtomicUsize::new(0);
    dir.join(format!(".quantum-tmp-{}-{}", std::process::id(), N.fetch_add(1, Ordering::Relaxed)))
}

fn remove(path: &Path) -> io::Result<()> {
    // symlink_metadata: un enlace a una carpeta se borra él, no su contenido
    if path.symlink_metadata()?.is_dir() {
        fs::remove_dir_all(path)
    } else {
        fs::remove_file(path)
    }
}

/// Copia `src` dentro de `dir` con `cp -a` (enlaces, permisos, fechas y atributos).
fn copy_into(src: &Path, dir: &Path, name: &OsStr) -> Result<PathBuf, Error> {
    let tmp = temp_in(dir);
    let done = Command::new("cp").args(["-a", "-T", "--"]).arg(src).arg(&tmp).status();
    let result = match done {
        Ok(s) if s.success() => place(&tmp, dir, name).map_err(|e| failed(dir, e)),
        Ok(_) => Err(Error::Failed(format!("No se pudo copiar: {}", src.display()))),
        Err(e) => Err(Error::Failed(format!("cp: {e}"))),
    };
    if result.is_err() && exists(&tmp) {
        let _ = remove(&tmp);
    }
    result
}

fn valid_name(name: &str) -> Result<(), Error> {
    if name.is_empty() || name == "." || name == ".." || name.contains('/') {
        return Err(Error::Invalid(format!("Nombre no válido: {name}")));
    }
    Ok(())
}

pub fn new_folder(dir: &Path, name: &str) -> Result<PathBuf, Error> {
    valid_name(name)?;
    loop {
        let out = free_name(dir, OsStr::new(name));
        match fs::create_dir(&out) {
            Ok(()) => return Ok(out),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(failed(&out, e)),
        }
    }
}

/// None si el nombre no cambia.
pub fn rename(src: &Path, name: &str) -> Result<Option<PathBuf>, Error> {
    valid_name(name)?;
    if src.file_name() == Some(OsStr::new(name)) {
        return Ok(None);
    }
    let out = src.parent().unwrap_or_else(|| Path::new(".")).join(name);
    let taken = || Error::Exists(format!("Ya existe: {name}"));
    if exists(&out) {
        return Err(taken());
    }
    match rename_noreplace(src, &out) {
        Ok(()) => Ok(Some(out)),
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => Err(taken()),
        Err(e) => Err(failed(src, e)),
    }
}

/// Copia o mueve cada ruta dentro de `dir`. Devuelve los avisos de lo que se saltó a propósito; si
/// algo falló de verdad sigue con el resto y devuelve el error al final.
pub fn transfer(dir: &Path, sources: &[PathBuf], mv: bool) -> Result<Vec<String>, Error> {
    let real_dir = fs::canonicalize(dir).ok().filter(|d| d.is_dir());
    let real_dir = real_dir.ok_or_else(|| Error::Invalid(format!("No es una carpeta: {}", dir.display())))?;
    let mut problems = Vec::new();
    let mut errors = Vec::new();
    for src in sources {
        let Ok(meta) = src.symlink_metadata() else { continue };
        let Some(name) = src.file_name() else { continue };
        // una carpeta no puede meterse dentro de sí misma
        if meta.is_dir() && fs::canonicalize(src).is_ok_and(|s| real_dir.starts_with(s)) {
            problems.push(format!("No se puede: {} dentro de sí misma", src.display()));
            continue;
        }
        // mover al mismo sitio no hace nada
        if mv && src.parent().and_then(|p| fs::canonicalize(p).ok()).as_ref() == Some(&real_dir) {
            continue;
        }
        let result = if !mv {
            copy_into(src, dir, name).map(drop)
        } else {
            match place(src, dir, name) {
                Ok(_) => Ok(()),
                // otro disco: primero la copia completa, y solo entonces se borra el original
                Err(e) if e.raw_os_error() == Some(libc::EXDEV) => {
                    copy_into(src, dir, name).and_then(|_| remove(src).map_err(|e| failed(src, e)))
                }
                Err(e) => Err(failed(src, e)),
            }
        };
        if let Err(e) = result {
            errors.push(e.message().to_string());
        }
    }
    if !errors.is_empty() {
        errors.extend(problems);
        return Err(Error::Failed(errors.join("\n")));
    }
    Ok(problems)
}

const SYSTEM_APPS: [&str; 3] =
    ["/usr/share/applications", "/usr/local/share/applications", "/var/lib/flatpak/exports/share/applications"];

/// Un .desktop descargado ejecuta lo que quiera con un doble clic. Vale si tiene permiso de
/// ejecución o es copia exacta de uno instalado en el sistema.
pub fn trusted(file: &Path) -> bool {
    trusted_in(file, &SYSTEM_APPS.map(Path::new))
}

fn trusted_in(file: &Path, dirs: &[&Path]) -> bool {
    if file.metadata().is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0) {
        return true;
    }
    let (Ok(content), Some(id)) = (fs::read(file), file.file_name()) else { return false };
    dirs.iter().any(|d| fs::read(d.join(id)).is_ok_and(|other| other == content))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("quantum-files-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("to")).unwrap();
        dir
    }

    fn list(dir: &Path) -> Vec<String> {
        let mut names: Vec<_> =
            fs::read_dir(dir).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        names.sort();
        names
    }

    #[test]
    fn same_names_get_a_number_and_nothing_is_overwritten() {
        let d = temp("names");
        let to = d.join("to");
        fs::write(d.join("a b.txt"), "nuevo").unwrap();
        fs::write(to.join("a b.txt"), "viejo").unwrap();
        for _ in 0..2 {
            assert!(transfer(&to, &[d.join("a b.txt")], false).unwrap().is_empty());
        }
        assert_eq!(list(&to), ["a b 2.txt", "a b 3.txt", "a b.txt"]);
        assert_eq!(fs::read_to_string(to.join("a b.txt")).unwrap(), "viejo");

        assert_eq!(new_folder(&to, "x.d").unwrap(), to.join("x.d"));
        assert_eq!(new_folder(&to, "x.d").unwrap(), to.join("x.d 2"), "una carpeta no tiene extensión");
        fs::write(to.join(".env"), "").unwrap();
        assert_eq!(free_name(&to, OsStr::new(".env")), to.join(".env 2"));

        assert!(matches!(rename(&d.join("a b.txt"), "to"), Err(Error::Exists(_))));
        assert!(matches!(rename(&d.join("a b.txt"), "../x"), Err(Error::Invalid(_))));
        assert_eq!(rename(&d.join("a b.txt"), "a b.txt").unwrap(), None);
        assert_eq!(rename(&d.join("a b.txt"), "c.txt").unwrap(), Some(d.join("c.txt")));
        fs::remove_dir_all(d).unwrap();
    }

    #[test]
    fn symlinks_are_moved_and_copied_as_links() {
        let d = temp("links");
        let to = d.join("to");
        fs::create_dir(d.join("real")).unwrap();
        fs::write(d.join("real/keep"), "k").unwrap();
        symlink(d.join("real"), d.join("link")).unwrap();
        symlink("/no/existe", to.join("link")).unwrap(); // un enlace roto también ocupa el nombre

        transfer(&to, &[d.join("link")], false).unwrap();
        assert!(to.join("link 2").symlink_metadata().unwrap().is_symlink());
        transfer(&to, &[d.join("link")], true).unwrap();
        assert!(to.join("link 3").symlink_metadata().unwrap().is_symlink());
        assert!(!exists(&d.join("link")));
        assert_eq!(fs::read_to_string(d.join("real/keep")).unwrap(), "k");
        assert_eq!(list(&to), ["link", "link 2", "link 3"], "sin temporales");
        fs::remove_dir_all(d).unwrap();
    }

    #[test]
    fn a_folder_never_goes_inside_itself() {
        let d = temp("self");
        fs::create_dir_all(d.join("f/sub")).unwrap();
        symlink(d.join("f/sub"), d.join("alias")).unwrap();
        for target in [d.join("f"), d.join("f/sub"), d.join("alias")] {
            for mv in [false, true] {
                assert_eq!(transfer(&target, &[d.join("f")], mv).unwrap().len(), 1);
            }
        }
        assert_eq!(list(&d.join("f/sub")), Vec::<String>::new());
        // mover donde ya está no hace nada
        transfer(&d, &[d.join("f")], true).unwrap();
        assert!(d.join("f").is_dir() && !exists(&d.join("f 2")));
        fs::remove_dir_all(d).unwrap();
    }

    #[test]
    fn a_failed_copy_leaves_nothing_behind() {
        let d = temp("fail");
        fs::write(d.join("secret"), "s").unwrap();
        fs::set_permissions(d.join("secret"), fs::Permissions::from_mode(0o000)).unwrap();
        // como root se puede leer igual: la prueba no tiene sentido
        if fs::read(d.join("secret")).is_err() {
            assert!(transfer(&d.join("to"), &[d.join("secret")], false).is_err());
            assert!(list(&d.join("to")).is_empty());
        }
        fs::remove_dir_all(d).unwrap();
    }

    #[test]
    fn untrusted_launchers_are_refused() {
        let d = temp("trust");
        let system = d.join("to");
        fs::write(system.join("app.desktop"), "[Desktop Entry]\nExec=app\n").unwrap();
        let file = d.join("app.desktop");
        fs::write(&file, "[Desktop Entry]\nExec=rm -rf ~\n").unwrap();
        assert!(!trusted_in(&file, &[&system]));
        fs::copy(system.join("app.desktop"), &file).unwrap();
        assert!(trusted_in(&file, &[&system]));
        fs::write(&file, "otro").unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o755)).unwrap();
        assert!(trusted_in(&file, &[&system]));
        fs::remove_dir_all(d).unwrap();
    }
}
