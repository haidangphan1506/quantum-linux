import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.components

// Copia de seguridad (como Time Machine): copias fechadas de la carpeta personal en otro
// disco; lo que no cambia se comparte entre copias. Restaurar = abrir la copia y copiar.
ColumnLayout {
    id: page
    spacing: 16

    property var copies: []
    property string folder: ""

    function load(): void {
        if (!Settings.backup.dest) { copies = []; return; }
        list.command = ["sh", "-c", "d=\"$1/quantum-backup/$(uname -n)\"; echo \"$d\"; ls -1r \"$d\" 2>/dev/null | grep -v partial | head -10", "sh", Settings.backup.dest];
        list.running = true;
    }
    Component.onCompleted: load()
    Process {
        id: list
        stdout: StdioCollector {
            onStreamFinished: {
                const l = text.split("\n").filter(x => x);
                page.folder = l[0] ?? "";
                page.copies = l.slice(1);
            }
        }
    }
    Connections { target: Backup; function onRunningChanged(): void { if (!Backup.running) page.load(); } }

    Group {
        title: I18n.t("Disco de copia")
        help: I18n.t("Una carpeta que ya exista, mejor en otro disco (ext4 o btrfs).")
        OptionRow {
            title: I18n.t("Destino")
            RowLayout {
                spacing: 8
                Field { id: dest; implicitWidth: 260; text: Settings.backup.dest; placeholder: "/run/media/…"; onAccepted: save.clicked() }
                PillButton {
                    id: save
                    text: I18n.t("Guardar")
                    implicitHeight: 28
                    onClicked: { Settings.set("backup", "dest", dest.text.trim()); page.load(); }
                }
            }
        }
        OptionRow {
            title: I18n.t("Copiar automáticamente cada día")
            Toggle { checked: Settings.backup.auto; onToggled: c => Settings.set("backup", "auto", c) }
        }
        OptionRow {
            title: I18n.t("Última copia")
            help: Backup.error !== "" ? Backup.error : Backup.last > 0 ? I18n.date(new Date(Backup.last * 1000), "d MMMM yyyy, HH:mm") : I18n.t("Nunca")
            PillButton {
                text: Backup.running ? I18n.t("Copiando…") + " " + Backup.progress + "%" : I18n.t("Copiar ahora")
                primary: true
                implicitHeight: 28
                enabled_: !Backup.running && Settings.backup.dest !== ""
                onClicked: Backup.run()
            }
        }
    }

    Group {
        title: I18n.t("Copias")
        visible: page.copies.length > 0
        Repeater {
            model: page.copies
            OptionRow {
                required property string modelData
                title: modelData.replace("_", " ")
                icon: "history"; iconColor: "#34C759"
                PillButton { text: I18n.t("Abrir"); implicitHeight: 28; onClicked: Quickshell.execDetached(["xdg-open", page.folder + "/" + modelData]) }
            }
        }
    }
}
