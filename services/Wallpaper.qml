pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Video wallpapers (mp4/webm/mkv/mov): the desktop background loops them without
// sound; elsewhere (lock, Mission Control, previews) a still image is used:
//   <folder>/thumbs/<name>.jpg           480 px thumbnail (pickers)
//   <folder>/thumbs/<name>.poster.jpg  full-size frame
// If missing, prepare() creates them with ffmpeg and signals thumbsReady().
Singleton {
    id: root

    readonly property var videoExts: ["mp4", "webm", "mkv", "mov", "m4v"]
    // for `find`: -iname '*.mp4' -o ...
    readonly property string findExpr: ["png", "jpg", "jpeg", "webp"].concat(videoExts).map(e => `-iname '*.${e}'`).join(" -o ")

    signal thumbsReady

    function isVideo(path: string): bool {
        const m = /\.([^./]+)$/.exec(path ?? "");
        return !!m && videoExts.indexOf(m[1].toLowerCase()) >= 0;
    }

    function _thumbBase(path: string): string {
        const dir = path.substring(0, path.lastIndexOf("/"));
        const name = path.substring(path.lastIndexOf("/") + 1).replace(/\.[^.]+$/, "");
        return dir + "/thumbs/" + name;
    }
    function thumb(path: string): string { return "file://" + _thumbBase(path) + ".jpg"; }

    // Still image to show the wallpaper where video is not played ("" if no file wallpaper)
    function still(path: string): string {
        if (!path || !path.startsWith("/")) return "";
        return "file://" + (isVideo(path) ? _thumbBase(path) + ".poster.jpg" : path);
    }

    // creates thumbnail and poster for videos that lack them
    function prepare(paths: var): void {
        const vids = (paths ?? []).filter(p => isVideo(p));
        if (vids.length === 0 || gen.running) return;
        gen.command = ["sh", "-c",
            'for v in "$@"; do d=$(dirname "$v")/thumbs; n=$(basename "${v%.*}"); mkdir -p "$d"; ' +
            '[ -f "$d/$n.jpg" ] || ffmpeg -v error -y -ss 3 -i "$v" -frames:v 1 -vf scale=480:-2 "$d/$n.jpg" </dev/null; ' +
            '[ -f "$d/$n.poster.jpg" ] || ffmpeg -v error -y -ss 3 -i "$v" -frames:v 1 -q:v 2 "$d/$n.poster.jpg" </dev/null; done',
            "sh"].concat(vids);
        gen.running = true;
    }
    Process {
        id: gen
        onExited: root.thumbsReady()
    }
}
