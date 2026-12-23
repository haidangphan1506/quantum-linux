import QtQuick
import QtQuick.Effects
import QtMultimedia
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.components

// Wallpaper on each monitor. When changed, the new one is revealed with a
// circle growing from the center, with a ring of light on its edge.
Variants {
    model: Quickshell.screens

    PanelWindow {
        id: win

        required property ShellScreen modelData
        // "quantum:live" = live background (the animated Quantum atom); otherwise, an image
        readonly property bool live: Settings.appearance.wallpaper === "quantum:live"
        // video: its poster goes underneath (used for the change animation) and the video on top
        readonly property bool video: !live && Wallpaper.isVideo(Settings.appearance.wallpaper)
        readonly property string source: !live ? Wallpaper.still(Settings.appearance.wallpaper) : ""
        // radius of the circle revealing the new background
        property real radius: 0
        readonly property real maxRadius: Math.hypot(width, height) / 2 + 40
        property bool revealing: false

        screen: modelData
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "quantum-background"
        exclusionMode: ExclusionMode.Ignore
        anchors { top: true; bottom: true; left: true; right: true }
        color: Theme.surface

        Component.onCompleted: under.source = source
        onSourceChanged: {
            if (!under.source.toString() || Theme.animMult === 0)
                under.source = source;
            else
                over.source = source;
        }

        component Wall: Image {
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            sourceSize: Qt.size(win.width, win.height)
        }

        // the current background
        Wall { id: under; visible: !win.live }

        // the new background: loaded hidden and shown through the circle
        Wall {
            id: over
            visible: false
            onStatusChanged: {
                if (status === Image.Ready && source.toString() === win.source) {
                    win.radius = 0;
                    win.revealing = true;
                    reveal.restart();
                }
            }
        }
        NumberAnimation {
            id: reveal
            target: win
            property: "radius"
            to: win.maxRadius
            duration: Math.round(1100 * Math.max(0.5, Theme.animMult))
            easing.type: Easing.InOutCubic
            // when finished, the new one becomes the bottom one
            onFinished: under.source = over.source
        }
        Connections {
            target: under
            function onStatusChanged() {
                if (under.status === Image.Ready && under.source === over.source) {
                    win.revealing = false;
                    over.source = "";
                }
            }
        }

        Item {
            id: mask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle {
                x: parent.width / 2 - win.radius
                y: parent.height / 2 - win.radius
                width: win.radius * 2
                height: width
                radius: win.radius
                color: "white"
            }
        }
        MultiEffect {
            z: 2
            anchors.fill: parent
            visible: win.revealing && !win.live
            source: over
            maskEnabled: true
            maskSource: mask
            maskThresholdMin: 0.5
            maskSpreadAtMin: 0.2
        }
        // ring of light in Quantum colors on the edge of the circle
        Rectangle {
            z: 2
            visible: win.revealing && !win.live && win.radius < win.maxRadius - 1
            x: win.width / 2 - win.radius
            y: win.height / 2 - win.radius
            width: win.radius * 2
            height: width
            radius: win.radius
            color: "transparent"
            border.width: 3
            border.color: Theme.alpha(Theme.brandCyan, 0.7 * (1 - win.radius / win.maxRadius))
        }

        // Video background: looped, muted; paused the same way as the live background
        LazyLoader {
            active: win.video
            Video {
                id: vid
                parent: win.contentItem
                anchors.fill: parent
                z: 1
                source: "file://" + Settings.appearance.wallpaper
                fillMode: VideoOutput.PreserveAspectCrop
                loops: MediaPlayer.Infinite
                muted: true
                readonly property bool run: !Shell.gameMode && !(Wm.active?.fullscreen ?? false)
                onRunChanged: run ? play() : pause()
                Component.onCompleted: if (run) play()
                // appears once there is a picture (until then the poster is shown)
                opacity: playbackState !== MediaPlayer.StoppedState && hasVideo ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 400 } }
            }
        }

        // Live background: paused with games, full-screen or maximized windows,
        // game mode or a locked screen, to avoid draining battery or GPU.
        LazyLoader {
            active: win.live
            LiveWallpaper {
                parent: win.contentItem
                anchors.fill: parent
                running: !Shell.gameMode && !(Wm.active?.fullscreen ?? false) && !(Wm.active?.maximized ?? false)
                         && Theme.animations !== "none"
            }
        }
    }
}
