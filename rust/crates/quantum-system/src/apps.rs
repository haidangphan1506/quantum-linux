//! Paquete dueño de cada .desktop (antes services/Apps.qml, que lanzaba un sh con un pacman por
//! archivo). Los .desktop se buscan en los mismos directorios XDG; los de /usr se asignan leyendo
//! la lista de archivos de la base de pacman una sola vez, sin lanzar pacman.

use quantum_core::paths;
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::path::{Path, PathBuf};

/// Directorios XDG de aplicaciones, en orden de preferencia (el primero que tenga un id gana).
fn app_dirs() -> Vec<PathBuf> {
    let env = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty());
    let data_home = env("XDG_DATA_HOME").map_or_else(|| paths::home().join(".local/share"), PathBuf::from);
    let data_dirs =
        env("XDG_DATA_DIRS").map_or_else(|| "/usr/local/share:/usr/share".into(), |v| v.to_string_lossy().into_owned());
    std::iter::once(data_home)
        .chain(data_dirs.split(':').filter(|d| !d.is_empty()).map(PathBuf::from))
        .map(|d| d.join("applications"))
        .collect()
}

/// Asigna a cada ruta de /usr/share/applications el paquete que la instaló, leyendo los «files»
/// de la base local de pacman (`db` es /var/lib/pacman/local).
fn pacman_owners(db: &Path) -> HashMap<String, String> {
    let mut owners = HashMap::new();
    let Ok(dir) = fs::read_dir(db) else { return owners };
    for entry in dir.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        // nombre de la carpeta: paquete-versión-release; el paquete puede tener guiones
        let mut parts = name.rsplitn(3, '-');
        let (_, _, Some(pkg)) = (parts.next(), parts.next(), parts.next()) else { continue };
        let Ok(files) = fs::read_to_string(entry.path().join("files")) else { continue };
        let mut in_files = false;
        for line in files.lines() {
            if line.starts_with('%') {
                in_files = line == "%FILES%";
                continue;
            }
            if in_files && line.starts_with("usr/share/applications/") && line.ends_with(".desktop") {
                owners.entry(format!("/{line}")).or_insert_with(|| pkg.to_string());
            }
        }
    }
    owners
}

/// {id: paquete | "flatpak" | "local" | ""} para cada .desktop visible. El primero gana.
pub fn packages() -> Value {
    packages_in(&app_dirs(), &paths::home(), Path::new("/var/lib/pacman/local"))
}

/// {paquete: [ids]} de los .desktop que instaló pacman. Un .desktop propio con el mismo id no le
/// quita el suyo al paquete (a diferencia de `packages`).
pub fn by_package() -> Value {
    by_package_in(&app_dirs(), &paths::home(), &pacman_owners(Path::new("/var/lib/pacman/local")))
}

fn by_package_in(dirs: &[PathBuf], home: &Path, owners: &HashMap<String, String>) -> Value {
    let mut out: BTreeMap<&str, Vec<String>> = BTreeMap::new();
    for dir in dirs.iter().filter(|d| !d.starts_with(home)) {
        for f in desktop_files(dir) {
            let (Some(pkg), Some(id)) = (owners.get(f.to_string_lossy().as_ref()), f.file_stem()) else { continue };
            let ids = out.entry(pkg).or_default();
            let id = id.to_string_lossy().into_owned();
            if !ids.contains(&id) {
                ids.push(id);
            }
        }
    }
    json!(out)
}

fn desktop_files(dir: &Path) -> Vec<PathBuf> {
    let Ok(entries) = fs::read_dir(dir) else { return Vec::new() };
    let mut files: Vec<PathBuf> =
        entries.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "desktop")).collect();
    files.sort();
    files
}

fn packages_in(dirs: &[PathBuf], home: &Path, db: &Path) -> Value {
    let mut out = Map::new();
    let mut owners: Option<HashMap<String, String>> = None;
    for dir in dirs {
        for f in desktop_files(dir) {
            let Some(id) = f.file_stem().map(|s| s.to_string_lossy().into_owned()) else { continue };
            if out.contains_key(&id) {
                continue;
            }
            let shown = f.to_string_lossy();
            let origin = if shown.contains("/flatpak/") {
                "flatpak".to_string()
            } else if f.starts_with(home) {
                "local".to_string()
            } else {
                owners.get_or_insert_with(|| pacman_owners(db)).get(shown.as_ref()).cloned().unwrap_or_default()
            };
            out.insert(id, Value::String(origin));
        }
    }
    Value::Object(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn owners_come_from_the_pacman_file_lists() {
        let db = std::env::temp_dir().join(format!("qu-pacman-{}", std::process::id()));
        let pkg = db.join("firefox-130.0-1");
        fs::create_dir_all(&pkg).unwrap();
        fs::write(pkg.join("files"), "%FILES%\nusr/share/applications/firefox.desktop\nusr/bin/firefox\n\n%BACKUP%\n")
            .unwrap();
        let owners = pacman_owners(&db);
        assert_eq!(owners.get("/usr/share/applications/firefox.desktop").map(String::as_str), Some("firefox"));
        let _ = fs::remove_dir_all(&db);
    }

    #[test]
    fn own_override_keeps_the_package_entry() {
        let root = std::env::temp_dir().join(format!("qu-bypkg-{}", std::process::id()));
        let home = root.join("home");
        let (own, sys) = (home.join("applications"), root.join("sys"));
        for d in [&own, &sys] {
            fs::create_dir_all(d).unwrap();
            fs::write(d.join("vim.desktop"), "").unwrap();
        }
        fs::write(sys.join("loose.desktop"), "").unwrap();
        let owners = HashMap::from([(sys.join("vim.desktop").to_string_lossy().into_owned(), "vim".to_string())]);
        assert_eq!(by_package_in(&[own, sys], &home, &owners), json!({ "vim": ["vim"] }));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn first_directory_wins_and_origin_is_classified() {
        let root = std::env::temp_dir().join(format!("qu-apps-{}", std::process::id()));
        let home = root.join("home");
        let local = home.join(".local/share/applications");
        let flat = root.join("flatpak/applications");
        fs::create_dir_all(&local).unwrap();
        fs::create_dir_all(&flat).unwrap();
        fs::write(local.join("mine.desktop"), "").unwrap();
        fs::write(local.join("dup.desktop"), "").unwrap();
        fs::write(flat.join("dup.desktop"), "").unwrap();
        fs::write(flat.join("app.desktop"), "").unwrap();
        let v = packages_in(&[local.clone(), flat.clone()], &home, &root.join("nodb"));
        assert_eq!(v["mine"], "local");
        assert_eq!(v["dup"], "local");
        assert_eq!(v["app"], "flatpak");
        let _ = fs::remove_dir_all(&root);
    }
}
