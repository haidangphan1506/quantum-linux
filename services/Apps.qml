pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// App list and tolerant search (accent-insensitive, by name, description and keywords).
Singleton {
    id: root

    property var lastLaunch: ({})
    property int launchCooldown: 500

    // All installed apps (including NoDisplay ones), for the "Applications" page.
    // Quickshell does not include NoDisplay ones in `applications`, but byId() does find them:
    // they are completed with the ids found by the .desktop scan (see pkgProc).
    readonly property var everything: {
        const seen = {};
        const out = [];
        for (const a of DesktopEntries.applications.values) {
            seen[a.id] = true;
            out.push(a);
        }
        for (const id of Object.keys(root.packages)) {
            if (seen[id]) continue;
            const e = DesktopEntries.byId(id);
            if (e && !seen[e.id]) {
                seen[e.id] = true;
                out.push(e);
            }
        }
        return out.sort((a, b) => a.name.localeCompare(b.name, I18n.lang));
    }

    // Those shown in the app menu, in the order the user chose.
    readonly property var all: sortByOrder(everything.filter(a => root.isVisible(a)))

    // Saved order (ids). Anything not in the list goes at the end, in the starting order (A→Z).
    function sortByOrder(list: var): var {
        const o = Settings.apps.order ?? [];
        const rank = {};
        o.forEach((id, i) => { if (!(id in rank)) rank[id] = i; });
        return list.slice().sort((a, b) => (rank[a.id] ?? o.length) - (rank[b.id] ?? o.length));
    }

    function setOrder(ids: var): void {
        Settings.set("apps", "order", ids);
    }

    // Visible = what the user chose; if nothing chosen, what the .desktop says.
    function isVisible(app: var): bool {
        const id = app?.id ?? "";
        if ((Settings.apps.hidden ?? []).indexOf(id) >= 0) return false;
        if ((Settings.apps.shown ?? []).indexOf(id) >= 0) return true;
        return !app.noDisplay;
    }

    function isOverridden(app: var): bool {
        const id = app?.id ?? "";
        return (Settings.apps.hidden ?? []).indexOf(id) >= 0 || (Settings.apps.shown ?? []).indexOf(id) >= 0;
    }

    // Stores only what differs from the .desktop: so if the package changes, it is respected.
    function setVisible(app: var, on: bool): void {
        const id = app.id;
        const hidden = (Settings.apps.hidden ?? []).filter(x => x !== id);
        const shown = (Settings.apps.shown ?? []).filter(x => x !== id);
        if (on && app.noDisplay) shown.push(id);
        if (!on && !app.noDisplay) hidden.push(id);
        Settings.set("apps", "hidden", hidden);
        Settings.set("apps", "shown", shown);
    }

    function resetVisibility(): void {
        Settings.set("apps", "hidden", []);
        Settings.set("apps", "shown", []);
    }

    // Package owning each .desktop: { "<id>": "firefox" | "flatpak" | "local" | "" }
    property var packages: ({})
    property bool packagesLoaded: false
    function loadPackages(): void {
        if (!pkgProc.running) pkgProc.running = true;
    }
    // At startup and whenever installed apps change (pacman, flatpak…)
    Component.onCompleted: loadPackages()
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged(): void { root.loadPackages(); }
    }
    Process {
        id: pkgProc
        // Looks up .desktop files in the same XDG directories and asks pacman in one go.
        command: ["sh", "-c",
            "IFS=:; for d in ${XDG_DATA_HOME:-$HOME/.local/share} ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do " +
            "for f in \"$d\"/applications/*.desktop; do [ -e \"$f\" ] || continue; " +
            "id=${f##*/}; id=${id%.desktop}; " +
            "case $f in */flatpak/*) echo \"$id\tflatpak\";; $HOME/*) echo \"$id\tlocal\";; " +
            "*) p=$(pacman -Qoq \"$f\" 2>/dev/null); echo \"$id\t$p\";; esac; done; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = {};
                for (const line of text.split("\n")) {
                    const i = line.indexOf("\t");
                    if (i > 0 && !(line.substring(0, i) in out))   // the first wins, as in XDG
                        out[line.substring(0, i)] = line.substring(i + 1);
                }
                root.packages = out;
                root.packagesLoaded = true;
                root.cleanPinned();
            }
        }
    }

    function normalize(s: string): string {
        return (s ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
    }

    function search(query: string): var {
        const q = normalize(query.trim());
        if (!q)
            return all;
        const scored = [];
        for (let i = 0; i < all.length; i++) {
            const app = all[i];
            const name = normalize(app.name);
            let score = -1;
            if (name.startsWith(q))
                score = 0;
            else if (name.indexOf(" ") >= 0 && name.split(/\s+/).some(w => w.startsWith(q)))
                score = 1;
            else if (name.includes(q))
                score = 2;
            else if (normalize(app.genericName).includes(q) || normalize(app.keywords).includes(q))
                score = 3;
            else if (normalize(app.comment).includes(q) || normalize(app.categories).includes(q))
                score = 4;
            if (score >= 0)
                scored.push({ app: app, score: score });
        }
        scored.sort((a, b) => {
            if (a.score !== b.score)
                return a.score - b.score;
            return a.app.name.localeCompare(b.app.name, I18n.lang);
        });
        const out = [];
        for (let i = 0; i < scored.length; i++)
            out.push(scored[i].app);
        return out;
    }

    // ---------- installed / most used / pinned ----------

    // Does this app exist on the system? (.desktop found by the scan or by Quickshell)
    function installed(id: string): bool {
        if (!id) return false;
        return (id in root.packages) || !!DesktopEntries.byId(id);
    }

    function entry(id: string): var {
        return DesktopEntries.byId(id) ?? null;
    }

    // Known apps suggested while there is no usage history yet (installed only)
    readonly property var suggested: ["brave-browser", "firefox", "chromium", "google-chrome", "org.gnome.Nautilus", "thunar",
        "org.kde.dolphin", "kitty", "foot", "Alacritty", "com.mitchellh.ghostty", "code", "code-oss", "codium", "nvim",
        "org.gnome.TextEditor", "spotify", "discord", "steam", "obsidian", "org.pulseaudio.pavucontrol"]

    // Most used: by launch count (with a little weight for recency); completed with suggested ones
    function frequent(count: int): var {
        const usage = Settings.apps.usage ?? {};
        const now = Date.now();
        const score = id => {
            const u = usage[id];
            if (!u) return 0;
            const days = (now - (u.t ?? 0)) / 86400000;
            return (u.n ?? 0) + Math.max(0, 5 - days);
        };
        const out = [];
        const seen = {};
        const push = id => {
            if (seen[id] || out.length >= count) return;
            const e = root.entry(id);
            if (!e || !root.isVisible(e)) return;
            seen[id] = true;
            out.push(e);
        };
        Object.keys(usage).sort((a, b) => score(b) - score(a)).forEach(push);
        root.suggested.forEach(push);
        return out;
    }

    function isPinned(id: string): bool {
        return (Settings.dock.pinned ?? []).indexOf(id) >= 0;
    }

    // Removes pinned apps that are not installed from the bar and, if few remain,
    // pins the most used installed ones. Done once the .desktop scan has finished.
    function cleanPinned(): void {
        if (!root.packagesLoaded || DesktopEntries.applications.values.length === 0) return;
        const before = (Settings.dock.pinned ?? []).slice();
        let pins = before.filter(id => root.installed(id));
        if (pins.length < 3)
            for (const e of root.frequent(4))
                if (pins.length < 4 && pins.indexOf(e.id) < 0) pins.push(e.id);
        if (pins.join(",") !== before.join(","))
            Settings.setPinned(pins);
    }

    function launch(app: DesktopEntry): void {
        if (!app)
            return;
        const key = app.id || app.name || "";
        const now = Date.now();
        if (key && root.lastLaunch[key] && (now - root.lastLaunch[key]) < root.launchCooldown)
            return;
        root.lastLaunch[key] = now;
        if (app.id) {
            const usage = Object.assign({}, Settings.apps.usage ?? {});
            usage[app.id] = { n: (usage[app.id]?.n ?? 0) + 1, t: now };
            Settings.setUsage(usage);
        }
        // System Settings is part of the shell itself: opened directly (without `qs ... ipc`, whose
        // config name depends on how it was installed and which Quickshell reads only at startup).
        if (app.id === "quantum-activitymonitor") {
            Shell.toggleActivity();
            return;
        }
        if (app.id === "quantum-personalize") {
            Shell.personalize();
            return;
        }
        if (app.runInTerminal) {
            if (app.command && app.command.length > 0)
                Quickshell.execDetached(["kitty", "-e", ...app.command]);
            else
                Quickshell.execDetached(["kitty", "-e", app.exec || ""]);
        } else {
            try {
                app.execute();
            } catch (e) {
                if (app.command && app.command.length > 0)
                    Quickshell.execDetached(app.command);
                else if (app.exec)
                    Quickshell.execDetached(app.exec.split(/\s+/));
            }
        }
    }
}
