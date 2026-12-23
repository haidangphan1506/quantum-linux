pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services

// Window manager (Wayfire) through standard Wayland protocols:
// open windows for the taskbar and the screen on which to show panels.
Singleton {
    id: root

    readonly property var windows: ToplevelManager.toplevels.values
    readonly property var active: ToplevelManager.activeToplevel

    // Panels open on the active window's screen (or the first).
    readonly property var screen: active?.screens?.[0] ?? Quickshell.screens[0]

    // The shell's own windows (Personalize) arrive as "org.quickshell", but the
    // system ships its own org.quickshell.desktop (Quickshell icon): prefer
    // Personalize's, otherwise the window and bar show the wrong icon.
    // Within org.quickshell, the "Claude Agents City" window (apps/agentoffice) belongs to another app:
    // it is told apart by title and uses the claude-agentoffice .desktop.
    readonly property string officeTitle: "Claude Agents City"
    // "Claude Agent HQ" (apps/agenthq) is also org.quickshell: uses the claude-agenthq .desktop.
    readonly property string hqTitle: "Claude Agent HQ"

    // title (optional): window title; needed to tell org.quickshell windows apart.
    function entryFor(appId: string, title): var {
        if (appId === "org.quickshell") {
            if (title === root.officeTitle)
                return DesktopEntries.byId("claude-agentoffice") ?? DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
            if (title === "Activity Monitor")
                return DesktopEntries.byId("quantum-activitymonitor") ?? DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
            if (title === "Quantum Store")
                return DesktopEntries.byId("quantum-store") ?? DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
            if (title === "Quantum VPS")
                return DesktopEntries.byId("quantum-vps") ?? DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
            if (title === "Quantum Learn")
                return DesktopEntries.byId("quantum-learn") ?? DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
            if (title === root.hqTitle)
                return DesktopEntries.byId("claude-agenthq") ?? DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
            return DesktopEntries.byId("quantum-personalize") ?? DesktopEntries.heuristicLookup(appId);
        }
        return DesktopEntries.heuristicLookup(appId);
    }

    function iconFor(appId: string, title): string {
        return root.entryFor(appId, title)?.icon ?? appId;
    }

    // Taskbar groups: pinned first (in their order), then the
    // other open ones. Each group: { id, name, icon, entry, pinned, wins }.
    // Cached and recalculated only when real state changes (avoids flicker).
    property var groups: []
    // true while a dock icon is being dragged: recalculating would recreate the buttons mid-drag;
    // changes stay pending and apply on release
    property bool holdGroups: false
    property bool groupsPending: false
    onHoldGroupsChanged: if (!holdGroups && groupsPending) updateGroups()

    function updateGroups(): void {
        if (root.holdGroups) { root.groupsPending = true; return; }
        root.groupsPending = false;
        const pinned = (Settings.dock.pinned ?? []).slice();
        const out = [];
        const byId = {};
        const add = (id, entry, isPinned) => {
            const g = { id, entry, pinned: isPinned, wins: [],
                        name: entry?.name ?? root.nameFor(id), icon: entry?.icon ?? root.iconFor(id) };
            byId[id] = g;
            out.push(g);
            return g;
        };
        for (let i = 0; i < pinned.length; i++) {
            const pid = pinned[i];
            // only apps that exist on the system (uninstalled ones are not shown;
            // Apps.cleanPinned() removes them from the list)
            const e = DesktopEntries.byId(pid);
            if (e && !byId[e.id])
                add(e.id, e, true);
        }
        const nPinned = out.length;
        for (let i = 0; i < root.windows.length; i++) {
            const w = root.windows[i];
            const e = root.entryFor(w.appId, w.title);
            const id = e?.id ?? w.appId;
            const g = byId[id] ?? add(id, e, false);
            if (g.wins.indexOf(w) === -1)
                g.wins.push(w);
        }
        // unpinned open apps keep the order you gave them by dragging (in memory);
        // new ones go at the end, in the order they arrived
        const open = out.slice(nPinned);
        const rank = id => { const k = root.openOrder.indexOf(id); return k >= 0 ? k : 1e6; };
        open.sort((a, b) => rank(a.id) - rank(b.id));
        groups = out.slice(0, nPinned).concat(open);
    }

    // Order of unpinned open apps (memory only; lost on shell restart)
    property var openOrder: []

    Component.onCompleted: updateGroups()
    onWindowsChanged: updateGroups()
    Connections {
        target: ToplevelManager.toplevels
        function onValuesChanged(): void { root.updateGroups(); }
    }
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged(): void { root.updateGroups(); }
    }
    Connections {
        target: Settings.dock
        function onPinnedChanged(): void { root.updateGroups(); }
    }

    function togglePin(id: string): void {
        const list = (Settings.dock.pinned ?? []).slice();
        const i = list.indexOf(id);
        if (i >= 0) list.splice(i, 1);
        else list.push(id);
        Settings.setPinned(list);
    }

    // Moves a bar app to position "to" (index among all icons, as shown).
    // Pinned ones go first: if dropped inside the pinned block it becomes pinned; if after,
    // it is unpinned (open, unpinned). So dragging an open app (brave, herdr…) to the
    // pinned area pins it, and dragging a pinned one to the open area unpins it.
    function moveGroup(id: string, to: int): void {
        const moved = root.groups.find(g => g.id === id);
        if (!moved) return;
        const others = root.groups.filter(g => g.id !== id);
        const pinnedOthers = others.filter(g => g.pinned).length;
        const t = Math.max(0, Math.min(others.length, to));
        // only an app with a .desktop can be pinned (otherwise it would not survive recalculation)
        const pinnedNow = t <= pinnedOthers && !!moved.entry;
        const ids = others.map(g => g.id);
        ids.splice(t, 0, id);
        const pinnedIds = [], openIds = [];
        for (const x of ids) {
            const isPinned = x === id ? pinnedNow : others.find(g => g.id === x).pinned;
            (isPinned ? pinnedIds : openIds).push(x);
        }
        root.openOrder = openIds;
        Settings.setPinned(pinnedIds);
        root.updateGroups();
    }

    function nameFor(appId: string, title): string {
        if (appId === "org.quickshell" && title === "Activity Monitor") return "Activity Monitor";
        // separate apps (their own Quickshell process): the name is their window title
        if (appId === "org.quickshell" && (title === "Quantum Store" || title === "Quantum Learn" || title === root.hqTitle)) return title;
        if (appId === "org.quickshell" && title !== root.officeTitle) return I18n.t("System Settings");
        return root.entryFor(appId, title)?.name ?? appId;
    }

    // Hyprland has no "minimized": hyprlands/minimize.lua moves the window to the hidden
    // workspace "special:minimized" when minimizing is requested. Read from there.
    readonly property string minimizedWs: "special:minimized"
    readonly property var minimizedWins: Hyprland.toplevels.values
        .filter(t => t.workspace?.name === root.minimizedWs)
        .map(t => t.wayland)

    function isMinimized(win: var): bool {
        return !!win && (win.minimized || root.minimizedWins.indexOf(win) >= 0);
    }

    // Like macOS: minimized windows go right of the dock divider,
    // each with its own icon (the app stays in place with the "open" dot).
    readonly property var minimizedItems: root.windows
        .filter(w => root.isMinimized(w))
        .map(w => ({ win: w, appId: w.appId, title: w.title,
                     icon: root.iconFor(w.appId, w.title) }))

    // Click on a dock icon: toggles show/hide. If the app is in front, its visible windows
    // are minimized; otherwise it is activated (or a minimized one restored).
    function activateGroup(g: var): void {
        if (g.wins.some(w => w.activated && !root.isMinimized(w))) {
            g.wins.filter(w => !root.isMinimized(w)).forEach(w => root.minimize(w));
            return;
        }
        const w = g.wins.find(x => !root.isMinimized(x)) ?? g.wins[0];
        root.focus(w);
    }

    // Minimize / restore: requested via wlr-foreign-toplevel and Hyprland (minimize.lua) does it.
    function minimize(win: Toplevel): void { win.minimized = true; }
    function restore(win: Toplevel): void { win.minimized = false; }

    // Activate without moving the cursor and raising the window above the others: the "activate" of
    // Hyprland's wlr-foreign-toplevel always warps the cursor to the window, so
    // cael_activate() from hyprlands/minimize.lua is used. Without a Hyprland address, the normal activate.
    function hyprAddress(win: Toplevel): string {
        const t = Hyprland.toplevels.values.find(h => h.wayland === win);
        const a = t?.address ?? "";
        return a === "" ? "" : (a.startsWith("0x") ? a : "0x" + a);
    }
    function activate(win: Toplevel, warp = false): void {
        const a = root.hyprAddress(win);
        if (a) Quickshell.execDetached(["hyprctl", "eval", `cael_activate('${a}', ${warp})`]);
        else win.activate();
    }

    // Focus a window; if minimized, it first returns from the dock (as in macOS).
    function focus(win: Toplevel, warp = false): void {
        if (root.isMinimized(win)) root.restore(win);
        else root.activate(win, warp);
    }

    // Click on the dock menu header: toggles 3/4 <-> full for the app's window
    // (the active one, or the first non-minimized). Uses cael_toggle_size from hyprlands/minimize.lua.
    function toggleSizeGroup(g: var): void {
        if (!g || g.wins.length === 0) return;
        const w = g.wins.find(x => x.activated && !root.isMinimized(x))
            ?? g.wins.find(x => !root.isMinimized(x)) ?? g.wins[0];
        const a = root.hyprAddress(w);
        if (a) Quickshell.execDetached(["hyprctl", "eval", `cael_toggle_size('${a}')`]);
    }

    // Click on the dock: if already active it minimizes, if minimized it returns, otherwise it is focused.
    function toggle(win: Toplevel): void {
        if (root.isMinimized(win))
            root.restore(win);
        else if (win.activated)
            root.minimize(win);
        else
            root.activate(win);
    }

    function logout(): void {
        Quickshell.execDetached(["sh", "-c", "loginctl terminate-session \"$XDG_SESSION_ID\""]);
    }
}
