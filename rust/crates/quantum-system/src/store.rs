//! Datos de Quantum Store (antes apps/store/backend.py): pacman, AppStream, AUR y popularidad.
//! Solo lee: instalar y quitar lo hace shell.qml con pkexec pacman o paru.
//! AppStream (archlinux-appstream-data) es opcional: si está, hay iconos, capturas y categorías.

use quantum_core::{json as file, paths};
use roxmltree::{Document, Node};
use serde::{Deserialize, Serialize};
use serde_json::{json, Number, Value};
use std::collections::{HashMap, HashSet};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use std::{fs, thread};

const AGENT: &str = "quantum-store/1.0";

fn cache_dir() -> PathBuf {
    paths::cache_home().join("quantum")
}

/// Salida de pacman en inglés; vacía si falla (p. ej. el paquete no existe).
fn pacman(args: &[&str]) -> String {
    Command::new("pacman")
        .args(args)
        .env("LC_ALL", "C")
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .map_or_else(|_| String::new(), |o| String::from_utf8_lossy(&o.stdout).into_owned())
}

// ---------------------------------------------------------------- pacman

/// Los nombres cortos son los que espera shell.qml: el catálogo lleva unos 15 000.
#[derive(Serialize, Debug, PartialEq)]
struct Package {
    n: String,
    r: String,
    v: String,
    d: String,
    /// versión instalada o vacío
    i: String,
    /// instalado a propósito, no como dependencia
    e: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pp: Option<Number>,
}

/// `pacman -Ss` / `-Qs`: «repo/nombre versión (grupos) [installed: x]» y la descripción sangrada.
fn parse_search(text: &str) -> Vec<Package> {
    let mut out: Vec<Package> = Vec::new();
    for line in text.lines() {
        if line.starts_with("    ") {
            if let Some(p) = out.last_mut() {
                p.d = line.trim().to_string();
            }
            continue;
        }
        let mut words = line.splitn(3, ' ');
        let (Some(full), Some(version)) = (words.next(), words.next()) else { continue };
        let Some((repo, name)) = full.rsplit_once('/') else { continue };
        let rest = words.next().unwrap_or("");
        let installed = match rest.split_once("[installed") {
            Some((_, tail)) if tail.starts_with(']') => version,
            Some((_, tail)) => tail.strip_prefix(": ").and_then(|t| t.split_once(']')).map_or("", |(v, _)| v),
            None => "",
        };
        out.push(Package {
            n: name.into(),
            r: repo.into(),
            v: version.into(),
            d: String::new(),
            i: installed.into(),
            e: false,
            pp: None,
        });
    }
    out
}

/// Une lo de los repos con lo instalado; lo instalado que no está en ningún repo es de AUR o propio.
fn merge(mut repo: Vec<Package>, local: Vec<Package>, explicit: &HashSet<&str>) -> Vec<Package> {
    let mut by: HashMap<String, usize> = repo.iter().enumerate().map(|(i, p)| (p.n.clone(), i)).collect();
    for mut p in local {
        if let Some(&i) = by.get(&p.n) {
            repo[i].i = p.v;
        } else {
            p.r = "aur".into();
            p.i.clone_from(&p.v);
            by.insert(p.n.clone(), repo.len());
            repo.push(p);
        }
    }
    for p in &mut repo {
        p.e = explicit.contains(p.n.as_str());
    }
    repo
}

/// `pacman -Qi/-Si`: «Clave : valor», con las líneas siguientes sangradas. Solo el primer paquete.
fn parse_info(text: &str) -> HashMap<String, String> {
    let mut info: HashMap<String, String> = HashMap::new();
    let mut key = String::new();
    for line in text.lines() {
        if line.starts_with(' ') {
            if let Some(v) = info.get_mut(&key) {
                v.push('\n');
                v.push_str(line.trim());
            }
        } else if let Some((k, v)) = line.split_once(": ") {
            key = k.trim_end().to_string();
            info.insert(key.clone(), v.trim().to_string());
        } else if line.trim().is_empty() && !info.is_empty() {
            break;
        }
    }
    info
}

fn valid_name(name: &str) -> bool {
    let ok = |c: char| c.is_ascii_alphanumeric() || "@_+".contains(c);
    name.starts_with(ok) && name.chars().all(|c| ok(c) || ".-".contains(c))
}

/// Ficha de un paquete: pacman o, si no lo conoce, AUR.
pub fn info(pkg: &str) -> Value {
    if !valid_name(pkg) {
        return json!({ "error": "invalid package name" });
    }
    let (local, sync, files) = thread::scope(|s| {
        let local = s.spawn(|| pacman(&["-Qi", pkg]));
        let files = s.spawn(|| pacman(&["-Qlq", pkg]));
        let sync = pacman(&["-Si", pkg]);
        (local.join().unwrap_or_default(), sync, files.join().unwrap_or_default())
    });
    let (local, sync) = (parse_info(&local), parse_info(&sync));
    if local.is_empty() && sync.is_empty() {
        return aur_info(pkg);
    }
    describe(pkg, &local, &sync, &files)
}

fn describe(pkg: &str, local: &HashMap<String, String>, sync: &HashMap<String, String>, files: &str) -> Value {
    let installed = !local.is_empty();
    let src = if installed { local } else { sync };
    let get = |m: &HashMap<String, String>, k: &str| m.get(k).cloned().unwrap_or_default();
    let some = |k: &str| src.get(k).filter(|v| *v != "None").cloned().unwrap_or_default();
    let list = |v: Option<&String>| -> Vec<String> {
        v.filter(|v| *v != "None").map(|v| v.split_whitespace().map(String::from).collect()).unwrap_or_default()
    };
    let desktop: Vec<&str> = files
        .lines()
        .filter(|f| f.starts_with("/usr/share/applications/"))
        .filter_map(|f| f.rsplit('/').next()?.strip_suffix(".desktop"))
        .collect();
    json!({
        "name": src.get("Name").map_or(pkg, String::as_str),
        "version": get(src, "Version"),
        "desc": get(src, "Description"),
        "url": some("URL"),
        "licenses": get(src, "Licenses"),
        "repo": sync.get("Repository").map_or(if installed { "aur" } else { "" }, String::as_str),
        "depends": list(src.get("Depends On")),
        "optdepends": some("Optional Deps"),
        "requiredBy": list(local.get("Required By")),
        "installedSize": get(src, "Installed Size"),
        "downloadSize": get(sync, "Download Size"),
        "packager": get(src, "Packager"),
        "buildDate": get(src, "Build Date"),
        "installDate": get(local, "Install Date"),
        "installed": installed,
        "installedVersion": get(local, "Version"),
        "explicit": get(local, "Install Reason").starts_with("Explicitly"),
        "desktop": desktop,
    })
}

// ---------------------------------------------------------------- red

fn get_json(url: &str, timeout: u64) -> Result<Value, String> {
    ureq::get(url)
        .set("User-Agent", AGENT)
        .set("Accept", "application/json")
        .timeout(Duration::from_secs(timeout))
        .call()
        .map_err(|e| e.to_string())?
        .into_json()
        .map_err(|e| e.to_string())
}

fn escape(text: &str) -> String {
    let mut out = String::new();
    for b in text.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) {
            out.push(char::from(b));
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn aur_get(path: &str) -> Result<Value, String> {
    get_json(&format!("https://aur.archlinux.org/rpc/v5/{path}"), 12)
}

/// Texto de un campo de AUR; null o ausente = vacío.
fn field<'a>(row: &'a Value, key: &str) -> &'a str {
    row[key].as_str().unwrap_or("")
}

fn words(row: &Value, key: &str, sep: &str) -> String {
    let items = row[key].as_array().map(Vec::as_slice).unwrap_or_default();
    items.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(sep)
}

pub fn aur(query: &str) -> Value {
    let query = query.trim();
    if query.chars().count() < 2 {
        return json!({ "results": [] });
    }
    match aur_get(&format!("search/{}?by=name-desc", escape(query))) {
        Err(e) => json!({ "error": e, "results": [] }),
        Ok(data) if data["type"] == "error" => json!({ "error": field(&data, "error"), "results": [] }),
        Ok(data) => aur_results(&data),
    }
}

/// Los 80 más populares.
fn aur_results(data: &Value) -> Value {
    let pop = |r: &Value| r["Popularity"].as_f64().unwrap_or(0.0);
    let mut rows: Vec<&Value> = data["results"].as_array().map(|a| a.iter().collect()).unwrap_or_default();
    rows.sort_by(|a, b| pop(b).total_cmp(&pop(a)));
    let rows: Vec<Value> = rows
        .into_iter()
        .take(80)
        .map(|r| {
            json!({
                "n": field(r, "Name"),
                "v": field(r, "Version"),
                "d": field(r, "Description"),
                "votes": r["NumVotes"].as_u64().unwrap_or(0),
                "pop": (pop(r) * 100.0).round() / 100.0,
                "ood": !r["OutOfDate"].is_null(),
                "maint": field(r, "Maintainer"),
            })
        })
        .collect();
    json!({ "results": rows })
}

fn aur_info(pkg: &str) -> Value {
    let data = match aur_get(&format!("info?arg[]={}", escape(pkg))) {
        Ok(data) => data,
        Err(e) => return json!({ "error": e }),
    };
    let Some(r) = data["results"].get(0) else { return json!({ "error": "not found" }) };
    let depends = if r["Depends"].is_array() { r["Depends"].clone() } else { json!([]) };
    json!({
        "name": field(r, "Name"), "version": field(r, "Version"), "desc": field(r, "Description"),
        "url": field(r, "URL"), "licenses": words(r, "License", " "), "repo": "aur",
        "depends": depends, "optdepends": words(r, "OptDepends", "\n"),
        "requiredBy": [], "installedSize": "", "downloadSize": "",
        "packager": field(r, "Maintainer"), "buildDate": "", "installDate": "",
        "installed": false, "installedVersion": "", "explicit": false, "desktop": [],
        "votes": r["NumVotes"].as_u64().unwrap_or(0), "ood": !r["OutOfDate"].is_null(),
    })
}

// ---------------------------------------------------------------- popularidad

#[derive(Serialize, Deserialize, Default)]
struct Popularity {
    pop: HashMap<String, Number>,
}

const POPULARITY_AGE: Duration = Duration::from_secs(7 * 86400);

fn popularity_file() -> PathBuf {
    cache_dir().join("store-popularity.json")
}

/// pkgstats: % de equipos Arch con cada paquete. Solo baja la lista general; se guarda 7 días.
pub fn popularity() -> Value {
    let path = popularity_file();
    let age = fs::metadata(&path).and_then(|m| m.modified()).ok().and_then(|t| t.elapsed().ok());
    if age.is_some_and(|a| a < POPULARITY_AGE) {
        return json!({ "fresh": false });
    }
    let mut all = Popularity::default();
    for offset in [0, 10000] {
        let url = format!("https://pkgstats.archlinux.de/api/packages?limit=10000&offset={offset}");
        let data = match get_json(&url, 30) {
            Ok(data) => data,
            Err(e) if all.pop.is_empty() => return json!({ "fresh": false, "error": e }),
            Err(_) => break,
        };
        let rows = data["packagePopularities"].as_array().map(Vec::as_slice).unwrap_or_default();
        for row in rows {
            if let (Some(name), Value::Number(n)) = (row["name"].as_str(), &row["popularity"]) {
                all.pop.insert(name.into(), n.clone());
            }
        }
        if rows.len() < 10000 {
            break;
        }
    }
    match file::write_atomic(&path, &all) {
        Ok(()) => json!({ "fresh": true, "count": all.pop.len() }),
        Err(e) => json!({ "fresh": false, "error": e.to_string() }),
    }
}

// ---------------------------------------------------------------- AppStream

const XML_DIRS: [&str; 2] = ["/usr/share/swcatalog/xml", "/usr/share/app-info/xmls"];
const ICON_DIRS: [&str; 2] = ["/usr/share/swcatalog/icons", "/usr/share/app-info/icons"];
const QT_IMAGE_PLUGINS: [&str; 2] = ["/usr/lib/qt6/plugins/imageformats", "/usr/lib/qt/plugins/imageformats"];

#[derive(Serialize, Deserialize, Debug, Default)]
struct App {
    p: String,
    id: String,
    n: String,
    s: String,
    desc: String,
    c: Vec<String>,
    k: String,
    icf: String,
    icn: String,
    sh: Vec<String>,
    u: String,
    dsk: String,
    con: bool,
}

#[derive(Serialize, Deserialize)]
struct Cache {
    stamp: Value,
    apps: Vec<App>,
}

fn appstream_files() -> Vec<PathBuf> {
    let mut files: Vec<PathBuf> = XML_DIRS
        .iter()
        .filter_map(|d| fs::read_dir(d).ok())
        .flat_map(|d| d.flatten().map(|e| e.path()))
        .filter(|p| p.to_str().is_some_and(|p| p.ends_with(".xml.gz") || p.ends_with(".xml")))
        .collect();
    files.sort();
    files
}

/// Todo el texto de un nodo, también el de sus hijos.
fn text(node: Option<Node>) -> String {
    let Some(node) = node else { return String::new() };
    let all: String = node.descendants().filter(Node::is_text).filter_map(|t| t.text()).collect();
    all.trim().to_string()
}

fn child<'a, 'i>(node: Node<'a, 'i>, tag: &str) -> Option<Node<'a, 'i>> {
    node.children().find(|c| c.has_tag_name(tag))
}

fn all<'a, 'i: 'a>(node: Node<'a, 'i>, tag: &'a str) -> impl Iterator<Item = Node<'a, 'i>> + 'a {
    node.descendants().filter(move |c| c.has_tag_name(tag))
}

fn lang_of<'a>(node: Node<'a, '_>) -> Option<&'a str> {
    node.attribute(("http://www.w3.org/XML/1998/namespace", "lang"))
}

fn speaks(tag: &str, lang: &str) -> bool {
    !lang.is_empty() && (tag == lang || tag.split('_').next() == Some(lang))
}

/// El hijo `tag` en `lang` o, si no está traducido, el que no lleva idioma.
fn localized<'a, 'i>(comp: Node<'a, 'i>, tag: &str, lang: &str) -> Option<Node<'a, 'i>> {
    let options = || comp.children().filter(|c| c.has_tag_name(tag));
    options()
        .find(|c| lang_of(*c).is_some_and(|l| speaks(l, lang)))
        .or_else(|| options().find(|c| lang_of(*c).is_none()))
}

fn description(comp: Node, lang: &str) -> String {
    let Some(node) = localized(comp, "description", lang) else { return String::new() };
    let mut parts = Vec::new();
    for c in node.children() {
        match c.tag_name().name() {
            "p" => parts.push(text(Some(c))),
            "ul" | "ol" => {
                let items = c.children().filter(|li| li.has_tag_name("li"));
                parts.extend(items.map(|li| format!("• {}", text(Some(li)))));
            }
            _ => {}
        }
    }
    parts.retain(|p| !p.is_empty());
    if parts.is_empty() {
        text(Some(node))
    } else {
        parts.join("\n\n")
    }
}

/// (archivo, nombre en el tema): solo uno de los dos.
fn icon(comp: Node, origin: &str) -> (String, String) {
    let mut stock = "";
    for ic in comp.children().filter(|c| c.has_tag_name("icon")) {
        let name = ic.text().unwrap_or("").trim();
        match ic.attribute("type") {
            _ if name.is_empty() => {}
            Some("cached") => {
                let found = ICON_DIRS
                    .iter()
                    .flat_map(|d| ["128x128", "64x64"].map(|size| Path::new(d).join(origin).join(size).join(name)))
                    .find(|p| p.exists());
                if let Some(p) = found {
                    return (p.to_string_lossy().into_owned(), String::new());
                }
            }
            Some("stock") => stock = name,
            _ => {}
        }
    }
    (String::new(), stock.to_string())
}

fn keywords(comp: Node, lang: &str) -> String {
    let mut seen: Vec<String> = Vec::new();
    for group in all(comp, "keywords") {
        for k in all(group, "keyword") {
            let wanted = lang_of(k).or(lang_of(group)).is_none_or(|l| speaks(l, lang));
            let word = text(Some(k));
            if wanted && !seen.contains(&word) {
                seen.push(word);
            }
        }
    }
    seen.join(" ").chars().take(300).collect()
}

fn screenshots(comp: Node) -> Vec<String> {
    let source = |shot: Node| {
        let images = || shot.children().filter(|c| c.has_tag_name("image"));
        let best = images().find(|i| i.attribute("type") == Some("source")).or_else(|| images().next())?;
        Some(best.text()?.trim().to_string())
    };
    all(comp, "screenshot").filter_map(source).take(5).collect()
}

fn parse_components(xml: &str, lang: &str, seen: &mut HashSet<String>) -> Vec<App> {
    let Ok(doc) = Document::parse(xml) else { return Vec::new() };
    let origin = doc.root_element().attribute("origin").unwrap_or("");
    let mut apps = Vec::new();
    for comp in all(doc.root_element(), "component") {
        let kind = comp.attribute("type").unwrap_or("");
        if !["desktop-application", "desktop", "console-application"].contains(&kind) {
            continue;
        }
        let pkg = text(child(comp, "pkgname"));
        if pkg.is_empty() || !seen.insert(pkg.clone()) {
            continue;
        }
        let (icf, icn) = icon(comp, origin);
        let name = text(localized(comp, "name", "")); // el nombre no se traduce
        let launch = child(comp, "launchable").and_then(|l| l.text()).unwrap_or("").trim();
        let homepage = comp.children().find(|c| c.has_tag_name("url") && c.attribute("type") == Some("homepage"));
        apps.push(App {
            id: text(child(comp, "id")),
            n: if name.is_empty() { pkg.clone() } else { name },
            s: text(localized(comp, "summary", lang)),
            desc: description(comp, lang),
            c: all(comp, "category").map(|c| text(Some(c))).collect(),
            k: keywords(comp, lang),
            icf,
            icn,
            sh: screenshots(comp),
            u: text(homepage),
            dsk: launch.strip_suffix(".desktop").unwrap_or(launch).to_string(),
            con: kind == "console-application",
            p: pkg,
        });
    }
    apps
}

fn read_xml(path: &Path) -> Option<String> {
    let data = fs::read(path).ok()?;
    if path.extension().is_some_and(|e| e == "gz") {
        let mut xml = String::new();
        flate2::read::MultiGzDecoder::new(&data[..]).read_to_string(&mut xml).ok()?;
        return Some(xml);
    }
    String::from_utf8(data).ok()
}

/// Los iconos de Arch son JPEG XL: Qt los lee solo con el plugin de kimageformats. Sin él se pasan
/// una vez a PNG con djxl, en <caché>/quantum/store-icons.
fn convert_icons(apps: &mut [App]) {
    let qt_reads_jxl = QT_IMAGE_PLUGINS
        .iter()
        .filter_map(|d| fs::read_dir(d).ok())
        .any(|d| d.flatten().any(|f| f.file_name().to_string_lossy().contains("jxl")));
    let todo: Vec<&mut App> = apps.iter_mut().filter(|a| a.icf.ends_with(".jxl")).collect();
    if todo.is_empty() || qt_reads_jxl {
        return;
    }
    let dir = cache_dir().join("store-icons");
    let _ = fs::create_dir_all(&dir);
    let sources: Vec<PathBuf> = todo.iter().map(|a| PathBuf::from(&a.icf)).collect();
    let next = AtomicUsize::new(0);
    let worker = || {
        let mut done = Vec::new();
        loop {
            let i = next.fetch_add(1, Ordering::Relaxed);
            let Some(src) = sources.get(i) else { break };
            done.push((i, to_png(src, &dir).unwrap_or_default()));
        }
        done
    };
    let count = thread::available_parallelism().map_or(4, usize::from);
    let mut png = vec![String::new(); sources.len()];
    thread::scope(|s| {
        let workers: Vec<_> = (0..count).map(|_| s.spawn(worker)).collect();
        for (i, path) in workers.into_iter().flat_map(|w| w.join().unwrap_or_default()) {
            png[i] = path;
        }
    });
    for (app, path) in todo.into_iter().zip(png) {
        app.icf = path;
    }
}

fn to_png(src: &Path, dir: &Path) -> Option<String> {
    let stem = src.file_stem()?.to_string_lossy();
    let dst = dir.join(format!("{stem}.png"));
    if !dst.exists() {
        let tmp = dir.join(format!("{stem}.png.{}.tmp.png", std::process::id()));
        let status =
            Command::new("djxl").arg(src).arg(&tmp).stdout(Stdio::null()).stderr(Stdio::null()).status().ok()?;
        if !status.success() || fs::rename(&tmp, &dst).is_err() {
            let _ = fs::remove_file(&tmp);
            return None;
        }
    }
    Some(dst.to_string_lossy().into_owned())
}

/// Aplicaciones de AppStream; se guardan hasta que cambien sus archivos o el idioma.
fn appstream(lang: &str) -> Vec<App> {
    let files = appstream_files();
    if files.is_empty() {
        return Vec::new();
    }
    // en nanosegundos enteros: un f64 no siempre vuelve igual del JSON
    let modified = |p: &PathBuf| {
        let t = fs::metadata(p).and_then(|m| m.modified()).unwrap_or(SystemTime::UNIX_EPOCH);
        t.duration_since(UNIX_EPOCH).map_or(0, |d| d.as_nanos() as u64)
    };
    let stamp = json!([lang, files.iter().map(|p| json!([p, modified(p)])).collect::<Vec<_>>()]);
    let path = cache_dir().join("store-appstream.json");
    if let Some(cache) = file::read::<Cache>(&path).filter(|c| c.stamp == stamp) {
        return cache.apps;
    }
    let mut seen = HashSet::new();
    let mut apps = Vec::new();
    for xml in files.iter().filter_map(|p| read_xml(p)) {
        apps.extend(parse_components(&xml, lang, &mut seen));
    }
    convert_icons(&mut apps);
    let cache = Cache { stamp, apps };
    let _ = file::write_atomic(&path, &cache);
    cache.apps
}

// ---------------------------------------------------------------- catálogo

#[derive(Serialize)]
pub struct Catalog {
    pkgs: Vec<Package>,
    /// solo lo que pacman conoce: AppStream puede ser más antiguo que su base
    apps: Vec<App>,
    appstream: bool,
    locked: bool,
    multilib: bool,
}

pub fn catalog(lang: &str) -> Catalog {
    let (mut pkgs, apps, pop) = thread::scope(|s| {
        let local = s.spawn(|| parse_search(&pacman(&["-Qs"])));
        let explicit = s.spawn(|| pacman(&["-Qeq"]));
        let apps = s.spawn(|| appstream(lang));
        let pop = s.spawn(|| file::read::<Popularity>(&popularity_file()).unwrap_or_default().pop);
        let repo = parse_search(&pacman(&["-Ss"]));
        let explicit = explicit.join().unwrap_or_default();
        let pkgs = merge(repo, local.join().unwrap_or_default(), &explicit.split_whitespace().collect());
        (pkgs, apps.join().unwrap_or_default(), pop.join().unwrap_or_default())
    });
    for p in &mut pkgs {
        p.pp = pop.get(&p.n).cloned();
    }
    let known: HashSet<&str> = pkgs.iter().map(|p| p.n.as_str()).collect();
    let appstream = !apps.is_empty();
    let apps = apps.into_iter().filter(|a| known.contains(a.p.as_str())).collect();
    Catalog {
        apps,
        appstream,
        locked: Path::new("/var/lib/pacman/db.lck").exists(),
        multilib: pkgs.iter().any(|p| p.r == "multilib"),
        pkgs,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn search_output_and_merge() {
        let repo = parse_search(
            "core/bash 5.3-1 (base devel) [installed]\n    The shell\nextra/vim 9.2-1 [installed: 9.1-1]\n    Editor\nextra/zsh 5.9-5\n    Other\n",
        );
        let installed: Vec<_> = repo.iter().map(|p| p.i.as_str()).collect();
        assert_eq!(installed, ["5.3-1", "9.1-1", ""]);
        assert_eq!((repo[0].r.as_str(), repo[0].d.as_str()), ("core", "The shell"));
        let local = parse_search("local/bash 5.3-1\n    The shell\nlocal/mine 1-1\n    Propio\n");
        let all = merge(repo, local, &HashSet::from(["mine"]));
        assert_eq!(all.len(), 4);
        assert_eq!((all[3].r.as_str(), all[3].i.as_str(), all[3].e), ("aur", "1-1", true));
        assert!(!all[0].e);
    }

    #[test]
    fn info_keeps_continuations_and_first_package() {
        let sync = parse_info(
            "Repository      : extra\nName            : vim\nURL             : None\nDepends On      : a  b>=2\nOptional Deps   : x: uno\n                  y: dos\n\nRepository      : otro\n",
        );
        let v = describe("vim", &HashMap::new(), &sync, "");
        assert_eq!(v["repo"], "extra");
        assert_eq!(v["url"], "");
        assert_eq!(v["depends"], json!(["a", "b>=2"]));
        assert_eq!(v["optdepends"], "x: uno\ny: dos");
        assert_eq!(v["installed"], false);
        let local =
            parse_info("Name            : mine\nRequired By     : None\nInstall Reason  : Explicitly installed\n");
        let v = describe("mine", &local, &HashMap::new(), "/usr/share/applications/mine.desktop\n/usr/bin/mine\n");
        assert_eq!((&v["repo"], &v["requiredBy"]), (&json!("aur"), &json!([])));
        assert_eq!((&v["explicit"], &v["desktop"]), (&json!(true), &json!(["mine"])));
    }

    #[test]
    fn names_that_pacman_could_read_as_options_are_rejected() {
        for bad in ["", "-Syu", "--root", "a b", "a;b", "../x", "é"] {
            assert!(!valid_name(bad), "{bad}");
            assert_eq!(info(bad)["error"], "invalid package name");
        }
        assert!(["gtk4", "libstdc++", "a@b_c.d-e"].iter().all(|n| valid_name(n)));
    }

    #[test]
    fn aur_rows_are_sorted_and_tolerate_nulls() {
        let data = json!({ "results": [
            { "Name": "a", "Popularity": 1.006, "Description": null, "OutOfDate": null },
            { "Name": "b", "Popularity": 9, "NumVotes": 3, "OutOfDate": 1700000000, "Maintainer": "m" },
        ]});
        let v = aur_results(&data);
        assert_eq!(v["results"][0]["n"], "b");
        assert_eq!(v["results"][0]["ood"], true);
        assert_eq!((&v["results"][1]["pop"], &v["results"][1]["d"]), (&json!(1.01), &json!("")));
        assert_eq!(aur(" x ")["results"], json!([]));
        assert_eq!(escape("c++ ñ/"), "c%2B%2B%20%C3%B1%2F");
    }

    #[test]
    fn appstream_components() {
        let xml = r#"<components origin="o">
<component type="desktop-application"><id>x.desktop</id><name>X</name><name xml:lang="vi">Ích</name>
<summary>Hi</summary><summary xml:lang="vi_VN">Chào</summary>
<description><p>Uno <b>dos</b></p><ul><li>tres</li></ul></description><pkgname>x</pkgname>
<launchable type="desktop-id">x.desktop</launchable><icon type="stock">xi</icon>
<categories><category>Game</category></categories>
<keywords><keyword>k</keyword><keyword xml:lang="fr">f</keyword><keyword>k</keyword></keywords>
<screenshots><screenshot><image type="thumbnail">t</image><image type="source">s</image></screenshot></screenshots>
<url type="homepage">u</url></component>
<component type="desktop"><name>Repetido</name><pkgname>x</pkgname></component>
<component type="font"><pkgname>f</pkgname></component></components>"#;
        let apps = parse_components(xml, "vi", &mut HashSet::new());
        assert_eq!(apps.len(), 1);
        let a = &apps[0];
        assert_eq!((a.n.as_str(), a.s.as_str(), a.desc.as_str()), ("X", "Chào", "Uno dos\n\n• tres"));
        assert_eq!((a.icn.as_str(), a.dsk.as_str(), a.k.as_str(), a.u.as_str()), ("xi", "x", "k", "u"));
        assert_eq!((&a.sh, &a.c, a.con), (&vec!["s".to_string()], &vec!["Game".to_string()], false));
        assert!(parse_components("<roto", "vi", &mut HashSet::new()).is_empty());
    }
}
