pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services

// Lista de apps y búsqueda tolerante (sin tildes, por nombre, descripción y palabras clave).
Singleton {
    id: root

    property var lastLaunch: ({})
    property int launchCooldown: 500

    // Todas las apps instaladas (también las NoDisplay), para la página «Aplicaciones».
    // Quickshell no incluye las NoDisplay en `applications`, pero byId() sí las encuentra:
    // se completan con los ids que encuentra el escaneo de .desktop (ver loadPackagesNow).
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

    // Las que aparecen en el menú de apps, en el orden que eligió el usuario.
    readonly property var all: sortByOrder(everything.filter(a => root.isVisible(a)))

    // Orden guardado (ids). Lo que no está en la lista va al final, en el orden de partida (A→Z).
    function sortByOrder(list: var): var {
        const o = Settings.apps.order ?? [];
        const rank = {};
        o.forEach((id, i) => { if (!(id in rank)) rank[id] = i; });
        return list.slice().sort((a, b) => (rank[a.id] ?? o.length) - (rank[b.id] ?? o.length));
    }

    function setOrder(ids: var): void {
        Settings.set("apps", "order", ids);
    }

    // Visible = lo que eligió el usuario; si no eligió nada, lo que dice el .desktop.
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

    // Guarda solo lo que difiere del .desktop: así, si el paquete cambia, se respeta.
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

    // Paquete dueño de cada .desktop: { "<id>": "firefox" | "flatpak" | "local" | "" }
    property var packages: ({})
    property bool packagesLoaded: false
    function loadPackages(): void { loadPackagesNow(); }
    // Al iniciar y cada vez que cambian las apps instaladas (pacman, flatpak…)
    Component.onCompleted: loadPackages()
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged(): void { root.loadPackages(); }
    }
    // quantumd («info», tema de llamadas) busca los .desktop y su paquete sin lanzar procesos
    function loadPackagesNow(): void {
        Daemon.call("info", "apps", null, (r, err) => {
            if (err || !r) return;
            root.packages = r;
            root.packagesLoaded = true;
            root.cleanPinned();
        });
    }

    function normalize(s: string): string {
        return (s ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
    }

    // Búsqueda en quantumd (tema «info», método «search»): normaliza, puntúa y ordena allí.
    // Llega asíncrona: done(lista, consulta). Quien llama compara la consulta para ignorar respuestas viejas.
    function search(query: string, done: var): void {
        const q = (query ?? "").trim();
        const list = root.all;
        if (!q) { done(list, q); return; }
        const apps = list.map(a => ({
            id: a.id, name: a.name ?? "", genericName: a.genericName ?? "",
            keywords: String(a.keywords ?? ""), comment: a.comment ?? "", categories: String(a.categories ?? "")
        }));
        Daemon.call("info", "search", { q: q, apps: apps }, (r, err) => {
            if (err || !Array.isArray(r)) { done([], q); return; }
            const byId = {};
            for (const a of list) byId[a.id] = a;
            done(r.map(id => byId[id]).filter(a => !!a), q);
        });
    }

    // ---------- instaladas / más usadas / fijadas ----------

    // ¿Existe esta app en el sistema? (.desktop encontrado por el escaneo o por Quickshell)
    function installed(id: string): bool {
        if (!id) return false;
        return (id in root.packages) || !!DesktopEntries.byId(id);
    }

    function entry(id: string): var {
        return DesktopEntries.byId(id) ?? null;
    }

    // Apps conocidas que se proponen si aún no hay historial de uso (solo las instaladas)
    readonly property var suggested: ["brave-browser", "firefox", "chromium", "google-chrome", "org.gnome.Nautilus", "thunar",
        "org.kde.dolphin", "kitty", "foot", "Alacritty", "com.mitchellh.ghostty", "code", "code-oss", "codium", "nvim",
        "org.gnome.TextEditor", "spotify", "discord", "steam", "obsidian", "org.pulseaudio.pavucontrol"]

    // Más usadas: por número de aperturas (con un poco de peso a lo reciente); se completa con sugeridas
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

    // Quita de la barra las apps fijadas que no están instaladas y, si quedan pocas,
    // fija las instaladas más usadas. Se hace cuando el escaneo de .desktop terminó.
    // los ajustes pueden leerse después de la lista de apps: limpiar entonces también
    Connections {
        target: Settings
        function onLoadedChanged(): void { Qt.callLater(root.cleanPinned); }
    }

    function cleanPinned(): void {
        if (!Settings.loaded || !root.packagesLoaded || DesktopEntries.applications.values.length === 0) return;
        const before = (Settings.dock.pinned ?? []).slice();
        const nautilus = "org.gnome.Nautilus", files = "quantum-files";
        // «Archivos» de Quantum Linux sustituye a Nautilus solo si está instalado
        let wanted = before;
        if (root.installed(files)) {
            if (!Settings.ui.filesPinned && wanted.includes(nautilus) && !wanted.includes(files))
                wanted = wanted.map(id => id === nautilus ? files : id);
            if (!Settings.ui.filesPinned) Settings.setUi("filesPinned", true);
        } else if (root.installed(nautilus)) {
            wanted = wanted.map(id => id === files ? nautilus : id);
            // versiones anteriores cambiaban Nautilus por «Archivos» aunque no existiera y
            // luego lo quitaban: reponerlo una vez
            if (Settings.ui.filesPinned && !Settings.ui.filesRestored && !wanted.includes(nautilus))
                wanted = [nautilus].concat(wanted);
            if (!Settings.ui.filesRestored) Settings.setUi("filesRestored", true);
        }
        let pins = wanted.filter(id => root.installed(id));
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
        // Ajustes del Sistema es parte del propio shell: se abre directo (sin `qs ... ipc`, cuyo
        // nombre de configuración depende de cómo se instaló y que Quickshell lee solo al iniciar).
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
