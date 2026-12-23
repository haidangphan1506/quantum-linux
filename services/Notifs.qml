pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Services.Notifications

// Notification server: history and popups.
Singleton {
    id: root

    readonly property var list: server.trackedNotifications.values
    readonly property int count: list.length
    property list<Notification> popups: []
    readonly property bool dnd: Settings.notifications.dnd

    function dismissPopup(n: Notification): void {
        popups = popups.filter(p => p !== n);
    }

    function clearAll(): void {
        for (const n of list.slice())
            n.dismiss();
        popups = [];
    }

    NotificationServer {
        id: server

        keepOnReload: false
        actionsSupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: n => {
            n.tracked = true;
            // app list for Settings → Notifications (like "App Notifications" in macOS)
            const app = n.appName || "";
            const known = Settings.notifications.apps ?? [];
            if (app && !known.includes(app))
                Settings.set("notifications", "apps", known.concat([app]).slice(-60));
            const muted = (Settings.notifications.muted ?? []).includes(app);
            if ((!root.dnd && !muted) || n.urgency === NotificationUrgency.Critical) {
                root.popups = [n, ...root.popups].slice(0, 5);
                // Quantum notices (errors, downloads) already play their own sound
                if (app !== "Quantum") Sounds.play("notification");
            }
            n.closed.connect(() => root.dismissPopup(n));
        }
    }
}
