import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../lib"

// The video player.
//
// The picture of the video is read from the file that the decoder writes,
// the bar below it moves the place in the video and the sound on and off.
Rectangle {
    id: player

    // The place in the video that the mouse shows while the bar is moved.
    property real seekValue: 0
    // The bar is moved by the mouse.
    property bool seeking: false
    // The picture is shown in the size of the video, a pixel of the video
    // is a pixel of the screen. Twice as big every pixel of the video is
    // two pixels of the screen.
    readonly property bool naturalSize: Videos.frameMode === "actual"
        || Videos.frameMode === "double"
    // The name of the way the frame of the video is shown.
    readonly property string frameModeName: {
        if (Videos.frameMode === "double")
            return I18n.t("videos.sizeDouble");
        if (Videos.frameMode === "fit")
            return I18n.t("videos.sizeFit");
        if (Videos.frameMode === "full")
            return I18n.t("videos.fullScreen");
        return I18n.t("videos.sizeActual");
    }

    color: Theme.bg
    focus: true

    // The keyboard ----------------------------------------------------------
    // The space bar plays and pauses, the arrow keys move in the video, the
    // escape key closes the player.
    function handleKey(key, modifiers) {
        if (key === Qt.Key_Space) {
            Videos.toggle();
            return true;
        }
        if (key === Qt.Key_Escape) {
            // In the full screen the escape key only leaves it.
            if (Videos.fullScreen)
                Videos.toggleFullScreen();
            else
                Videos.close();
            return true;
        }
        if (key === Qt.Key_M) {
            Videos.toggleMute();
            return true;
        }
        if (key === Qt.Key_R) {
            Videos.rotate();
            return true;
        }
        if (key === Qt.Key_S) {
            Videos.cycleFrameMode();
            return true;
        }
        if (key === Qt.Key_H) {
            Videos.toggleToneMap();
            return true;
        }
        if (key === Qt.Key_F || key === Qt.Key_F11) {
            Videos.toggleFullScreen();
            return true;
        }
        var forward = Qt.Key_Right;
        if (I18n.rtl)
            forward = Qt.Key_Left;
        if (key === forward || key === Qt.Key_Up) {
            var step = (modifiers & Qt.ControlModifier) ? 60 : 5;
            Videos.seekTo(Videos.position + step);
            return true;
        }
        if (key === Qt.Key_Left || key === Qt.Key_Right
                || key === Qt.Key_Down) {
            var back = (modifiers & Qt.ControlModifier) ? 60 : 5;
            Videos.seekTo(Videos.position - back);
            return true;
        }
        return false;
    }

    Keys.onPressed: (event) => {
        if (player.handleKey(event.key, event.modifiers))
            event.accepted = true;
    }

    // The header ------------------------------------------------------------
    Rectangle {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Theme.toolbarSize
        color: Theme.bgAlt

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacingSmall
            anchors.rightMargin: Theme.spacingSmall
            spacing: 2
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: Videos.title
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "close"
                closeButton: true
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.close")
                onClicked: Videos.close()
            }
        }
    }

    // The picture of the video ------------------------------------------------
    Rectangle {
        id: stage
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: controls.top
        color: "#000000"
        clip: true

        // The picture can be bigger than the stage, then it is moved around.
        Flickable {
            id: area
            anchors.fill: parent
            clip: true
            contentWidth: Math.max(width, frame.width)
            contentHeight: Math.max(height, frame.height)
            boundsBehavior: Flickable.StopAtBounds
            interactive: frame.width > width || frame.height > height

            // A click on the picture plays and pauses, the same as the space
            // bar. It also takes the keys back to the player when another
            // part of the window had them.
            TapHandler {
                onTapped: {
                    player.forceActiveFocus();
                    Videos.toggle();
                }
            }

            Image {
                id: frame
                // In the size of the video the picture is not made bigger
                // than it is, a pixel is a pixel.
                width: player.naturalSize
                    ? Math.max(1, Math.round(frame.sourceSize.width * Videos.frameScale))
                    : area.width
                height: player.naturalSize
                    ? Math.max(1, Math.round(frame.sourceSize.height * Videos.frameScale))
                    : area.height
                x: Math.max(0, (area.contentWidth - width) / 2)
                y: Math.max(0, (area.contentHeight - height) / 2)
                source: Videos.frameUrl
                fillMode: Image.PreserveAspectFit
                // The picture is read in the thread of the interface. A
                // picture that is read in a thread of its own has to wait
                // for the pictures of the other windows, and then the
                // video stands still.
                asynchronous: false
                cache: false
                smooth: true
            }
        }

        // A video that cannot be shown says so.
        Text {
            anchors.centerIn: parent
            width: Math.max(40, parent.width - Theme.spacingLarge * 2)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: Videos.errorText.length > 0 && !Videos.askingDownload && !Videos.downloading
            text: Videos.errorText.length > 0 ? Videos.errorText : I18n.t("videos.error")
            color: Theme.textDim
            font.pixelSize: Theme.fontSize
        }

        // The offer to bring a private copy of the tool that reads the
        // videos onto the machine.
        Rectangle {
            anchors.centerIn: parent
            visible: Videos.askingDownload || Videos.downloading
            width: Math.min(parent.width - Theme.spacingLarge * 2, 460)
            height: offerColumn.implicitHeight + Theme.spacingLarge * 2
            color: Theme.bg
            radius: Theme.radius
            border.color: Theme.border

            Column {
                id: offerColumn
                anchors.centerIn: parent
                spacing: Theme.spacingLarge
                width: parent.width - Theme.spacingLarge * 2

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    visible: !Videos.downloading
                    text: I18n.t("ffmpeg.broken") + "\n\n" + I18n.t("ffmpeg.offer")
                    color: Theme.text
                    font.pixelSize: Theme.fontSize
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    visible: Videos.downloading
                    text: I18n.t("ffmpeg.downloading")
                    color: Theme.text
                    font.pixelSize: Theme.fontSize
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: Theme.spacingLarge
                    visible: !Videos.downloading

                    AppButton {
                        caption: I18n.t("ffmpeg.download")
                        onClicked: Videos.acceptDownload()
                    }

                    AppButton {
                        caption: I18n.t("ffmpeg.cancel")
                        onClicked: Videos.declineDownload()
                    }
                }
            }
        }
    }

    // The controls -------------------------------------------------------------
    Rectangle {
        id: controls
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 48
        color: Theme.bgAlt

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacingSmall
            LayoutMirroring.enabled: I18n.rtl

            AppButton {
                icon: "back"
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.previous")
                enabled: Videos.list.length > 0
                onClicked: Videos.previous()
            }

            AppButton {
                icon: Videos.playing ? "pause" : "play"
                buttonSize: Config.videoIconSize
                tooltip: Videos.playing ? I18n.t("videos.pause") : I18n.t("videos.play")
                onClicked: Videos.toggle()
            }

            AppButton {
                icon: "forward"
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.next")
                enabled: Videos.list.length > 0
                onClicked: Videos.next()
            }

            Text {
                text: Format.timecode(player.shownPosition)
                    + " / " + Format.timecode(Videos.duration)
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                font.family: Theme.monoFamily
                horizontalAlignment: I18n.alignment
            }

            // The bar that shows the place in the video.
            Item {
                id: seekBar
                Layout.fillWidth: true
                Layout.fillHeight: true

                // The length of the bar, a video of no length has a bar of
                // one second.
                readonly property real length: Videos.duration > 0 ? Videos.duration : 1
                // The part of the video that is behind, in the order of the
                // language.
                readonly property bool fromRight: I18n.rtl

                Rectangle {
                    id: groove
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 5
                    radius: 2.5
                    color: Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.borderSoft
                }

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    x: seekBar.fromRight
                        ? knob.x + knob.width
                        : 0
                    width: seekBar.fromRight
                        ? Math.max(0, seekBar.width - knob.x - knob.width)
                        : knob.x + knob.width
                    height: 5
                    radius: 2.5
                    color: Theme.accent
                }

                Rectangle {
                    id: knob
                    width: 14
                    height: 14
                    radius: 7
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(0, Math.min(parent.width - width,
                        seekBar.fromRight
                            ? (1 - player.seekRatio) * (parent.width - width)
                            : player.seekRatio * (parent.width - width)))
                    color: Theme.text
                    border.width: 2
                    border.color: Theme.accent
                    Behavior on x {
                        NumberAnimation {
                            duration: 90
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onPressed: (m) => {
                        player.seeking = true;
                        player.setFromX(m.x);
                    }
                    onPositionChanged: (m) => {
                        if (pressed)
                            player.setFromX(m.x);
                    }
                    onReleased: (m) => {
                        player.setFromX(m.x);
                        player.seeking = false;
                        Videos.seekTo(player.seekValue);
                    }
                    onCanceled: {
                        // The drag was taken away (pointer grab lost):
                        // leave the seek where it was, do not commit.
                        player.seeking = false;
                    }
                }
            }

            AppButton {
                icon: Videos.muted ? "muted" : "volume"
                buttonSize: Config.videoIconSize
                tooltip: Videos.muted ? I18n.t("videos.unmute") : I18n.t("videos.mute")
                onClicked: Videos.toggleMute()
            }

            AppButton {
                icon: "rotate"
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.rotate")
                onClicked: Videos.rotate()
            }

            AppButton {
                icon: "videoframe"
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.frameSize") + ": " + player.frameModeName
                onClicked: Videos.cycleFrameMode()
            }

            AppButton {
                icon: "window"
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.fitWindow")
                onClicked: Videos.fitWindow()
            }

            AppButton {
                icon: "hdr"
                buttonSize: Config.videoIconSize
                tooltip: I18n.t("videos.hdr")
                // The button is only of use in a video with a wide range of
                // brightness.
                visible: Videos.hdrVideo
                checked: Videos.toneMap
                onClicked: Videos.toggleToneMap()
            }

            AppButton {
                icon: "fullscreen"
                buttonSize: Config.videoIconSize
                tooltip: Videos.fullScreen ? I18n.t("videos.exitFullScreen")
                    : I18n.t("videos.fullScreen")
                onClicked: Videos.toggleFullScreen()
            }
        }
    }

    // The place in the video that is shown, the place of the mouse while the
    // bar is moved has the word.
    readonly property real shownPosition: seeking ? seekValue : Videos.position

    // How much of the video is behind, from 0 to 1.
    readonly property real seekRatio: {
        var length = Videos.duration > 0 ? Videos.duration : 1;
        return Math.max(0, Math.min(1, shownPosition / length));
    }

    // The place in the video that the mouse shows.
    function setFromX(mx) {
        // A bar of no width cannot be pointed at.
        if (seekBar.width <= 0)
            return;
        var ratio = Math.max(0, Math.min(1, mx / seekBar.width));
        if (I18n.rtl)
            ratio = 1 - ratio;
        var length = Videos.duration > 0 ? Videos.duration : 0;
        player.seekValue = ratio * length;
    }

    // Videos that are dropped into the player form the list it plays.
    DropArea {
        anchors.fill: parent
        onEntered: (drag) => {
            drag.accepted = true;
        }
        onDropped: (drop) => {
            var paths = Fs.dropPaths(drop);
            if (paths.length > 0)
                Videos.openPaths(paths);
        }
    }
}
