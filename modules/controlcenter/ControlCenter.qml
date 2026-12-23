import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import qs.services
import qs.components
import "../notifications"

// macOS-style Control Center: separate glass modules (no shared frame) in a
// 4-column grid: Wi-Fi, Bluetooth, music, Focus, display, sound and
// shortcuts. The Wi-Fi and Bluetooth pages remain inside a glass panel.
PanelWindow {
    id: win

    readonly property bool open: Shell.controlCenterOpen
    property real progress: 0
    visible: open || progress > 0.001
    // Open: smooth deceleration (no bounce); close: faster and without surprises.
    // If you change your mind halfway, it starts from the current value (no jumps).
    onOpenChanged: {
        anim.stop();
        anim.to = open ? 1 : 0;
        anim.duration = open ? 360 : 190;
        anim.easing.type = open ? Easing.OutQuint : Easing.InOutCubic;
        anim.restart();
    }
    NumberAnimation { id: anim; target: win; property: "progress" }
    screen: Wm.screen
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quantum-panel"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    // Covers the whole screen (transparent) to close on a click outside the panel
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Normal
    color: "transparent"

    MouseArea {
        anchors.fill: parent
        enabled: win.open
        onClicked: Shell.controlCenterOpen = false
    }

    readonly property var player: Mpris.players.values.find(p => p.isPlaying) ?? Mpris.players.values[0] ?? null
    readonly property bool wifiPage: Shell.wifiPage
    readonly property bool btPage: Shell.btPage
    readonly property bool subPage: wifiPage || btPage
    readonly property real contentHeight: wifiPage ? wifiPageLayout.implicitHeight : btPage ? btPageLayout.implicitHeight : grid.implicitHeight

    // Grid measurements: square cell and spacing
    readonly property int cell: 76
    readonly property int gap: 12
    readonly property int wide: cell * 2 + gap          // 2-column module
    readonly property int full: cell * 4 + gap * 3     // total width

    // Colors: glass module and active button (white with accent icon, like macOS)
    readonly property color modBg: Theme.glassPanel
    readonly property color modBorder: Theme.glassBorder
    readonly property color onBg: Qt.rgba(1, 1, 1, 0.94)
    readonly property color onFg: "#007aff"

    // ---------------------------------------------------------------- content
    Item {
        id: panel
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: 6
        anchors.rightMargin: 10
        width: win.subPage ? 400 : win.full
        height: Math.min(win.contentHeight + (win.subPage ? 36 : 0), parent.height - 16)
        focus: true

        MouseArea { anchors.fill: parent }  // clicks inside do not close the panel
        Keys.onEscapePressed: {
            if (win.wifiPage)
                Shell.wifiPage = false;
            else if (win.btPage)
                Shell.btPage = false;
            else
                Shell.controlCenterOpen = false;
        }

        // Grows from the top right corner (where the bar's icon group is):
        // scales up a bit, drops a few pixels and fades in faster than the movement.
        opacity: Math.max(0, Math.min(1, win.progress * 1.8))
        scale: 0.9 + 0.1 * win.progress
        transformOrigin: Item.TopRight
        transform: Translate { y: (1 - win.progress) * -10 }
        layer.enabled: win.progress > 0.001 && win.progress < 0.999   // animates as a single layer: no flicker between modules
        layer.smooth: true

        // glass background only for the Wi-Fi / Bluetooth pages
        Card {
            anchors.fill: parent
            visible: win.subPage
        }

        Flickable {
            id: flick
            anchors.fill: parent
            anchors.margins: win.subPage ? 18 : 0
            contentHeight: win.contentHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            // ------------------------------------------------ main page
            ColumnLayout {
                id: grid
                width: win.full
                visible: !win.subPage
                spacing: win.gap

                // Rows 1-2: Wi-Fi + Bluetooth / Night Light  |  Music
                RowLayout {
                    spacing: win.gap
                    ColumnLayout {
                        spacing: win.gap
                        CcPill {
                            icon: Net.icon
                            title: "Wi-Fi"
                            subtitle: Net.label
                            on: Net.wifiEnabled
                            onIconClicked: Net.toggleWifi()
                            onClicked: Shell.openWifi()
                        }
                        RowLayout {
                            spacing: win.gap
                            CcCircle {
                                icon: Bt.icon
                                on: Bt.enabled
                                onClicked: Bt.toggle()
                                onRightClicked: Shell.openBluetooth()
                            }
                            CcCircle {
                                icon: "nightlight"
                                on: Settings.display.nightLight
                                onClicked: Shell.toggleNightLight()
                                onRightClicked: Shell.personalizePage("display")
                            }
                        }
                    }
                    // Music
                    CcModule {
                        implicitWidth: win.wide
                        implicitHeight: win.wide
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 2
                            Rectangle {
                                implicitWidth: 52
                                implicitHeight: 52
                                radius: 12
                                color: Theme.glassTile
                                clip: true
                                Image {
                                    anchors.fill: parent
                                    source: win.player?.trackArtUrl ?? ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                }
                                Icon {
                                    anchors.centerIn: parent
                                    visible: !(win.player?.trackArtUrl)
                                    text: "music_note"
                                    color: Theme.fgMuted
                                }
                            }
                            Item { Layout.fillHeight: true }
                            Txt {
                                Layout.fillWidth: true
                                text: win.player ? (win.player.trackTitle || I18n.t("Untitled")) : I18n.t("Not playing")
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Txt {
                                Layout.fillWidth: true
                                visible: win.player !== null
                                text: win.player?.trackArtist || win.player?.identity || ""
                                color: Theme.fgMuted
                                font.pixelSize: Theme.textSmall
                                elide: Text.ElideRight
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.topMargin: 4
                                opacity: win.player ? 1 : 0.4
                                Repeater {
                                    model: [
                                        { i: "fast_rewind", f: () => win.player?.previous() },
                                        { i: win.player?.isPlaying ? "pause" : "play_arrow", f: () => win.player?.togglePlaying() },
                                        { i: "fast_forward", f: () => win.player?.next() }
                                    ]
                                    Icon {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        text: modelData.i
                                        size: 28
                                        fill: 1
                                        color: Theme.fg
                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: win.player !== null
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: parent.modelData.f()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Row 3: Focus (Do Not Disturb) + game mode + tile
                RowLayout {
                    spacing: win.gap
                    CcPill {
                        icon: Settings.notifications.dnd ? "do_not_disturb_on" : "dark_mode"
                        title: I18n.t("Focus")
                        subtitle: Settings.notifications.dnd ? I18n.t("On") : ""
                        on: Settings.notifications.dnd
                        onIconClicked: Settings.set("notifications", "dnd", !Settings.notifications.dnd)
                        onClicked: Settings.set("notifications", "dnd", !Settings.notifications.dnd)
                    }
                    CcCircle {
                        icon: "sports_esports"
                        on: Shell.gameMode
                        onClicked: Shell.setGameMode(!Shell.gameMode)
                    }
                    CcCircle {
                        icon: "grid_view"
                        on: Settings.windows.tiling
                        onClicked: Settings.set("windows", "tiling", !Settings.windows.tiling)
                    }
                }

                // Hide the top bar and dock (they peek out when the mouse reaches the edge)
                CcPill {
                    Layout.fillWidth: true
                    icon: Settings.layout.chromeHidden ? "visibility_off" : "visibility"
                    title: I18n.t("Hide menu bar and dock")
                    subtitle: Settings.layout.chromeHidden ? I18n.t("On") : ""
                    on: Settings.layout.chromeHidden
                    onIconClicked: Settings.setPath("layout.chromeHidden", !Settings.layout.chromeHidden)
                    onClicked: Settings.setPath("layout.chromeHidden", !Settings.layout.chromeHidden)
                }

                // Display
                CcSliderModule {
                    visible: Brightness.available
                    title: I18n.t("Display")
                    leftIcon: "light_mode"
                    rightIcon: "brightness_high"
                    value: Brightness.value
                    onMoved: v => Brightness.set(v)
                }

                // Sound
                CcSliderModule {
                    title: I18n.t("Volume")
                    leftIcon: Audio.muted ? "volume_off" : "volume_down"
                    rightIcon: "volume_up"
                    value: Audio.muted ? 0 : Audio.volume
                    onMoved: v => Audio.setVolume(v)
                    onLeftClicked: Audio.toggleMute()
                }

                // Shortcut row: dark mode, energy, settings, power
                RowLayout {
                    spacing: win.gap
                    CcCircle {
                        icon: "contrast"
                        on: Theme.dark
                        onClicked: Settings.set("appearance", "mode", Theme.dark ? "light" : "dark")
                        onRightClicked: Shell.personalizePage("appearance")
                    }
                    CcCircle {
                        id: power
                        readonly property var profiles: [PowerProfile.PowerSaver, PowerProfile.Balanced, PowerProfile.Performance]
                        readonly property int current: profiles.indexOf(PowerProfiles.profile)
                        icon: current < 0 ? "battery_unknown" : ["eco", "balance", "bolt"][current]
                        on: PowerProfiles.profile === PowerProfile.Performance
                        opacity: current < 0 ? 0.5 : 1
                        onClicked: {
                            let next = (current + 1) % 3;
                            if (profiles[next] === PowerProfile.Performance && !PowerProfiles.hasPerformanceProfile)
                                next = 0;
                            PowerProfiles.profile = profiles[next];
                        }
                    }
                    CcCircle {
                        icon: "settings"
                        onClicked: { Shell.closeAll(); Shell.personalize(); }
                    }
                    CcCircle {
                        icon: "power_settings_new"
                        onClicked: Shell.toggleSession()
                    }
                }

                // Notifications: only if there are any, in their own module
                CcModule {
                    Layout.fillWidth: true
                    visible: Notifs.count > 0
                    implicitHeight: notifCol.implicitHeight + 28
                    ColumnLayout {
                        id: notifCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 14
                        spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            Txt { Layout.fillWidth: true; text: I18n.t("Notifications"); font.weight: Font.DemiBold }
                            Txt {
                                text: I18n.t("Clear all")
                                color: Theme.primary
                                font.weight: Font.DemiBold
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Notifs.clearAll()
                                }
                            }
                        }
                        Repeater {
                            model: Notifs.list
                            NotifCard {
                                required property var modelData
                                Layout.fillWidth: true
                                notif: modelData
                            }
                        }
                    }
                }
            }

            // Wi-Fi networks page
            ColumnLayout {
                id: wifiPageLayout
                width: flick.width
                visible: win.wifiPage
                spacing: 14

                WifiView {}
            }

            // Bluetooth devices page
            ColumnLayout {
                id: btPageLayout
                width: flick.width
                visible: win.btPage
                spacing: 14

                BtView {}
            }
        }
    }
}
