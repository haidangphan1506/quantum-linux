//! Fondos de pantalla: lista las carpetas y crea con ffmpeg la miniatura y el póster de los videos.
//! Las rutas van como argumentos (sin shell), así que cualquier nombre de archivo vale.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;

const VIDEO: [&str; 5] = ["mp4", "webm", "mkv", "mov", "m4v"];
const IMAGE: [&str; 4] = ["png", "jpg", "jpeg", "webp"];

fn has_ext(path: &Path, exts: &[&str]) -> bool {
    path.extension().and_then(|e| e.to_str()).is_some_and(|e| exts.iter().any(|x| x.eq_ignore_ascii_case(e)))
}

/// Imágenes y videos de las carpetas (sin entrar en subcarpetas), sin repetir y ordenados.
pub fn list(dirs: &[PathBuf]) -> Vec<String> {
    let mut out: Vec<String> = dirs
        .iter()
        .filter(|d| d.is_absolute())
        .flat_map(|d| fs::read_dir(d).into_iter().flatten().flatten())
        .filter(|e| e.file_type().is_ok_and(|t| t.is_file()))
        .map(|e| e.path())
        .filter(|p| has_ext(p, &IMAGE) || has_ext(p, &VIDEO))
        .filter_map(|p| p.into_os_string().into_string().ok())
        .collect();
    out.sort_by_cached_key(|p| (p.to_lowercase(), p.clone()));
    out.dedup();
    out
}

struct Job {
    video: PathBuf,
    out: PathBuf,
    args: &'static [&'static str],
}

fn jobs(videos: &[PathBuf]) -> Vec<Job> {
    let mut out: Vec<Job> = Vec::new();
    for video in videos.iter().filter(|v| has_ext(v, &VIDEO) && v.is_file()) {
        let (Some(dir), Some(stem)) = (video.parent(), video.file_stem()) else { continue };
        let targets: [(&str, &[&str]); 2] = [(".jpg", &["-vf", "scale=480:-2"]), (".poster.jpg", &["-q:v", "2"])];
        for (suffix, args) in targets {
            let mut name = stem.to_os_string();
            name.push(suffix);
            let target = dir.join("thumbs").join(name);
            // a.mp4 y a.webm comparten miniatura: un solo trabajo
            if !target.exists() && out.iter().all(|j| j.out != target) {
                out.push(Job { video: video.clone(), out: target, args });
            }
        }
    }
    out
}

fn render(job: &Job, n: usize) -> bool {
    let Some(dir) = job.out.parent() else { return false };
    if fs::create_dir_all(dir).is_err() {
        return false;
    }
    // temporal + rename: el shell nunca lee una imagen a medias
    let tmp = dir.join(format!(".tmp-{}-{n}.jpg", std::process::id()));
    // los videos de menos de 3 s no tienen fotograma en el segundo 3
    let done = ["3", "0"].iter().any(|at| {
        let ran = Command::new("ffmpeg")
            .args(["-v", "error", "-nostdin", "-y", "-ss", at, "-i"])
            .arg(&job.video)
            .args(["-frames:v", "1", "-update", "1"]) // -update: un «%» en el nombre es literal
            .args(job.args)
            .arg(&tmp)
            .stdin(Stdio::null())
            .status();
        ran.is_ok_and(|s| s.success()) && tmp.is_file()
    });
    let done = done && fs::rename(&tmp, &job.out).is_ok();
    if !done {
        let _ = fs::remove_file(&tmp);
    }
    done
}

/// Crea lo que falte con `workers` ffmpeg a la vez. Devuelve cuántas imágenes no salieron.
pub fn prepare(videos: &[PathBuf], workers: usize) -> usize {
    let jobs = jobs(videos);
    let (next, failed) = (AtomicUsize::new(0), AtomicUsize::new(0));
    thread::scope(|scope| {
        for _ in 0..workers.clamp(1, jobs.len().max(1)) {
            scope.spawn(|| loop {
                let n = next.fetch_add(1, Ordering::Relaxed);
                let Some(job) = jobs.get(n) else { break };
                if !render(job, n) {
                    failed.fetch_add(1, Ordering::Relaxed);
                }
            });
        }
    });
    failed.into_inner()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn odd_names_are_listed_and_get_thumbnails() {
        let dir = std::env::temp_dir().join(format!("quantum-walls-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("sub")).unwrap();
        let odd = "-a 'b' \"c\" $(d) 50% %d ảnh\nnền";
        let video = dir.join(format!("{odd}.MP4"));
        fs::write(dir.join("x.png"), "").unwrap();
        fs::write(dir.join("x.txt"), "").unwrap();
        // medio segundo: obliga a usar el fotograma 0
        let made = Command::new("ffmpeg")
            .args(["-v", "error", "-f", "lavfi", "-i", "color=c=red:s=64x36:d=0.5", "-c:v", "mpeg4"])
            .arg(&video)
            .status();
        if !made.is_ok_and(|s| s.success()) {
            return; // sin ffmpeg no hay nada que probar
        }
        let found = list(&[dir.clone(), dir.clone(), "relativa".into()]);
        assert_eq!(found, [video.to_str().unwrap(), dir.join("x.png").to_str().unwrap()]);
        assert_eq!(prepare(std::slice::from_ref(&video), 4), 0);
        for suffix in [".jpg", ".poster.jpg"] {
            assert!(dir.join("thumbs").join(format!("{odd}{suffix}")).is_file(), "{suffix}");
        }
        assert_eq!(fs::read_dir(dir.join("thumbs")).unwrap().count(), 2, "sin temporales");
        assert!(jobs(&[video]).is_empty(), "no se rehacen");
        fs::remove_dir_all(dir).unwrap();
    }
}
