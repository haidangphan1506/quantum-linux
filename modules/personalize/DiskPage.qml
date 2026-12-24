import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.services
import qs.components

// Detalles del disco: cada disco físico con sus particiones (dónde están montadas,
// sistema de archivos, espacio usado y libre, inodos). El reparto por tipo de
// archivo está en Almacenamiento (StoragePage).
ColumnLayout {
    id: page
    spacing: 16

    property var disks: []
    property bool loading: true

    function size(b: real): string {
        return b >= 1e12 ? (b / 1e12).toFixed(2) + " TB" : b >= 1e9 ? (b / 1e9).toFixed(b >= 1e11 ? 0 : 1) + " GB" : b >= 1e6 ? Math.round(b / 1e6) + " MB" : Math.round(b / 1e3) + " KB";
    }
    function refresh(): void { loading = true; probe.running = true; }
    Component.onCompleted: refresh()

    // lo que hay que mostrar de un disco: las hojas del árbol (particiones, LUKS abierto, LVM)
    function volumes(node: var): var {
        const kids = node.children ?? [];
        return kids.length ? kids.reduce((a, k) => a.concat(volumes(k)), []) : [node];
    }

    function parse(text: string): var {
        const parts = text.split("\n--inodes--\n");
        const inodes = {};
        for (const l of (parts[1] ?? "").split("\n")) {
            const m = l.match(/^\s*(\d+)%\s+(.+)$/);
            if (m) inodes[m[2]] = Number(m[1]);
        }
        let tree = [];
        try { tree = JSON.parse(parts[0]).blockdevices ?? []; } catch (e) { return []; }
        return tree.filter(d => !d.name.startsWith("zram") && Number(d.size) > 0).map(d => {
            const allocated = (d.children ?? []).reduce((a, k) => a + Number(k.size), 0);
            return {
                name: d.model ? d.model.trim() : d.name,
                path: d.path,
                size: Number(d.size),
                usb: d.tran === "usb",
                removable: String(d.rm) === "true" || String(d.rm) === "1",
                kind: d.tran === "nvme" ? "NVMe SSD" : d.tran === "usb" ? "USB" : String(d.rota) === "true" || String(d.rota) === "1" ? "HDD" : "SSD",
                free: allocated > 0 ? Math.max(0, Number(d.size) - allocated) : 0,
                volumes: page.volumes(d).map(v => {
                    const mounts = (v.mountpoints ?? []).filter(m => m);
                    const mounted = v.fssize !== null && v.fssize !== undefined;
                    const main = mounts.includes("/") ? "/" : (mounts[0] ?? "");
                    return {
                        path: v.path,
                        label: v.label ?? "",
                        fs: v.fstype ?? "",
                        size: Number(v.size),
                        mounts: mounts,
                        main: main,
                        mounted: mounted,
                        total: mounted ? Number(v.fssize) : 0,
                        used: mounted ? Number(v.fsused) : 0,
                        avail: mounted ? Number(v.fsavail) : 0,
                        inodes: inodes[main] ?? -1,
                    };
                }),
            };
        });
    }

    Process {
        id: probe
        command: ["sh", "-c", "lsblk -J -b -e 1,7 -o NAME,PATH,SIZE,MODEL,TRAN,ROTA,RM,LABEL,FSTYPE,MOUNTPOINTS,FSSIZE,FSUSED,FSAVAIL; echo '--inodes--'; df --output=ipcent,target 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                page.disks = page.parse(text);
                page.loading = false;
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Txt {
            Layout.fillWidth: true
            text: page.loading ? I18n.t("Leyendo discos…") : page.disks.length === 0 ? I18n.t("No se encontraron discos.") : ""
            color: Theme.fgMuted
        }
        PillButton { text: I18n.t("Volver a leer"); implicitHeight: 28; enabled_: !page.loading; onClicked: page.refresh() }
    }

    Repeater {
        model: page.disks
        Group {
            id: disk
            required property var modelData
            title: modelData.name

            OptionRow {
                title: page.size(disk.modelData.size) + " · " + disk.modelData.kind
                    + (disk.modelData.removable ? " · " + I18n.t("Extraíble") : "")
                help: disk.modelData.path
                    + (disk.modelData.free > 1e8 ? " · " + I18n.t("Sin particionar") + ": " + page.size(disk.modelData.free) : "")
                icon: disk.modelData.usb ? "usb" : "hard_drive"
                iconColor: "#8E8E93"
            }

            Repeater {
                model: disk.modelData.volumes
                ColumnLayout {
                    id: vol
                    required property var modelData
                    readonly property real ratio: modelData.total > 0 ? Math.min(1, modelData.used / modelData.total) : 0
                    Layout.fillWidth: true
                    Layout.topMargin: 10
                    Layout.bottomMargin: 10
                    spacing: 5

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.bottomMargin: 5
                        implicitHeight: 1
                        color: Theme.alpha(Theme.fg, 0.08)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        Txt {
                            Layout.fillWidth: true
                            text: vol.modelData.fs === "swap" ? I18n.t("Memoria de intercambio (swap)")
                                : vol.modelData.main || vol.modelData.label || vol.modelData.path
                            font.weight: Font.DemiBold
                            elide: Text.ElideMiddle
                        }
                        Txt {
                            text: vol.modelData.mounted
                                ? page.size(vol.modelData.used) + " " + I18n.t("usados de") + " " + page.size(vol.modelData.total)
                                : page.size(vol.modelData.size)
                            color: Theme.fgMuted
                        }
                    }
                    Rectangle {
                        visible: vol.modelData.mounted
                        Layout.fillWidth: true
                        implicitHeight: 8
                        radius: 4
                        color: Theme.alpha(Theme.fg, 0.1)
                        Rectangle {
                            width: parent.width * vol.ratio
                            height: parent.height
                            radius: 4
                            color: vol.ratio > 0.9 ? "#FF3B30" : vol.ratio > 0.75 ? "#FF9500" : Theme.accent
                        }
                    }
                    Txt {
                        Layout.fillWidth: true
                        text: [vol.modelData.path, vol.modelData.fs,
                            vol.modelData.mounted ? page.size(vol.modelData.avail) + " " + I18n.t("disponibles") + " · " + Math.round(vol.ratio * 100) + "%"
                                : vol.modelData.fs === "swap" ? "" : I18n.t("Sin montar"),
                            vol.modelData.inodes >= 0 ? I18n.t("Inodos") + " " + vol.modelData.inodes + "%" : ""
                        ].filter(s => s).join(" · ")
                        color: Theme.fgMuted
                        font.pixelSize: Theme.textSmall
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                    }
                    Txt {
                        visible: vol.modelData.mounts.length > 1
                        Layout.fillWidth: true
                        text: I18n.t("Montado en") + ": " + vol.modelData.mounts.join(", ")
                        color: Theme.fgMuted
                        font.pixelSize: Theme.textSmall
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                    }
                }
            }
        }
    }
}
