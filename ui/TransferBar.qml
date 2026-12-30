import QtQuick
import QtQuick.Layouts
import "../lib"

// The work of the file manager that takes a while: a small floating picture
// with the progress around it. The words stand in a window that comes when
// the mouse rests on the picture, so that the files keep the room.
Item {
    id: bar
    // One picture for each kind of work that runs at the same time: the
    // work of this window (an unpacking, a packing) and the work of the
    // helper's queue (a copy, a move, a delete). Each keeps its own
    // counts, so the two never mix.
    property bool localWork: true
    readonly property bool opActive: localWork ? Fs.progressActive : Fs.backgroundActive
    readonly property string operation: localWork ? Fs.progressOperation : Fs.backgroundOperation
    readonly property int opCurrent: localWork ? Fs.progressCurrent : Fs.backgroundCurrent
    readonly property int opTotal: localWork ? Fs.progressTotal : Fs.backgroundTotal
    readonly property real opFraction: localWork ? Fs.progressFraction : Fs.backgroundFraction
    readonly property string opName: localWork ? Fs.progressName : Fs.backgroundName
    readonly property string opSourceDir: localWork ? Fs.progressSourceDir : Fs.backgroundSourceDir
    readonly property string opDestination: localWork ? Fs.progressDestination : Fs.backgroundDestination
    readonly property string opItemName: localWork ? Fs.progressItemName : Fs.backgroundItemName
    readonly property string opPhase: localWork ? Fs.progressPhase : Fs.backgroundPhase
    readonly property real opItemDone: localWork ? Fs.progressItemDone : Fs.backgroundItemDone
    readonly property real opItemTotal: localWork ? Fs.progressItemTotal : Fs.backgroundItemTotal
    readonly property real opSpeed: localWork ? Fs.progressSpeed : Fs.backgroundSpeed
    readonly property string workKind: localWork ? Fs.progressKind : Fs.backgroundKind
    readonly property string pauseText: Fs.backgroundPaused ? "Resume" : "Pause"
    readonly property string stopText: workKind === "copy" ? "Stop copying"
        : workKind === "move" ? "Stop moving"
        : workKind === "delete" ? "Stop deleting"
        : workKind === "trash" ? "Stop trashing"
        : workKind === "compress" ? "Stop compressing"
        : workKind === "extract" ? "Stop extracting"
        : "Stop"
    visible: opActive
    implicitWidth: bubbleSize
    implicitHeight: bubbleSize
    z: 10

    readonly property int bubbleSize: 64
    // The two rings speak of two scopes: the outer one is the whole work,
    // the inner one is the item in hand.
    readonly property real ratio: opFraction
    readonly property real itemRatio: opItemTotal > 0
        ? Math.max(0, Math.min(1, opItemDone / opItemTotal)) : 0
    readonly property int percent: opItemTotal > 0
        ? Math.round(100 * Math.min(1, opItemDone / opItemTotal)) : -1
    readonly property color ringBack: Theme.borderSoft
    // The whole work has a colour of its own, so that it is not taken for
    // the item in hand.
    readonly property color ringFront: Theme.success
    readonly property color ringItem: Theme.accent
    // The angle of the turning part while the whole work does not say how
    // far it has come.
    property real spinAngle: 0
    readonly property bool hovered: iconHover.hovered || popupHover.hovered
    // The words stay a little while after the mouse leaves, so that the way
    // from the picture to the words does not close them.
    property bool popupShown: false
    // The waiting job that is being dragged and the box it is over.
    property int queueDragFrom: -1
    property int queueDragTarget: -1
    readonly property int queueBoxHeight: 34
    readonly property int queueBoxSpacing: Math.max(4, Theme.spacingSmall)
    readonly property int queueMaxVisible: 5
    readonly property real queueListHeight: {
        var count = Fs.operationQueue.length;
        if (count <= 0)
            return 0;
        var full = count * queueBoxHeight + (count - 1) * queueBoxSpacing;
        var capped = queueMaxVisible * queueBoxHeight
            + (queueMaxVisible - 1) * queueBoxSpacing;
        return Math.min(full, capped);
    }

    function clearQueueDrag() {
        queueDragFrom = -1;
        queueDragTarget = -1;
    }

    function queueIndexAt(y) {
        var count = Fs.operationQueue.length;
        if (count <= 0)
            return -1;
        var pitch = queueBoxHeight + queueBoxSpacing;
        var scrolled = y + (queueList ? queueList.contentY : 0);
        var index = Math.floor((scrolled + queueBoxHeight / 2) / pitch);
        return Math.max(0, Math.min(count - 1, index));
    }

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
            + I18n.t("progress.items",
                job.count !== undefined ? job.count
                : (job.paths ? job.paths.length : 0));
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
                // Two circles, one inside the other, with a little room
                // between them.
                var outer = Math.max(1, middle - 3);
                var inner = Math.max(1, middle - 8);
                ctx.lineCap = "round";

                // The paths the work runs on, so that both rings are read
                // even where they have not begun.
                ctx.lineWidth = 3;
                ctx.strokeStyle = colour(bar.ringBack, 1);
                ctx.beginPath();
                ctx.arc(middle, middle, outer, 0, Math.PI * 2);
                ctx.stroke();
                ctx.lineWidth = 2;
                ctx.beginPath();
                ctx.arc(middle, middle, inner, 0, Math.PI * 2);
                ctx.stroke();

                // The whole work: the files that are done and the part of
                // the one in hand. While it does not say how far it is, a
                // part of the line turns.
                ctx.strokeStyle = colour(bar.ringFront, 1);
                ctx.lineWidth = 3;
                var start = -Math.PI / 2;
                var span = Math.PI * 2;
                if (bar.ratio <= 0) {
                    start = -Math.PI / 2 + bar.spinAngle * Math.PI / 180;
                    span = Math.PI * 0.65;
                } else {
                    span *= bar.ratio;
                }
                ctx.beginPath();
                ctx.arc(middle, middle, outer, start, start + span);
                ctx.stroke();

                // The item in hand, in the circle within.
                if (bar.itemRatio > 0) {
                    ctx.strokeStyle = colour(bar.ringItem, 1);
                    ctx.lineWidth = 2;
                    ctx.beginPath();
                    ctx.arc(middle, middle, inner, -Math.PI / 2,
                        -Math.PI / 2 + Math.PI * 2 * bar.itemRatio);
                    ctx.stroke();
                }
            }

            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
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
        // A work that begins again does not begin in the middle of a turn.
        if (ratio > 0)
            spinAngle = 0;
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
        function onProgressItemDoneChanged() { ring.requestPaint() }
        function onProgressItemTotalChanged() { ring.requestPaint() }
        function onBackgroundCurrentChanged() { ring.requestPaint() }
        function onBackgroundTotalChanged() { ring.requestPaint() }
        function onBackgroundActiveChanged() { ring.requestPaint() }
        function onBackgroundFractionChanged() { ring.requestPaint() }
        function onBackgroundItemDoneChanged() { ring.requestPaint() }
        function onBackgroundItemTotalChanged() { ring.requestPaint() }
        function onBackgroundFinishedChanged() {
            if (!bar.localWork && Fs.backgroundFinished) {
                hideTimer.stop();
                bar.popupShown = true;
            }
        }
    }

    Component.onCompleted: ring.requestPaint()

    // While the whole work does not say how far it has come, the outer
    // ring turns.
    NumberAnimation on spinAngle {
        from: 0
        to: 360
        duration: 1200
        loops: Animation.Infinite
        running: bar.opActive && bar.ratio <= 0
            && (bar.localWork || !Fs.backgroundPaused)
    }

    onSpinAngleChanged: ring.requestPaint()

    // The words that belong to the work. They are only in the way when the
    // mouse asks for them.
    Rectangle {
        id: popup
        readonly property int padding: Math.max(16, Theme.spacing * 2)
        readonly property int sectionSpacing: Math.max(8, Theme.spacing)
        visible: bar.popupShown
        width: 360
        height: popupLayout.implicitHeight + padding * 2
        anchors.right: parent.right
        anchors.bottom: parent.top
        anchors.bottomMargin: Math.max(6, Theme.spacingSmall)
        radius: Theme.radiusSmall
        color: Theme.bgAlt
        border.width: 1
        border.color: Theme.borderSoft
        z: 11

        HoverHandler {
            id: popupHover
        }

        ColumnLayout {
            id: popupLayout
            anchors.fill: parent
            anchors.margins: popup.padding
            spacing: popup.sectionSpacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            ColumnLayout {
                Layout.fillWidth: true
                spacing: Math.max(3, Theme.spacingSmall)

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingSmall
                    layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

                    Text {
                        Layout.fillWidth: true
                        text: bar.operation
                        color: Theme.text
                        font.pixelSize: Theme.fontSizeSmall
                        font.bold: true
                        horizontalAlignment: I18n.alignment
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        id: stopButton
                        visible: bar.localWork || !Fs.backgroundFinished
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: Math.ceil(stopText.implicitWidth + 6)
                        implicitHeight: Math.ceil(stopText.implicitHeight + 6)
                        radius: Theme.radiusSmall
                        color: stopMouse.containsMouse && (bar.localWork || !Fs.backgroundActionBusy)
                            ? Qt.lighter(Theme.danger, 1.12) : Theme.danger
                        opacity: bar.localWork || !Fs.backgroundActionBusy ? 1 : 0.45
                        Accessible.role: Accessible.Button
                        Accessible.name: bar.stopText
                        Accessible.onPressAction: if (bar.localWork || !Fs.backgroundActionBusy)
                            bar.localWork ? Fs.cancelLocalOperation() : Fs.cancelBackgroundOperation()

                        Text {
                            id: stopText
                            anchors.centerIn: parent
                            text: bar.stopText
                            color: Theme.readableTextOn(Theme.danger)
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        MouseArea {
                            id: stopMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!bar.localWork && Fs.backgroundActionBusy)
                                    return;
                                bar.localWork ? Fs.cancelLocalOperation() : Fs.cancelBackgroundOperation();
                            }
                        }
                    }

                    Rectangle {
                        id: pauseButton
                        visible: !bar.localWork && Fs.backgroundActive
                            && !Fs.backgroundFinished
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: Math.ceil(pauseText.implicitWidth + 6)
                        implicitHeight: Math.ceil(pauseText.implicitHeight + 6)
                        radius: Theme.radiusSmall
                        color: {
                            var base = Fs.backgroundPaused ? Theme.success : Theme.accent;
                            return pauseMouse.containsMouse && !Fs.backgroundActionBusy
                                ? Qt.lighter(base, 1.12) : base;
                        }
                        opacity: Fs.backgroundActionBusy ? 0.45 : 1
                        Accessible.role: Accessible.Button
                        Accessible.name: bar.pauseText
                        Accessible.onPressAction: if (!Fs.backgroundActionBusy) {
                            if (Fs.backgroundPaused)
                                Fs.resumeBackgroundOperation();
                            else
                                Fs.pauseBackgroundOperation();
                        }

                        Text {
                            id: pauseText
                            anchors.centerIn: parent
                            text: bar.pauseText
                            color: Theme.accentText
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        MouseArea {
                            id: pauseMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (Fs.backgroundActionBusy)
                                    return;
                                if (Fs.backgroundPaused)
                                    Fs.resumeBackgroundOperation();
                                else
                                    Fs.pauseBackgroundOperation();
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: !bar.localWork && Fs.backgroundFinished
                    text: "Finished"
                    color: Theme.success
                    font.pixelSize: Theme.fontSizeSmall
                    font.bold: true
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: !bar.localWork && !Fs.backgroundFinished
                        && Fs.backgroundPaused
                    text: "Paused"
                    color: Theme.warning
                    font.pixelSize: Theme.fontSizeSmall
                    font.bold: true
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: bar.opTotal > 0
                    text: I18n.t("progress.current", bar.opCurrent, bar.opTotal)
                    color: Theme.text
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                // Where the item comes from, where it goes and what it is
                // called: three lines, so that a long folder does not hide
                // the name of the item itself.
                Text {
                    Layout.fillWidth: true
                    visible: bar.opSourceDir.length > 0
                    text: I18n.t("progress.sourceDir") + ": " + bar.opSourceDir
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideMiddle
                }

                Text {
                    Layout.fillWidth: true
                    visible: bar.opDestination.length > 0
                    text: I18n.t("progress.destDir") + ": " + bar.opDestination
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideMiddle
                }

                Text {
                    Layout.fillWidth: true
                    visible: bar.opItemName.length > 0
                    text: I18n.t("progress.item") + ": " + bar.opItemName
                    color: Theme.text
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    visible: bar.opItemTotal > 0
                    text: I18n.t("progress.current",
                        Format.size(bar.opItemDone), Format.size(bar.opItemTotal))
                    color: Theme.success
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: bar.opPhase.length > 0
                    text: bar.opPhase === "copy" ? I18n.t("progress.phaseCopy")
                        : bar.opPhase === "compress" ? I18n.t("progress.phaseCompress")
                        : bar.opPhase === "extract" ? I18n.t("progress.phaseExtract")
                        : I18n.t("progress.phaseRemove")
                    color: Theme.success
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: bar.opItemTotal > 0
                    text: (bar.opSpeed >= 1
                        ? I18n.t("progress.rate", Format.size(bar.opSpeed)) + "  " : "")
                        + I18n.t("progress.percent", bar.percent)
                    color: Theme.warning
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                // The work that waits behind the one in hand: every job
                // stands in a box of its own, can be cancelled on its own
                // and can be dragged to another place in the line.
                Text {
                    Layout.fillWidth: true
                    visible: Fs.operationQueue.length > 0
                    Layout.topMargin: Fs.operationQueue.length > 0 ? Theme.spacingSmall : 0
                    text: I18n.t("progress.queue", Fs.operationQueue.length)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                ListView {
                    id: queueList
                    Layout.fillWidth: true
                    Layout.preferredHeight: bar.queueListHeight
                    implicitHeight: bar.queueListHeight
                    visible: Fs.operationQueue.length > 0
                    clip: true
                    spacing: bar.queueBoxSpacing
                    model: Fs.operationQueue
                    interactive: contentHeight > height
                    boundsBehavior: Flickable.StopAtBounds

                    delegate: Rectangle {
                        id: waitingBox
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        height: bar.queueBoxHeight
                        radius: Theme.radiusSmall
                        color: bar.queueDragFrom === waitingBox.index
                            ? Theme.surfaceHover : Theme.surface
                        border.width: 1
                        border.color: bar.queueDragFrom === waitingBox.index
                                || bar.queueDragTarget === waitingBox.index
                            ? Theme.accent : Theme.borderSoft
                        opacity: bar.queueDragFrom === waitingBox.index ? 0.65 : 1

                        MouseArea {
                            id: waitingDrag
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton
                            hoverEnabled: true
                            cursorShape: bar.queueDragFrom === waitingBox.index
                                ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                            property real pressY: 0
                            property bool movingItem: false

                            onPressed: (mouse) => {
                                pressY = mouse.y;
                                movingItem = false;
                            }
                            onPositionChanged: (mouse) => {
                                if (!pressed)
                                    return;
                                if (!movingItem
                                        && Math.abs(mouse.y - pressY) <= 6)
                                    return;
                                if (!movingItem) {
                                    movingItem = true;
                                    bar.queueDragFrom = waitingBox.index;
                                }
                                var pos = mapToItem(queueList, mouse.x, mouse.y);
                                bar.queueDragTarget = bar.queueIndexAt(pos.y);
                            }
                            onReleased: {
                                if (!movingItem) {
                                    bar.clearQueueDrag();
                                    return;
                                }
                                var from = bar.queueDragFrom;
                                var to = bar.queueDragTarget;
                                bar.clearQueueDrag();
                                if (from >= 0 && to >= 0 && from !== to)
                                    Fs.moveQueuedOperation(from, to);
                            }
                            onCanceled: bar.clearQueueDrag()
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            anchors.topMargin: 5
                            anchors.bottomMargin: 5
                            spacing: 6
                            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

                            Text {
                                text: "≡"
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSizeSmall
                            }

                            Text {
                                id: waitingLabel
                                Layout.fillWidth: true
                                text: bar.queueLine(waitingBox.modelData)
                                color: Theme.text
                                font.pixelSize: Theme.fontSizeSmall
                                horizontalAlignment: I18n.alignment
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                id: waitingPerform
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: Math.ceil(waitingPerformText.implicitWidth + 8)
                                implicitHeight: 24
                                radius: Theme.radiusSmall
                                color: waitingPerformMouse.containsMouse && !Fs.backgroundActionBusy
                                    ? Qt.lighter(Theme.accent, 1.12) : Theme.accent
                                opacity: Fs.backgroundActionBusy ? 0.45 : 1
                                Accessible.role: Accessible.Button
                                Accessible.name: "Perform waiting operation in parallel"
                                Accessible.onPressAction: if (!Fs.backgroundActionBusy)
                                    Fs.performQueuedOperation(waitingBox.modelData.id)

                                Text {
                                    id: waitingPerformText
                                    anchors.centerIn: parent
                                    text: "Perform"
                                    color: Theme.accentText
                                    font.pixelSize: Theme.fontSizeSmall
                                }

                                MouseArea {
                                    id: waitingPerformMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (Fs.backgroundActionBusy)
                                            return;
                                        Fs.performQueuedOperation(waitingBox.modelData.id);
                                    }
                                }
                            }

                            Rectangle {
                                id: waitingCancel
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 24
                                implicitHeight: 24
                                radius: width / 2
                                color: waitingCancelMouse.containsMouse && !Fs.backgroundActionBusy
                                    ? Qt.lighter(Theme.crimson, 1.15) : Theme.crimson
                                opacity: Fs.backgroundActionBusy ? 0.45 : 1
                                Accessible.role: Accessible.Button
                                Accessible.name: "Cancel waiting operation"
                                Accessible.onPressAction: if (!Fs.backgroundActionBusy)
                                    Fs.cancelQueuedOperation(waitingBox.modelData.id)

                                Icon {
                                    anchors.centerIn: parent
                                    width: 11
                                    height: 11
                                    iconSize: width
                                    source: Icons.white("close")
                                }

                                MouseArea {
                                    id: waitingCancelMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (Fs.backgroundActionBusy)
                                            return;
                                        Fs.cancelQueuedOperation(waitingBox.modelData.id);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: Theme.borderSoft
            }

            // The actions of the finished work stand on one lower row so
            // that the words above keep their full width and the buttons
            // stay easy to reach.
            RowLayout {
                id: actionRow
                Layout.fillWidth: true
                spacing: Theme.spacingSmall
                layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

                Item {
                    Layout.fillWidth: true
                }

                Rectangle {
                    id: undoButton
                    visible: !bar.localWork && Fs.backgroundFinished && Fs.backgroundUndoAvailable
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: Math.ceil(undoText.implicitWidth + 6)
                    implicitHeight: Math.ceil(undoText.implicitHeight + 6)
                    radius: Theme.radiusSmall
                    color: undoMouse.containsMouse && !Fs.backgroundActionBusy
                        ? Qt.lighter(Theme.accent, 1.12) : Theme.accent
                    opacity: Fs.backgroundActionBusy ? 0.45 : 1
                    Accessible.role: Accessible.Button
                    Accessible.name: "Undo"
                    Accessible.onPressAction: if (!Fs.backgroundActionBusy) Fs.undoBackgroundOperation()

                    Text {
                        id: undoText
                        anchors.centerIn: parent
                        text: "Undo"
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    MouseArea {
                        id: undoMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!Fs.backgroundActionBusy)
                                Fs.undoBackgroundOperation();
                        }
                    }
                }

                Rectangle {
                    id: finishButton
                    visible: !bar.localWork && Fs.backgroundFinished
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: Math.ceil(finishText.implicitWidth + 6)
                    implicitHeight: Math.ceil(finishText.implicitHeight + 6)
                    radius: Theme.radiusSmall
                    color: finishMouse.containsMouse && !Fs.backgroundActionBusy
                        ? Qt.lighter(Theme.success, 1.12) : Theme.success
                    opacity: Fs.backgroundActionBusy ? 0.45 : 1
                    Accessible.role: Accessible.Button
                    Accessible.name: "Finish"
                    Accessible.onPressAction: if (!Fs.backgroundActionBusy) Fs.finishBackgroundOperation()

                    Text {
                        id: finishText
                        anchors.centerIn: parent
                        text: "Finish"
                        color: Theme.readableTextOn(Theme.success)
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    MouseArea {
                        id: finishMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!Fs.backgroundActionBusy)
                                Fs.finishBackgroundOperation();
                        }
                    }
                }
            }
        }
    }
}
