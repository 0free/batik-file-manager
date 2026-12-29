import QtQuick
import QtQuick.Layouts
import "../lib"

// The player of the files of sound.
//
// The name of the file is at the top, the place in the sound stands in the
// middle, and the buttons and the bar that moves the place are at the
// bottom, all of them in one row.
Rectangle {
    id: player

    color: Theme.bg
    focus: true

    // The place in the sound that the mouse shows.
    property real seekValue: 0
    // The mouse holds the bar of the place.
    property bool seeking: false

    // The place in the sound that is shown.
    readonly property real shownPosition: seeking ? seekValue : Audios.position
    // The length of the sound. A sound of an unknown length has a bar of
    // one second, the bar cannot be moved then.
    readonly property real length: Audios.duration > 0 ? Audios.duration : 1
    readonly property bool hasLength: Audios.duration > 0
    // The place in the sound, as a part of the whole.
    readonly property real seekRatio: Math.max(0, Math.min(1, shownPosition / length))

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
        const forward = I18n.rtl ? Qt.Key_Left : Qt.Key_Right;
        if (key === forward || key === Qt.Key_Up) {
            const step = (modifiers & Qt.ControlModifier) ? 30 : 5;
            Audios.seekTo(Audios.position + step);
            return true;
        }
        if (key === Qt.Key_Left || key === Qt.Key_Right
                || key === Qt.Key_Down) {
            const back = (modifiers & Qt.ControlModifier) ? 30 : 5;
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
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacingSmall
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: Audios.title
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            AppButton {
                icon: "close"
                closeButton: true
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("audio.close")
                onClicked: Audios.close()
            }
        }
    }

    // The place in the sound --------------------------------------------------
    ColumnLayout {
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: controls.top
        anchors.leftMargin: Theme.spacing
        anchors.rightMargin: Theme.spacing
        spacing: Theme.spacingSmall

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
        }

        // The place where the sound stands, big in the middle.
        Text {
            Layout.fillWidth: true
            text: Format.timecode(player.shownPosition)
                + (player.hasLength
                    ? " / " + Format.timecode(Audios.duration)
                    : "")
            color: Theme.text
            font.pixelSize: Theme.fontSizeLarge
            font.family: Theme.monoFamily
            horizontalAlignment: I18n.alignment
        }

        // The kind of the file and its size.
        Text {
            Layout.fillWidth: true
            visible: Audios.entry !== null
            text: {
                var parts = [];
                if (Audios.entry) {
                    if (Audios.entry.ext)
                        parts.push(Audios.entry.ext.toUpperCase());
                    if (Audios.entry.size > 0)
                        parts.push(Format.size(Audios.entry.size));
                }
                return parts.join(" · ");
            }
            color: Theme.textFaint
            font.pixelSize: Theme.fontSizeSmall
            horizontalAlignment: I18n.alignment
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

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
        }
    }

    // The buttons -------------------------------------------------------------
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
                icon: Audios.playing ? "pause" : "play"
                buttonSize: Theme.toolbarIconSize
                tooltip: Audios.playing ? I18n.t("audio.pause") : I18n.t("audio.play")
                onClicked: Audios.toggle()
            }

            // The bar that shows the place in the sound.
            Item {
                id: seekBar
                Layout.fillWidth: true
                Layout.fillHeight: true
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
                    enabled: player.hasLength
                    onPressed: (m) => {
                        player.seeking = true;
                        player.setFromX(m.x);
                    }
                    onPositionChanged: (m) => {
                        if (player.seeking)
                            player.setFromX(m.x);
                    }
                    onReleased: (m) => {
                        player.setFromX(m.x);
                        Audios.seekTo(player.seekValue);
                        player.seeking = false;
                    }
                    onCanceled: player.seeking = false
                }
            }

            AppButton {
                icon: Audios.muted ? "muted" : "volume"
                buttonSize: Theme.toolbarIconSize
                tooltip: Audios.muted ? I18n.t("audio.unmute") : I18n.t("audio.mute")
                onClicked: Audios.toggleMute()
            }

            // The loudness of the sound.
            AppSlider {
                Layout.preferredWidth: 90
                Layout.preferredHeight: 28
                Layout.rightMargin: 6
                from: 0
                to: 100
                integer: false
                step: 1
                showValue: false
                value: Audios.muted ? 0 : Math.round(Audios.volume * 100)
                onMoved: (value) => Audios.setVolume(value)
            }
        }
    }

    // The place that the mouse shows.
    function setFromX(mx) {
        if (seekBar.width <= 0)
            return;
        var ratio = Math.max(0, Math.min(1, mx / seekBar.width));
        if (I18n.rtl)
            ratio = 1 - ratio;
        player.seekValue = ratio * Audios.duration;
    }
}
