import QtQuick
import QtQuick.Layouts
import "../lib"

// The player of the files of sound.
//
// The name of the file is at the top, the bar that shows the place in the
// sound is in the middle and the buttons are at the bottom.
Rectangle {
    id: player

    color: Theme.bg
    focus: true

    // The keyboard ----------------------------------------------------------
    // The space bar plays and pauses, the arrow keys move in the sound, the
    // escape key closes the player.
    function handleKey(key, modifiers) {
        if (key === Qt.Key_Space) {
            Audios.toggle();
            return true;
        }
        if (key === Qt.Key_Escape) {
            Audios.close();
            return true;
        }
        if (key === Qt.Key_M) {
            Audios.toggleMute();
            return true;
        }
        var forward = Qt.Key_Right;
        if (I18n.rtl)
            forward = Qt.Key_Left;
        if (key === forward || key === Qt.Key_Up) {
            var step = (modifiers & Qt.ControlModifier) ? 30 : 5;
            Audios.seekTo(Audios.position + step);
            return true;
        }
        if (key === Qt.Key_Left || key === Qt.Key_Right
                || key === Qt.Key_Down) {
            var back = (modifiers & Qt.ControlModifier) ? 30 : 5;
            Audios.seekTo(Audios.position - back);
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
                text: Audios.title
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
                onClicked: Audios.close()
            }
        }
    }

    // The place in the sound --------------------------------------------------
    ColumnLayout {
        id: middle
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: controls.top
        anchors.leftMargin: Theme.spacing
        anchors.rightMargin: Theme.spacing
        spacing: Theme.spacingSmall

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacing

            Text {
                text: Format.timecode(Audios.position)
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                font.family: Theme.monoFamily
                horizontalAlignment: I18n.alignment
            }

            Item {
                Layout.fillWidth: true
            }

            Text {
                text: Format.timecode(Audios.duration)
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                font.family: Theme.monoFamily
                horizontalAlignment: I18n.alignment
            }
        }

        // The bar that shows the place in the sound.
        Item {
            id: seekBar
            Layout.fillWidth: true
            Layout.preferredHeight: 24

            // The length of the bar, a sound of no length has a bar of one
            // second.
            readonly property real length: Audios.duration > 0 ? Audios.duration : 1
            // The part of the sound that is behind, in the order of the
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
                    ? Math.max(0, parent.width - knob.x - knob.width)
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
                onPressed: (m) => player.setFromX(m.x)
                onPositionChanged: (m) => {
                    if (pressed)
                        player.setFromX(m.x);
                }
                onReleased: (m) => {
                    player.setFromX(m.x);
                    Audios.seekTo(player.seekValue);
                }
            }
        }

        // The message that the sound cannot be played.
        Text {
            Layout.fillWidth: true
            visible: Audios.error.length > 0
            text: Audios.error
            color: Theme.danger
            font.pixelSize: Theme.fontSizeSmall
            wrapMode: Text.WordWrap
            horizontalAlignment: I18n.alignment
        }
    }

    // The buttons -------------------------------------------------------------
    Rectangle {
        id: controls
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 56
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
                icon: Audios.playing ? "pause" : "play"
                buttonSize: Theme.toolbarIconSize
                tooltip: Audios.playing ? I18n.t("videos.pause") : I18n.t("videos.play")
                onClicked: Audios.toggle()
            }

            Item {
                Layout.fillWidth: true
            }

            AppButton {
                icon: Audios.muted ? "muted" : "volume"
                buttonSize: Theme.toolbarIconSize
                tooltip: Audios.muted ? I18n.t("videos.unmute") : I18n.t("videos.mute")
                onClicked: Audios.toggleMute()
            }

            AppSlider {
                Layout.preferredWidth: 120
                from: 0
                to: 100
                integer: false
                value: Math.round(Audios.volume * 100)
                onMoved: (value) => Audios.setVolume(value)
            }
        }
    }

    // The place in the sound that is shown.
    readonly property real seekRatio: {
        var length = Audios.duration > 0 ? Audios.duration : 1;
        return Math.max(0, Math.min(1, Audios.position / length));
    }

    // The place that the mouse shows.
    function setFromX(mx) {
        var ratio = Math.max(0, Math.min(1, mx / seekBar.width));
        if (I18n.rtl)
            ratio = 1 - ratio;
        var length = Audios.duration > 0 ? Audios.duration : 0;
        player.seekValue = ratio * length;
    }

    // The place that the mouse shows while the bar is moved.
    property real seekValue: 0
}
