import QtQuick
import Quickshell
import "ui"
import "./lib"

ShellRoot {
    id: root

    // Launched on its own, for one file: the photo viewer, the video
    // player, the archive viewer or the audio player. The file manager
    // window stays away, and the program leaves with the window.
    readonly property bool standalone: {
        var mode = Quickshell.env("BATIK_OPEN_MODE") || "";
        return mode === "photo" || mode === "video"
            || mode === "archive" || mode === "audio";
    }
    // The window of the standalone launch has been up.
    property bool standaloneShown: false

    function maybeQuitStandalone() {
        if (root.standalone && root.standaloneShown)
            Qt.quit();
    }

    // A standalone launch whose file never came up (it was not of the
    // kind the window shows, or it was not there) must not hold the
    // instance lock in front of an empty screen.
    Timer {
        interval: 5000
        repeat: false
        running: root.standalone
        onTriggered: {
            if (!root.standaloneShown && Photos.current.length === 0
                    && !Videos.windowOpen && !Archive.opened
                    && !Audios.windowOpen)
                Qt.quit();
        }
    }

    MainWindow {
        id: main
        // A second Batik never shows a window, it leaves at once. A
        // standalone launch shows only its own window.
        visible: Instance.held && !root.standalone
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

        // The window comes up when a picture is opened and the mode says
        // that it is shown in a window of its own. Without this the window
        // would stay away when the app began with that mode and the first
        // picture was opened afterwards.
        Connections {
            target: Photos
            function onCurrentChanged() {
                if (Config.photoViewerMode === "window")
                    photoWindow.visible = Photos.current.length > 0;
            }
        }

        onVisibleChanged: {
            // The window was closed: the viewer goes with it.
            if (!visible && Config.photoViewerMode === "window")
                Config.photoViewerMode = "off";
            // The keys go to the viewer when the window comes up.
            if (visible) {
                root.standaloneShown = true;
                focusTimer.restart();
            } else {
                root.maybeQuitStandalone();
            }
        }

        // The keys go to the viewer a moment after the window is up.
        Timer {
            id: focusTimer
            interval: 200
            repeat: false
            onTriggered: photoViewer.forceActiveFocus()
        }

        Component.onCompleted: {
            photoWindow.visible = Config.photoViewerMode === "window"
                && Photos.current.length > 0;
            // The questions of the picture window are asked in it.
            main.photoDialogs = photoDialogs;
        }

        PhotoViewer {
            id: photoViewer
            // The viewer reads its pictures only when the window is open.
            wantsPictures: photoWindow.visible
            anchors.fill: parent
            dialogsHost: photoDialogs
            toastHost: toast
            // The window has no other place for the keys: the viewer takes
            // them here.
            keyboardFocus: true
        }

        // The window has a toast of its own, the one of the main window is
        // not there.
        Toast {
            id: toast
        }

        // The questions of the picture window: a new name, a new place, a
        // program that opens the picture.
        Dialogs {
            id: photoDialogs
            anchors.fill: parent
            z: 800
            focusBack: photoViewer
        }

        // Escape closes the question that is open in this window.
        Shortcut {
            sequence: "Escape"
            context: Qt.WindowShortcut
            enabled: photoDialogs.active
            onActivated: photoDialogs.close()
        }
    }

    // The editor of the pictures in a window of its own.
    FloatingWindow {
        id: imageEditorWindow
        implicitWidth: 1040
        implicitHeight: 720
        minimumSize: Qt.size(640, 440)
        color: Theme.bg
        title: (PhotoEditor.dirty ? "* " : "")
            + (PhotoEditor.name.length > 0 ? PhotoEditor.name : "")
            + " - Batik Image Editor"
        visible: false

        // The window comes up when a picture is opened in the editor.
        Connections {
            target: PhotoEditor
            function onOpenedChanged() {
                if (PhotoEditor.opened) {
                    imageEditorWindow.visible = true;
                    imageFocusTimer.restart();
                } else {
                    imageEditorWindow.visible = false;
                }
            }
        }

        onVisibleChanged: {
            if (visible) {
                imageFocusTimer.restart();
                return;
            }
            if (!PhotoEditor.opened)
                return;
            // The picture was changed and the window was closed from its
            // frame: the window comes back and asks what to do.
            if (PhotoEditor.saving) {
                Qt.callLater(function () { imageEditorWindow.visible = true; });
            } else if (PhotoEditor.dirty) {
                Qt.callLater(function () {
                    imageEditorWindow.visible = true;
                    imageEditor.askClose();
                });
            } else {
                PhotoEditor.close();
            }
        }

        Timer {
            id: imageFocusTimer
            interval: 200
            repeat: false
            onTriggered: imageEditor.forceActiveFocus()
        }

        ImageEditor {
            id: imageEditor
            anchors.fill: parent
            onCloseRequested: {
                PhotoEditor.close();
                imageEditorWindow.visible = false;
            }
        }
    }

    // The video player ------------------------------------------------------
    // The size the window of the video must have. A window that is up cannot
    // be made bigger or smaller, so the window is built again when the size
    // must change.
    property int videoSizeWidth: 960
    property int videoSizeHeight: 620
    // The size that the player set itself. A size that the user did not
    // choose is not remembered.
    property int videoFittedWidth: 0
    property int videoFittedHeight: 0
    // The window of the video has been up once.
    property bool videoShown: false
    // The window is built again right now.
    property bool videoRebuilding: false
    // The room around the picture of the video.
    readonly property int videoFramePadding: 20
    // The room that the header and the bar of the controls take.
    readonly property int videoChromeHeight: Theme.toolbarSize + 48

    // The player comes up with the size that the user chose last time.
    function showVideoPlayer() {
        if (!Videos.windowOpen) {
            root.videoShown = false;
            if (videoLoader.item)
                videoLoader.item.visible = false;
            return;
        }
        if (!Videos.ready)
            return;
        // The size of the window is decided before it comes up.
        root.useChosenVideoSize();
        // A window that is there but hidden is taken up again.
        if (videoLoader.item && !videoLoader.item.visible)
            videoLoader.item.visible = true;
        root.videoShown = true;
    }

    // The size that the user chose last time. The window is never smaller
    // than the picture of the video.
    function useChosenVideoSize() {
        var size = root.videoFrameSize();
        var least = root.videoMinSize();
        var width = Config.videoWindowWidth;
        var height = Config.videoWindowHeight;
        if (width <= 0 || height <= 0) {
            if (!size)
                return;
            width = size.width;
            height = size.height;
        } else if (least) {
            width = Math.max(width, least.width);
            height = Math.max(height, least.height);
        }
        root.buildVideoWindow(width, height);
    }

    // The window takes the size of the frame of the video, a pixel of the
    // picture is a pixel of the screen. It is only done when the user has
    // never chosen a size of their own, unless the user asks for it.
    function fitVideoToFrame(remember) {
        // A size that the user chose is not thrown away.
        if (!remember && Config.videoWindowWidth > 0
                && Config.videoWindowHeight > 0)
            return;
        // The whole screen takes the size of the screen.
        if (Videos.fullScreen)
            return;
        var size = root.videoFrameSize();
        if (!size)
            return;
        root.buildVideoWindow(size.width, size.height);
        if (remember) {
            Config.videoWindowWidth = size.width;
            Config.videoWindowHeight = size.height;
        }
    }

    // The window is built with the size it must have. A window that is up
    // cannot be made bigger or smaller, so a new one is built when the size
    // changes.
    function buildVideoWindow(width, height) {
        if (videoLoader.sourceComponent !== null
                && root.videoSizeWidth === width
                && root.videoSizeHeight === height)
            return;
        root.videoSizeWidth = width;
        root.videoSizeHeight = height;
        root.videoFittedWidth = width;
        root.videoFittedHeight = height;
        // The old window goes and a new one comes with the new size.
        root.videoRebuilding = true;
        videoLoader.sourceComponent = null;
        videoLoader.sourceComponent = videoComponent;
        rebuildTimer.restart();
    }

    // The size of the picture of the video with the room around it, as it is
    // shown now. Twice as big the picture is twice as wide.
    function videoFrameSize() {
        return root.frameSize(Videos.frameScale);
    }

    // The least size of the window. When the picture is shown as it is or
    // twice as big, the window holds the whole picture. When it is fitted
    // into the window, the window may be smaller.
    function videoMinSize() {
        if (Videos.frameMode === "fit" || Videos.frameMode === "full")
            return null;
        return root.frameSize(1);
    }

    // The size of the window for a picture of the given size, with the room
    // around it. The window never grows beyond the screen.
    function frameSize(scale) {
        var width = Videos.videoWidth;
        var height = Videos.videoHeight;
        if (width <= 0 || height <= 0)
            return null;
        var wantWidth = Math.round(width * scale) + root.videoFramePadding * 2;
        // The room that the header and the bar of the controls need.
        var wantHeight = Math.round(height * scale)
            + root.videoFramePadding * 2 + root.videoChromeHeight;
        // The window must fit on the screen, when the screen is known.
        var screen = main.screen;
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
        return { "width": wantWidth, "height": wantHeight };
    }

    // The flag of the rebuild is cleared a moment later, the old window goes
    // then.
    Timer {
        id: rebuildTimer
        interval: 150
        repeat: false
        onTriggered: root.videoRebuilding = false
    }

    // The window follows the player. The connections stand at the root,
    // the window of the player comes and goes.
    Connections {
        target: Videos
        function onWindowOpenChanged() {
            root.showVideoPlayer();
            // Closing the player ends a standalone launch.
            if (!Videos.windowOpen)
                root.maybeQuitStandalone();
        }
        function onReadyChanged() {
            root.showVideoPlayer();
        }
        function onVideoSizeChanged() {
            // The size of the video is known now. When the picture is
            // shown as it is or twice as big, the window takes the size
            // of the video. In the other ways the picture is made as big
            // as the window, so the window stays as it is.
            if (Videos.frameMode === "actual"
                    || Videos.frameMode === "double")
                root.fitVideoToFrame(false);
        }
        function onWindowFitRequested() {
            // The window shall take the size of the video.
            root.fitVideoToFrame(true);
        }
    }

    // The window of the video is built when a video is played. A window
    // that is up cannot be made bigger or smaller, so it is built again
    // when its size must change.
    Loader {
        id: videoLoader
        sourceComponent: null
    }

    Component {
        id: videoComponent

        // The video player in a window of its own.
        FloatingWindow {
            id: videoWindow
            implicitWidth: root.videoSizeWidth
            implicitHeight: root.videoSizeHeight
            // The window is never smaller than the picture of the video with the
            // room around it, when the picture is shown as it is or twice as
            // big. When the picture is fitted into the window, the window may
            // be smaller than the picture.
            minimumSize: {
                var size = root.videoMinSize();
                return size ? Qt.size(size.width, size.height)
                    : Qt.size(420, 320);
            }
            color: Theme.bg
            title: Videos.title.length > 0 ? Videos.title + " - Batik Video Player"
                : "Batik Video Player"
            visible: true
            // The player takes the whole screen when it asks for it.
            fullscreen: Videos.fullScreen


            onVisibleChanged: {
                if (visible)
                    root.standaloneShown = true;
                // The window was closed: the player goes with it. A window
                // that is built again is not closed.
                if (!visible && Videos.windowOpen && root.videoShown
                        && !root.videoRebuilding) {
                    root.videoShown = false;
                    Videos.close();
                }
            }

            onWidthChanged: sizeTimer.restart()
            onHeightChanged: sizeTimer.restart()

            // The size of the window is remembered, but only when the user
            // chose it and not when the player set it itself. The size is
            // looked at a moment later, when the new size has settled.
            function rememberSize() {
                if (!videoWindow.visible)
                    return;
                if (Videos.fullScreen)
                    return;
                if (videoWindow.width === root.videoFittedWidth
                        && videoWindow.height === root.videoFittedHeight)
                    return;
                root.videoFittedWidth = videoWindow.width;
                root.videoFittedHeight = videoWindow.height;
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

            // The keys go to the player a moment after the window is up.
            Timer {
                id: focusTimer
                interval: 200
                running: true
                onTriggered: videoPlayer.forceActiveFocus()
            }

            VideoPlayer {
                id: videoPlayer
                anchors.fill: parent
            }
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
                else
                    editorWindow.visible = false;
            }
        }

        onVisibleChanged: {
            if (visible)
                return;
            if (!Editor.opened)
                return;
            // The file was changed and the window was closed from its
            // frame: the window comes back and asks what to do.
            if (Editor.saving) {
                Qt.callLater(function () { editorWindow.visible = true; });
            } else if (Editor.dirty) {
                Qt.callLater(function () {
                    editorWindow.visible = true;
                    editor.askClose();
                });
            } else {
                Editor.close();
            }
        }

        EditorWindow {
            id: editor
            anchors.fill: parent
            onCloseRequested: {
                Editor.close();
                editorWindow.visible = false;
            }
        }
    }

    // The viewer of the archives in a window of its own.
    FloatingWindow {
        id: archiveWindow
        implicitWidth: 720
        implicitHeight: 520
        minimumSize: Qt.size(480, 300)
        color: Theme.bg
        title: Archive.name.length > 0 ? Archive.name + " - Batik Archive"
            : "Batik Archive"
        visible: false

        // The window comes up when an archive is opened.
        Connections {
            target: Archive
            function onOpenedChanged() {
                if (Archive.opened)
                    archiveWindow.visible = true;
            }
        }

        onVisibleChanged: {
            if (visible)
                root.standaloneShown = true;
            // The window was closed: the archive goes with it.
            if (!visible && Archive.opened)
                Archive.close();
            if (!visible)
                root.maybeQuitStandalone();
        }

        ArchiveWindow {
            anchors.fill: parent
            onCloseRequested: {
                Archive.close();
                archiveWindow.visible = false;
            }
        }
    }

    // The player of the files of sound in a window of its own.
    FloatingWindow {
        id: audioWindow
        implicitWidth: 460
        implicitHeight: 200
        minimumSize: Qt.size(360, 170)
        color: Theme.bg
        title: Audios.title.length > 0 ? Audios.title + " - Batik Audio Player"
            : "Batik Audio Player"
        visible: false

        // The window comes up when a file of sound is played.
        Connections {
            target: Audios
            function onWindowOpenChanged() {
                audioWindow.visible = Audios.windowOpen;
            }
        }

        onVisibleChanged: {
            if (visible)
                root.standaloneShown = true;
            // The window was closed: the sound goes with it.
            if (!visible && Audios.windowOpen)
                Audios.close();
            if (!visible)
                root.maybeQuitStandalone();
        }

        AudioPlayer {
            anchors.fill: parent
        }
    }
}
