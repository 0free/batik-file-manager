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

        // The size that the player set itself. A size that the user did
        // not choose is not remembered.
        property int fittedWidth: 0
        property int fittedHeight: 0
        // The player is setting the size of the window right now.
        property bool fitting: false
        // The window has been up once.
        property bool shown: false

        // The window follows the player.
        Connections {
            target: Videos
            function onWindowOpenChanged() {
                videoWindow.showPlayer();
            }
            function onReadyChanged() {
                videoWindow.showPlayer();
            }
            function onFullScreenChanged() {
                // The player takes the whole screen when it asks for it.
                videoWindow.fullscreen = Videos.fullScreen;
            }
            function onVideoSizeChanged() {
                // The size of the video is known now. When the picture is
                // shown as it is, the window takes the size of the video.
                // In the other ways the picture is made as big as the
                // window, so the window stays as it is.
                if (Videos.sizeMode === "actual")
                    videoWindow.fitToVideo(false);
            }
            function onWindowFitRequested() {
                // The window shall take the size of the video.
                videoWindow.fitToVideo(true);
            }
        }

        // The player comes up when the size of the video is known, so that
        // the window has the right size from the start. A window that is
        // already up stays up.
        function showPlayer() {
            if (!Videos.windowOpen) {
                videoWindow.visible = false;
                videoWindow.shown = false;
                return;
            }
            if (!Videos.ready)
                return;
            // The size of the window is decided before it comes up.
            videoWindow.useChosenSize();
            videoWindow.fitToVideo(false);
            videoWindow.visible = true;
            videoWindow.shown = true;
            // Give the keys to the player.
            videoPlayer.forceActiveFocus();
            focusTimer.restart();
        }

        onVisibleChanged: {
            // The window was closed: the player goes with it.
            if (!visible && Videos.windowOpen && videoWindow.shown)
                Videos.close();
        }

        onWidthChanged: sizeTimer.restart()
        onHeightChanged: sizeTimer.restart()

        // The size of the window is remembered, but only when the user
        // chose it and not when the player set it itself. The size is
        // looked at a moment later, when the new size has settled.
        function rememberSize() {
            if (videoWindow.fitting || !videoWindow.visible)
                return;
            if (Videos.fullScreen)
                return;
            if (videoWindow.width === videoWindow.fittedWidth
                    && videoWindow.height === videoWindow.fittedHeight)
                return;
            videoWindow.fittedWidth = videoWindow.width;
            videoWindow.fittedHeight = videoWindow.height;
            Config.videoWindowWidth = videoWindow.width;
            Config.videoWindowHeight = videoWindow.height;
        }

        // The size of the window changes in two steps, the width and the
        // height come one after the other.
        Timer {
            id: sizeTimer
            interval: 350
            repeat: false
            onTriggered: videoWindow.rememberSize()
        }

        // The size that the user chose last time.
        function useChosenSize() {
            if (Config.videoWindowWidth <= 0 || Config.videoWindowHeight <= 0)
                return;
            videoWindow.fitting = true;
            videoWindow.fittedWidth = Config.videoWindowWidth;
            videoWindow.fittedHeight = Config.videoWindowHeight;
            videoWindow.implicitWidth = Config.videoWindowWidth;
            videoWindow.implicitHeight = Config.videoWindowHeight;
            videoWindow.fitting = false;
        }

        // The window takes the size of the video, a pixel of the picture is
        // a pixel of the screen. It is only done when the user has never
        // chosen a size of their own, unless the user asks for it.
        function fitToVideo(remember) {
            var width = Videos.videoWidth;
            var height = Videos.videoHeight;
            if (width <= 0 || height <= 0)
                return;
            if (!remember && Config.videoWindowWidth > 0 && Config.videoWindowHeight > 0)
                return;
            // The room that the header and the bar of the controls need.
            var wantWidth = width;
            var wantHeight = height + videoPlayer.chromeHeight;
            // The window must fit on the screen, when the screen is known.
            var screen = videoWindow.screen;
            // qmllint disable missing-property
            var screenWidth = screen ? screen.width : 0;
            var screenHeight = screen ? screen.height : 0;
            // qmllint enable missing-property
            if (screenWidth > 0 && screenHeight > 0) {
                if (wantWidth > screenWidth) {
                    wantHeight = Math.round(wantHeight * screenWidth / wantWidth);
                    wantWidth = screenWidth;
                }
                if (wantHeight > screenHeight) {
                    wantWidth = Math.round(wantWidth * screenHeight / wantHeight);
                    wantHeight = screenHeight;
                }
            }
            videoWindow.fitting = true;
            videoWindow.fittedWidth = wantWidth;
            videoWindow.fittedHeight = wantHeight;
            videoWindow.implicitWidth = wantWidth;
            videoWindow.implicitHeight = wantHeight;
            videoWindow.fitting = false;
            if (remember) {
                Config.videoWindowWidth = wantWidth;
                Config.videoWindowHeight = wantHeight;
            }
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

    // The editor in a window of its own.
    FloatingWindow {
        id: editorWindow
        implicitWidth: 900
        implicitHeight: 640
        minimumSize: Qt.size(480, 320)
        color: Theme.bg
        title: (Editor.dirty ? "* " : "") + (Editor.name.length > 0 ? Editor.name : "")
            + " - Batik Editor"
        visible: false

        // The window comes up when a file is opened in the editor.
        Connections {
            target: Editor
            function onOpenedChanged() {
                if (Editor.opened)
                    editorWindow.visible = true;
            }
        }

        onVisibleChanged: {
            // The window was closed: the file goes with it.
            if (!visible && Editor.opened)
                Editor.close();
        }

        EditorWindow {
            anchors.fill: parent
            onCloseRequested: {
                Editor.close();
                editorWindow.visible = false;
            }
        }
    }
}
