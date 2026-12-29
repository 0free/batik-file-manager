import QtQuick
import QtQuick.Layouts
import "../lib"

// The built-in image editor.
//
// The picture is shown with the changes that were made. Turning, mirroring
// and cutting a part out are kept as short words, the helper makes the
// picture for them. Saving writes the changes into the original file.
Item {
    id: editor

    // The window asks to be closed. The window closes the editor.
    signal closeRequested()

    // The part of the picture that is cut out, as parts of the picture.
    property real cropX: 0.08
    property real cropY: 0.08
    property real cropW: 0.84
    property real cropH: 0.84
    property bool cropMode: false
    // "save" or "close" while a question stands on the screen.
    property string confirmMode: ""

    focus: true

    readonly property bool blocked: PhotoEditor.saving
    // The part of the stage in which the picture really stands. The picture
    // keeps its shape, so the room beside it is left empty.
    readonly property real shownW: {
        if (!PhotoEditor.opened || PhotoEditor.shownWidth <= 0
                || PhotoEditor.shownHeight <= 0)
            return 0;
        return Math.min(imageBox.width * PhotoEditor.shownHeight / PhotoEditor.shownWidth,
                        imageBox.height) * PhotoEditor.shownWidth / PhotoEditor.shownHeight;
    }
    readonly property real shownH: {
        if (shownW <= 0 || PhotoEditor.shownWidth <= 0)
            return 0;
        return shownW * PhotoEditor.shownHeight / PhotoEditor.shownWidth;
    }
    readonly property real shownX: imageBox.x + (imageBox.width - shownW) / 2
    readonly property real shownY: imageBox.y + (imageBox.height - shownH) / 2
    readonly property real frameX: shownX + cropX * shownW
    readonly property real frameY: shownY + cropY * shownH
    readonly property real frameW: cropW * shownW
    readonly property real frameH: cropH * shownH

    function beginCrop() {
        if (blocked || PhotoEditor.previewWidth <= 0)
            return;
        cropX = 0.08;
        cropY = 0.08;
        cropW = 0.84;
        cropH = 0.84;
        cropMode = true;
        editor.forceActiveFocus();
    }

    function cancelCrop() {
        cropMode = false;
        editor.forceActiveFocus();
    }

    function applyCrop() {
        if (!cropMode)
            return;
        PhotoEditor.crop(cropX, cropY, cropW, cropH);
        cropMode = false;
        editor.forceActiveFocus();
    }

    // The close button of the header. A picture that was changed is not
    // thrown away without asking.
    function requestClose() {
        if (blocked)
            return;
        if (PhotoEditor.dirty) {
            confirmMode = "close";
            return;
        }
        closeRequested();
    }

    // The window was closed from its frame. The window calls this when the
    // picture was changed, so that the question can be asked here.
    function askClose() {
        if (blocked)
            return;
        confirmMode = "close";
        editor.forceActiveFocus();
    }

    function requestSave() {
        if (blocked || !PhotoEditor.dirty)
            return;
        confirmMode = "save";
    }

    function answerYes() {
        var mode = confirmMode;
        confirmMode = "";
        if (mode === "save")
            PhotoEditor.save();
        else if (mode === "close")
            closeRequested();
        editor.forceActiveFocus();
    }

    function answerNo() {
        confirmMode = "";
        editor.forceActiveFocus();
    }

    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Escape) {
            if (confirmMode.length > 0)
                answerNo();
            else if (cropMode)
                cancelCrop();
            else
                requestClose();
            event.accepted = true;
            return;
        }
        if (confirmMode.length > 0 || cropMode)
            return;
        if (event.key === Qt.Key_Z && (event.modifiers & Qt.ControlModifier)) {
            PhotoEditor.undo();
            event.accepted = true;
        } else if (event.key === Qt.Key_S && (event.modifiers & Qt.ControlModifier)) {
            requestSave();
            event.accepted = true;
        }
    }

    // The header -------------------------------------------------------------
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
                text: (PhotoEditor.dirty ? "• " : "") + PhotoEditor.name
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            Text {
                visible: PhotoEditor.shownWidth > 0 && PhotoEditor.shownHeight > 0
                text: PhotoEditor.shownWidth + " × " + PhotoEditor.shownHeight
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "undo"
                tooltip: I18n.t("imageEdit.undo")
                enabled: PhotoEditor.dirty && !blocked && !cropMode
                onClicked: PhotoEditor.undo()
            }

            AppButton {
                icon: "refresh"
                tooltip: I18n.t("imageEdit.reset")
                enabled: PhotoEditor.dirty && !blocked && !cropMode
                onClicked: PhotoEditor.reset()
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "rotateleft"
                tooltip: I18n.t("imageEdit.rotateLeft")
                enabled: !blocked && !cropMode
                onClicked: PhotoEditor.rotateLeft()
            }

            AppButton {
                icon: "rotate"
                tooltip: I18n.t("imageEdit.rotateRight")
                enabled: !blocked && !cropMode
                onClicked: PhotoEditor.rotateRight()
            }

            AppButton {
                icon: "fliph"
                tooltip: I18n.t("imageEdit.flipHorizontal")
                enabled: !blocked && !cropMode
                onClicked: PhotoEditor.flipHorizontal()
            }

            AppButton {
                icon: "flipv"
                tooltip: I18n.t("imageEdit.flipVertical")
                enabled: !blocked && !cropMode
                onClicked: PhotoEditor.flipVertical()
            }

            AppButton {
                icon: "crop"
                tooltip: I18n.t("imageEdit.crop")
                enabled: !blocked && !cropMode && PhotoEditor.previewWidth > 0
                onClicked: editor.beginCrop()
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "save"
                tooltip: I18n.t("imageEdit.save")
                enabled: PhotoEditor.dirty && !blocked
                onClicked: editor.requestSave()
            }

            AppButton {
                icon: "close"
                closeButton: true
                tooltip: I18n.t("imageEdit.close")
                enabled: !blocked
                onClicked: editor.requestClose()
            }
        }
    }

    // The picture ------------------------------------------------------------
    Rectangle {
        id: stage
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: cropBar.top
        color: Theme.bg
        clip: true

        Item {
            id: imageBox
            anchors.fill: parent
            anchors.margins: Theme.spacing

            Image {
                id: picture
                anchors.fill: parent
                source: PhotoEditor.previewSource
                fillMode: Image.PreserveAspectFit
                sourceSize: Qt.size(2560, 2560)
                asynchronous: true
                cache: false
                smooth: true
            }
        }

        // The mark of work while the picture is being made.
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.spacing
            visible: PhotoEditor.busy
            width: workingRow.implicitWidth + 24
            height: 36
            radius: Theme.radiusSmall
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            Row {
                id: workingRow
                anchors.centerIn: parent
                spacing: 8

                Spinner {
                    width: 18
                    height: 18
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t("imageEdit.working")
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.spacingLarge
            width: Math.max(40, parent.width - Theme.spacingLarge * 2)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            visible: PhotoEditor.errorText.length > 0 && !PhotoEditor.busy
            text: PhotoEditor.errorText
            color: Theme.danger
            font.pixelSize: Theme.fontSizeSmall
            z: 8
        }

        // The frame of the cut -------------------------------------------------
        Item {
            id: cropLayer
            anchors.fill: parent
            visible: editor.cropMode && editor.shownW > 0 && !editor.blocked
            z: 6

            // The picture outside the frame is darkened, so that the part
            // that stays is seen at once.
            Rectangle {
                x: editor.shownX
                y: editor.shownY
                width: editor.shownW
                height: Math.max(0, editor.frameY - editor.shownY)
                color: "#000000"
                opacity: 0.5
            }
            Rectangle {
                x: editor.shownX
                y: editor.frameY + editor.frameH
                width: editor.shownW
                height: Math.max(0, editor.shownY + editor.shownH
                    - editor.frameY - editor.frameH)
                color: "#000000"
                opacity: 0.5
            }
            Rectangle {
                x: editor.shownX
                y: editor.frameY
                width: Math.max(0, editor.frameX - editor.shownX)
                height: editor.frameH
                color: "#000000"
                opacity: 0.5
            }
            Rectangle {
                x: editor.frameX + editor.frameW
                y: editor.frameY
                width: Math.max(0, editor.shownX + editor.shownW
                    - editor.frameX - editor.frameW)
                height: editor.frameH
                color: "#000000"
                opacity: 0.5
            }

            Rectangle {
                x: editor.frameX
                y: editor.frameY
                width: editor.frameW
                height: editor.frameH
                color: "transparent"
                border.width: 2
                border.color: Theme.accent
            }

            // The lines of the thirds help to place the frame.
            Repeater {
                model: 2
                Rectangle {
                    required property int index
                    x: editor.frameX + editor.frameW * (index + 1) / 3
                    y: editor.frameY
                    width: 1
                    height: editor.frameH
                    color: Theme.accent
                    opacity: 0.5
                }
            }
            Repeater {
                model: 2
                Rectangle {
                    required property int index
                    x: editor.frameX
                    y: editor.frameY + editor.frameH * (index + 1) / 3
                    width: editor.frameW
                    height: 1
                    color: Theme.accent
                    opacity: 0.5
                }
            }

            // The frame is moved with the mouse.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                cursorShape: Qt.SizeAllCursor
                preventStealing: true
                property point startPoint
                property real startX: 0
                property real startY: 0
                onPressed: (mouse) => {
                    startPoint = mapToItem(null, mouse.x, mouse.y);
                    startX = editor.cropX;
                    startY = editor.cropY;
                }
                onPositionChanged: (mouse) => {
                    if (!pressed || editor.shownW <= 0 || editor.shownH <= 0)
                        return;
                    var point = mapToItem(null, mouse.x, mouse.y);
                    var dx = (point.x - startPoint.x) / editor.shownW;
                    var dy = (point.y - startPoint.y) / editor.shownH;
                    editor.cropX = Math.max(0, Math.min(1 - editor.cropW,
                        startX + dx));
                    editor.cropY = Math.max(0, Math.min(1 - editor.cropH,
                        startY + dy));
                }
            }

            // The eight handles change the sides of the frame.
            Repeater {
                z: 10
                model: [
                    { "hx": 0, "hy": 0, "cursor": Qt.SizeFDiagCursor },
                    { "hx": 0.5, "hy": 0, "cursor": Qt.SizeVerCursor },
                    { "hx": 1, "hy": 0, "cursor": Qt.SizeBDiagCursor },
                    { "hx": 1, "hy": 0.5, "cursor": Qt.SizeHorCursor },
                    { "hx": 1, "hy": 1, "cursor": Qt.SizeFDiagCursor },
                    { "hx": 0.5, "hy": 1, "cursor": Qt.SizeVerCursor },
                    { "hx": 0, "hy": 1, "cursor": Qt.SizeBDiagCursor },
                    { "hx": 0, "hy": 0.5, "cursor": Qt.SizeHorCursor }
                ]
                delegate: Rectangle {
                    id: handle
                    required property var modelData
                    width: 14
                    height: 14
                    radius: 3
                    color: Theme.accent
                    border.width: 1
                    border.color: "#ffffff"
                    z: 3
                    x: editor.frameX + handle.modelData.hx * editor.frameW - width / 2
                    y: editor.frameY + handle.modelData.hy * editor.frameH - height / 2

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton
                        cursorShape: handle.modelData.cursor
                        preventStealing: true
                        property point startPoint
                        property real startX: 0
                        property real startY: 0
                        property real startW: 0
                        property real startH: 0
                        onPressed: (mouse) => {
                            startPoint = mapToItem(null, mouse.x, mouse.y);
                            startX = editor.cropX;
                            startY = editor.cropY;
                            startW = editor.cropW;
                            startH = editor.cropH;
                        }
                        onPositionChanged: (mouse) => {
                            if (!pressed || editor.shownW <= 0 || editor.shownH <= 0)
                                return;
                            var point = mapToItem(null, mouse.x, mouse.y);
                            var dx = (point.x - startPoint.x) / editor.shownW;
                            var dy = (point.y - startPoint.y) / editor.shownH;
                            var least = 0.03;
                            var hx = handle.modelData.hx;
                            var hy = handle.modelData.hy;
                            if (hx === 0) {
                                var x = Math.max(0, Math.min(startX + startW - least,
                                    startX + dx));
                                editor.cropX = x;
                                editor.cropW = startX + startW - x;
                            } else if (hx === 1) {
                                editor.cropW = Math.max(least, Math.min(1 - startX,
                                    startW + dx));
                            }
                            if (hy === 0) {
                                var y = Math.max(0, Math.min(startY + startH - least,
                                    startY + dy));
                                editor.cropY = y;
                                editor.cropH = startY + startH - y;
                            } else if (hy === 1) {
                                editor.cropH = Math.max(least, Math.min(1 - startY,
                                    startH + dy));
                            }
                        }
                    }
                }
            }
        }
    }

    // The bar of the cut -----------------------------------------------------
    Rectangle {
        id: cropBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: editor.cropMode ? 48 : 0
        visible: height > 0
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
            anchors.rightMargin: Theme.spacingSmall
            spacing: Theme.spacingSmall
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: I18n.t("imageEdit.cropHint")
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                elide: Text.ElideRight
                horizontalAlignment: I18n.alignment
            }

            AppButton {
                icon: "close"
                closeButton: true
                tooltip: I18n.t("common.cancel")
                onClicked: editor.cancelCrop()
            }

            AppButton {
                icon: "check"
                tooltip: I18n.t("imageEdit.applyCrop")
                onClicked: editor.applyCrop()
            }
        }
    }

    // The question -----------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        visible: editor.confirmMode.length > 0
        color: "#000000"
        opacity: 0.5
        z: 40

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onClicked: editor.answerNo()
        }
    }

    Rectangle {
        id: question
        anchors.centerIn: parent
        visible: editor.confirmMode.length > 0
        width: Math.min(editor.width - 40, 480)
        height: questionColumn.implicitHeight + 40
        radius: Theme.radiusLarge
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        z: 41

        // A click on the card does not close the question.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Column {
            id: questionColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: Config.dialogSpacing

            Text {
                width: parent.width
                text: editor.confirmMode === "save"
                    ? I18n.t("imageEdit.confirmSaveTitle")
                    : I18n.t("imageEdit.confirmCloseTitle")
                color: Theme.text
                font.pixelSize: Theme.fontSize + 3
                font.bold: true
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            Text {
                width: parent.width
                text: editor.confirmMode === "save"
                    ? I18n.t("imageEdit.confirmSaveText", PhotoEditor.name)
                    : I18n.t("imageEdit.confirmCloseText")
                color: Theme.textDim
                font.pixelSize: Theme.fontSize
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            Row {
                anchors.right: parent.right
                spacing: Theme.spacingSmall

                Rectangle {
                    width: Math.max(96, cancelText.implicitWidth + 24)
                    height: 34
                    radius: Theme.radiusSmall
                    color: cancelMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        id: cancelText
                        anchors.centerIn: parent
                        text: I18n.t("common.cancel")
                        color: Theme.text
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: cancelMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.answerNo()
                    }
                }

                Rectangle {
                    width: Math.max(96, yesText.implicitWidth + 24)
                    height: 34
                    radius: Theme.radiusSmall
                    color: yesMouse.containsMouse
                        ? Qt.lighter(editor.confirmMode === "save" ? Theme.accent : Theme.danger, 1.1)
                        : (editor.confirmMode === "save" ? Theme.accent : Theme.danger)

                    Text {
                        id: yesText
                        anchors.centerIn: parent
                        text: editor.confirmMode === "save"
                            ? I18n.t("common.save")
                            : I18n.t("imageEdit.discard")
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: yesMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.answerYes()
                    }
                }
            }
        }
    }

    Toast {
        id: toast
    }

    Connections {
        target: PhotoEditor
        function onSaved() {
            toast.show(I18n.t("imageEdit.saved"), false);
        }
        function onSaveFailed(reason) {
            toast.show(I18n.t("imageEdit.saveFailed"), true);
        }
        function onOpenRefused() {
            toast.show(I18n.t("imageEdit.unsavedOpen"), true);
        }
    }
}
