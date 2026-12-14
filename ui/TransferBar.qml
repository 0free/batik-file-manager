import QtQuick
import QtQuick.Layouts
import "../lib"

// The work of the file manager that takes a while: a small floating picture
// with the progress around it. The words stand in a window that comes when
// the mouse rests on the picture, so that the files keep the room.
Item {
    id: bar
    visible: Fs.progressActive
    implicitWidth: bubbleSize
    implicitHeight: bubbleSize
    z: 10

    readonly property int bubbleSize: 42
    readonly property real ratio: Fs.progressFraction
    readonly property int percent: Fs.progressItemTotal > 0
        ? Math.round(100 * Math.min(1, Fs.progressItemDone / Fs.progressItemTotal)) : -1
    readonly property color ringBack: Theme.borderSoft
    readonly property color ringFront: Theme.accent
    readonly property bool hovered: iconHover.hovered || popupHover.hovered
    // The words stay a little while after the mouse leaves, so that the way
    // from the picture to the words does not close them.
    property bool popupShown: false

    // The name of a kind of work, as the file manager calls it.
    function operationLabel(kind) {
        if (kind === "copy")
            return I18n.t("progress.copying");
        if (kind === "move")
            return I18n.t("progress.moving");
        if (kind === "delete")
            return I18n.t("progress.deleting");
        if (kind === "trash")
            return I18n.t("progress.trashing");
        return "";
    }

    // A line for the work that waits behind the one in hand.
    function queueLine(job) {
        if (!job)
            return "";
        return operationLabel(job.kind) + " · "
            + I18n.t("progress.items", job.paths ? job.paths.length : 0);
    }

    Rectangle {
        id: bubble
        anchors.fill: parent
        radius: width / 2
        color: bar.hovered ? Theme.surfaceHover : Theme.bgAlt
        border.width: 1
        border.color: Theme.borderSoft

        Canvas {
            id: ring
            anchors.fill: parent
            anchors.margins: 3
            rotation: 0

            // The place in the work is a line around the picture. While the
            // work does not say how far it is, a part of the line turns.
            function colour(c, alpha) {
                return "rgba(" + Math.round(c.r * 255) + ", " + Math.round(c.g * 255)
                    + ", " + Math.round(c.b * 255) + ", " + alpha + ")";
            }

            onPaint: {
                var ctx = getContext("2d");
                ctx.reset();
                var middle = Math.min(width, height) / 2;
                var lineRadius = Math.max(1, middle - 2);
                ctx.lineWidth = 3;
                ctx.lineCap = "round";
                ctx.strokeStyle = colour(bar.ringBack, 1);
                ctx.beginPath();
                ctx.arc(middle, middle, lineRadius, 0, Math.PI * 2);
                ctx.stroke();
                ctx.strokeStyle = colour(bar.ringFront, 1);
                var span = bar.ratio > 0
                    ? Math.PI * 2 * bar.ratio : Math.PI * 0.65;
                ctx.beginPath();
                ctx.arc(middle, middle, lineRadius, -Math.PI / 2,
                    -Math.PI / 2 + span);
                ctx.stroke();
            }

            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()

            RotationAnimator on rotation {
                from: 0
                to: 360
                duration: 1200
                loops: Animation.Infinite
                running: Fs.progressActive && bar.ratio <= 0
            }
        }

        Text {
            anchors.centerIn: parent
            // While the bytes of the item in hand are known, the place in
            // the work stands in the bubble itself, not only in the words.
            text: bar.percent >= 0 ? bar.percent + "%" : "⇅"
            color: Theme.text
            font.pixelSize: Math.round(parent.height * (bar.percent >= 0 ? 0.3 : 0.4))
        }
    }

    HoverHandler {
        id: iconHover
    }

    onHoveredChanged: {
        if (hovered) {
            hideTimer.stop();
            popupShown = true;
        } else {
            hideTimer.restart();
        }
    }

    // When the work ends, the words go at once. When it starts again they
    // wait for the mouse, as they did the first time.
    onVisibleChanged: {
        if (!visible) {
            hideTimer.stop();
            popupShown = false;
        }
    }

    onRatioChanged: {
        if (ratio > 0)
            ring.rotation = 0;
    }

    Timer {
        id: hideTimer
        interval: 250
        onTriggered: bar.popupShown = false
    }

    Connections {
        target: Fs
        function onProgressCurrentChanged() { ring.requestPaint() }
        function onProgressTotalChanged() { ring.requestPaint() }
        function onProgressActiveChanged() { ring.requestPaint() }
        function onProgressFractionChanged() { ring.requestPaint() }
    }

    Component.onCompleted: ring.requestPaint()

    // The words that belong to the work. They are only in the way when the
    // mouse asks for them.
    Rectangle {
        id: popup
        visible: bar.popupShown
        width: 340
        height: words.implicitHeight + Theme.spacing * 2
        anchors.right: parent.right
        anchors.bottom: parent.top
        radius: Theme.radiusSmall
        color: Theme.bgAlt
        border.width: 1
        border.color: Theme.borderSoft
        z: 11

        HoverHandler {
            id: popupHover
        }

        RowLayout {
            id: words
            anchors.fill: parent
            anchors.margins: Theme.spacing
            spacing: Theme.spacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: Fs.progressOperation
                    color: Theme.text
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    visible: Fs.progressTotal > 0
                    text: I18n.t("progress.current", Fs.progressCurrent, Fs.progressTotal)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                // The item in hand, as the work itself reports it: the
                // place it works on, the bytes, the phase and how fast
                // they go by. A move first writes to the destination and
                // only then removes from the source, so the phase says
                // which of the two is happening.
                Text {
                    Layout.fillWidth: true
                    visible: Fs.progressName.length > 0
                    text: Fs.progressName
                    color: Theme.text
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    visible: Fs.progressItemTotal > 0
                    text: I18n.t("progress.current",
                        Format.size(Fs.progressItemDone), Format.size(Fs.progressItemTotal))
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: Fs.progressPhase.length > 0
                    text: Fs.progressPhase === "copy" ? I18n.t("progress.phaseCopy")
                        : Fs.progressPhase === "extract" ? I18n.t("progress.phaseExtract")
                        : I18n.t("progress.phaseRemove")
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: Fs.progressItemTotal > 0
                    text: (Fs.progressSpeed >= 1
                        ? I18n.t("progress.rate", Format.size(Fs.progressSpeed)) + "  " : "")
                        + I18n.t("progress.percent", bar.percent)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                // The work that waits behind the one in hand: copying,
                // moving, deleting and trashing, one after the other.
                Text {
                    Layout.fillWidth: true
                    visible: Fs.operationQueue.length > 0
                    Layout.topMargin: Fs.operationQueue.length > 0 ? Theme.spacingSmall : 0
                    text: I18n.t("progress.queue", Fs.operationQueue.length)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                Repeater {
                    // A long line would make the words taller than the
                    // screen; the rest is counted in one line.
                    model: Fs.operationQueue.slice(0, 3)

                    delegate: Text {
                        Layout.fillWidth: true
                        text: bar.queueLine(modelData)
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSizeSmall
                        horizontalAlignment: I18n.alignment
                        elide: Text.ElideRight
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: Fs.operationQueue.length > 3
                    text: I18n.t("progress.queueMore", Fs.operationQueue.length - 3)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }
            }

            Rectangle {
                id: cancelButton
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: Math.max(24, cancelText.implicitWidth + Theme.spacing)
                implicitHeight: Math.max(24, cancelText.implicitHeight + Theme.spacingSmall)
                radius: Theme.radiusSmall
                color: cancelMouse.containsMouse ? Theme.surfaceHover : "transparent"
                Accessible.role: Accessible.Button
                Accessible.name: I18n.t("common.cancel")
                Accessible.onPressAction: Fs.cancelOperations()

                Text {
                    id: cancelText
                    anchors.centerIn: parent
                    text: "×"
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                }

                MouseArea {
                    id: cancelMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Fs.cancelOperations()
                }
            }
        }
    }
}
