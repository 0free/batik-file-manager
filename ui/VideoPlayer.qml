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
            Videos.close();
            return true;
        }
        if (key === Qt.Key_M) {
            Videos.toggleMute();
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
                buttonSize: Theme.toolbarIconSize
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

        Image {
            id: frame
            anchors.fill: parent
            source: Videos.frameUrl
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: false
            smooth: true
        }

        // A video that cannot be shown says so.
        Text {
            anchors.centerIn: parent
            width: Math.max(40, parent.width - Theme.spacingLarge * 2)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: Videos.errorText.length > 0
            text: Videos.errorText.length > 0 ? Videos.errorText : I18n.t("videos.error")
            color: Theme.textDim
            font.pixelSize: Theme.fontSize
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
                icon: Videos.playing ? "pause" : "play"
                buttonSize: Theme.toolbarIconSize
                tooltip: Videos.playing ? I18n.t("videos.pause") : I18n.t("videos.play")
                onClicked: Videos.toggle()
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
                }
            }

            AppButton {
                icon: Videos.muted ? "muted" : "volume"
                buttonSize: Theme.toolbarIconSize
                tooltip: Videos.muted ? I18n.t("videos.unmute") : I18n.t("videos.mute")
                onClicked: Videos.toggleMute()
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
        var ratio = Math.max(0, Math.min(1, mx / seekBar.width));
        if (I18n.rtl)
            ratio = 1 - ratio;
        var length = Videos.duration > 0 ? Videos.duration : 0;
        player.seekValue = ratio * length;
    }
}
