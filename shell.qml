import QtQuick
import Quickshell
import "ui"
import "./lib"

ShellRoot {
    id: root
    MainWindow {
        id: main
    }

    // The photo viewer in a window of its own.
    FloatingWindow {
        id: photoWindow
        implicitWidth: 920
        implicitHeight: 720
        minimumSize: Qt.size(420, 320)
        color: Theme.bg
        title: Photos.title.length > 0 ? Photos.title + " - Batik Photo Viewer"
            : "Batik Photo Viewer"
        visible: false

        // The window follows the mode of the viewer.
        Connections {
            target: Config
            function onPhotoViewerModeChanged() {
                photoWindow.visible = Config.photoViewerMode === "window"
                    && Photos.current.length > 0;
            }
        }

        onVisibleChanged: {
            // The window was closed: the viewer goes with it.
            if (!visible && Config.photoViewerMode === "window")
                Config.photoViewerMode = "off";
        }

        Component.onCompleted: {
            photoWindow.visible = Config.photoViewerMode === "window"
                && Photos.current.length > 0;
        }

        PhotoViewer {
            anchors.fill: parent
        }
    }

    // The video player in a window of its own.
    FloatingWindow {
        id: videoWindow
        implicitWidth: 960
        implicitHeight: 620
        minimumSize: Qt.size(420, 320)
        color: Theme.bg
        title: Videos.title.length > 0 ? Videos.title + " - Batik Video Player"
            : "Batik Video Player"
        visible: false

        // The window follows the player.
        Connections {
            target: Videos
            function onWindowOpenChanged() {
                videoWindow.visible = Videos.windowOpen;
                if (Videos.windowOpen) {
                    // Give the keys to the player.
                    videoPlayer.forceActiveFocus();
                    focusTimer.restart();
                }
            }
            function onFullScreenChanged() {
                // The player takes the whole screen when it asks for it.
                videoWindow.fullscreen = Videos.fullScreen;
            }
        }

        onVisibleChanged: {
            // The window was closed: the player goes with it.
            if (!visible && Videos.windowOpen)
                Videos.close();
        }

        // The keys go to the player a moment after the window is up.
        Timer {
            id: focusTimer
            interval: 200
            onTriggered: videoPlayer.forceActiveFocus()
        }

        VideoPlayer {
            id: videoPlayer
            anchors.fill: parent
        }
    }
}
