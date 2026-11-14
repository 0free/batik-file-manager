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
        title: Photos.title.length > 0 ? Photos.title + " - Batik" : "Batik"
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
}
