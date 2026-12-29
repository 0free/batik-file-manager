import QtQuick
import QtQuick.Controls
import "../lib"

// Slide-in keyboard shortcuts management panel.
Rectangle {
    id: panel

    property bool shown: false

    width: Math.min(Config.settingsPanelWidth, parent ? parent.width : Config.settingsPanelWidth)
    height: parent.height
    color: Theme.bgAlt
    z: 890
    visible: shown

    transform: Translate {
        x: panel.shown ? 0 : (I18n.rtl ? -panel.width : panel.width)
        Behavior on x {
            NumberAnimation {
                duration: 180
                easing.type: Easing.OutCubic
            }
        }
    }

    // Inner padding of the panel, independent of the global spacing.
    readonly property int padding: 14

    // The key that is waited for is caught by an item that can only be seen
    // while the panel is open, so a capture that is still running has to be
    // given up when the panel goes away. Otherwise every shortcut of the
    // window stays asleep until the panel is opened again.
    onShownChanged: {
        if (!shown) {
            Config.capturingShortcut = false;
            Config.capturingId = "";
        }
    }

    // The escape key closes the panel when it holds the focus. The window
    // closes it as well, the key is taken by the window first.
    Keys.onEscapePressed: panel.shown = false

    PanelResizeHandle {}

    // Header ---------------------------------------------------------------
    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 46

        Text {
            anchors.left: I18n.rtl ? closeButton.right : parent.left
            anchors.leftMargin: I18n.rtl ? 8 : 14
            anchors.right: I18n.rtl ? parent.right : closeButton.left
            anchors.rightMargin: I18n.rtl ? 14 : 8
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.t("shortcut.section")
            color: Theme.text
            font.pixelSize: Theme.fontSize + 2
            font.bold: true
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
        }

        AppButton {
            id: closeButton
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.leftMargin: I18n.rtl ? 14 - 6 : 0
            anchors.rightMargin: I18n.rtl ? 0 : 14 - 6
            anchors.verticalCenter: parent.verticalCenter
            icon: "close"
            closeButton: true
            tooltip: I18n.t("settings.close")
            buttonSize: 30
            onClicked: panel.shown = false
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }
    }

    Flickable {
        id: scroll
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: body.implicitHeight + Theme.spacing * 2
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: Math.max(Theme.spacing, 10)

            Text {
                text: I18n.t("shortcut.sectionHint")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                font.letterSpacing: 0.8
                leftPadding: 4
                bottomPadding: 4
                wrapMode: Text.Wrap
                width: body.width
            }

            Repeater {
                model: Config.shortcutCatalog

                delegate: Rectangle {
                    required property var modelData

                    width: body.width
                    height: 32
                    radius: Theme.radiusSmall
                    color: rowMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Text {
                        anchors.left: I18n.rtl ? keyText.right : parent.left
                        anchors.leftMargin: I18n.rtl ? 8 : 8
                        anchors.right: I18n.rtl ? parent.right : keyText.left
                        anchors.rightMargin: I18n.rtl ? 8 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: Config.shortcutLabel(modelData)
                        color: Theme.text
                        font.pixelSize: Theme.fontSizeSmall
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.alignment
                    }

                    Text {
                        id: keyText
                        anchors.left: I18n.rtl ? parent.left : undefined
                        anchors.right: I18n.rtl ? undefined : parent.right
                        anchors.leftMargin: I18n.rtl ? 8 : 0
                        anchors.rightMargin: I18n.rtl ? 0 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: Config.capturingShortcut && Config.capturingId === modelData.id
                            ? I18n.t("shortcut.pressKey")
                            : Config.shortcutSequence(modelData.id)
                        color: Theme.accent
                        font.pixelSize: Theme.fontSizeSmall
                        font.family: Theme.monoFamily
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Config.capturingId = modelData.id;
                            Config.capturingShortcut = true;
                            keyCapture.forceActiveFocus();
                        }
                    }
                }
            }

            Rectangle {
                width: body.width
                height: 32
                radius: Theme.radiusSmall
                color: resetMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: Theme.border

                Text {
                    anchors.centerIn: parent
                    text: I18n.t("shortcut.reset")
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                }

                MouseArea {
                    id: resetMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Config.resetShortcuts()
                }
            }
        }
    }

    // The key that is waited for is caught here. A shortcut must either use a
    // modifier (Ctrl / Alt / Shift / Super) together with a key, or stand
    // alone when it is F1–F12. Escape on its own cancels the capture, but
    // Ctrl+Escape (or any modified Escape) is captured as a shortcut.
    Item {
        id: keyCapture
        anchors.fill: parent
        visible: Config.capturingShortcut
        z: 700

        Keys.onPressed: (event) => {
            event.accepted = true;
            var mods = event.modifiers & (Qt.ControlModifier | Qt.AltModifier
                | Qt.ShiftModifier | Qt.MetaModifier);
            if (event.key === Qt.Key_Escape && mods === 0) {
                Config.capturingShortcut = false;
                Config.capturingId = "";
                return;
            }
            var sequence = Config.sequenceFromEvent(event);
            if (sequence.length === 0)
                return;
            // Validate: F1–F12 may stand alone, everything else
            // needs at least one modifier key.
            var key = event.key;
            var isModifierless =
                (key >= Qt.Key_F1 && key <= Qt.Key_F12);
            var hasModifier = mods;
            if (!isModifierless && !hasModifier)
                return;
            Config.setShortcut(Config.capturingId, sequence);
            Config.capturingShortcut = false;
            Config.capturingId = "";
        }
    }
}
