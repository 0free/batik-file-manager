import QtQuick
import QtQuick.Layouts
import "../lib"

// The window of the editor.
//
// The lines of the file stand in a list, every line is coloured with the
// pieces that the helper found in it. The line that is written is shown in
// a text field of its own, the colours of the pieces are kept there.
Item {
    id: window

    // The editor asks to be closed.
    signal closeRequested()

    // The size of the letters of the program.
    readonly property int fontSize: Config.editorFontSize
    readonly property int lineHeight: Math.round(fontSize * 1.55)
    // The room of the numbers of the lines.
    readonly property int numberWidth: 58
    readonly property int gap: 12

    // The width of one letter of the program.
    readonly property real charWidth: metrics.width

    TextMetrics {
        id: metrics
        font.family: Theme.monoFamily
        font.pixelSize: window.fontSize
        text: "0"
    }

    // ------------------------------------------------------------- the header
    Rectangle {
        id: topBar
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
            spacing: Theme.spacingSmall
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: Editor.name
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            // The file has changes that are not saved.
            Text {
                visible: Editor.dirty
                text: "•"
                color: Theme.accent
                font.pixelSize: Theme.fontSize
                Layout.alignment: Qt.AlignVCenter
            }

            AppButton {
                icon: "undo"
                tooltip: I18n.t("editor.undo")
                onClicked: Editor.undo()
            }

            AppButton {
                icon: "redo"
                tooltip: I18n.t("editor.redo")
                onClicked: Editor.redo()
            }

            AppButton {
                icon: "format"
                tooltip: I18n.t("editor.format")
                onClicked: Editor.format()
            }

            AppButton {
                icon: "save"
                tooltip: I18n.t("editor.save")
                onClicked: Editor.save()
            }

            AppButton {
                icon: "close"
                tooltip: I18n.t("editor.close")
                onClicked: window.closeRequested()
            }
        }
    }

    // --------------------------------------------------------------- the lines
    ListView {
        id: view

        anchors.top: topBar.bottom
        anchors.bottom: status.top
        anchors.left: parent.left
        anchors.right: parent.right
        clip: true
        model: Editor.lines
        boundsBehavior: Flickable.StopAtBounds
        // The long lines can be read by moving the view to the side.
        contentWidth: Math.max(width, Editor.longestLine() * window.charWidth
            + window.numberWidth + window.gap * 2)
        // The line that is written stays in the view.
        Connections {
            target: Editor
            function onActiveLineChanged() {
                if (Editor.activeLine >= 0 && Editor.activeLine < view.count)
                    view.positionViewAtIndex(Editor.activeLine, ListView.Contain);
            }
        }

        delegate: Item {
            id: row

            required property int index
            required property string text

            width: Math.max(view.width, view.contentWidth)
            height: window.lineHeight

            // The line that is written is marked.
            Rectangle {
                anchors.fill: parent
                visible: row.index === Editor.activeLine
                color: Theme.dark ? "#1b222c" : "#e7edf6"
            }

            // The number of the line.
            Text {
                id: number
                x: 0
                width: window.numberWidth - window.gap
                horizontalAlignment: Text.AlignRight
                text: row.index + 1
                color: row.index === Editor.activeLine ? Theme.textDim : Theme.textFaint
                font.pixelSize: window.fontSize - 2
                font.family: Theme.monoFamily
            }

            // The text of the line with the colours of the pieces.
            Text {
                id: coloured
                x: window.numberWidth
                width: Math.max(0, row.width - x)
                height: window.lineHeight
                text: Editor.richText(row.index)
                textFormat: Text.RichText
                wrapMode: Text.NoWrap
                color: Theme.text
                font.pixelSize: window.fontSize
                font.family: Theme.monoFamily
                visible: row.index !== Editor.activeLine
            }

            // The line that is written.
            TextEdit {
                id: lineEdit

                // The text is put in the field, the change of it is not the
                // change of the file.
                property bool loading: false
                // The number of the version of the lines as it was when the
                // field was filled. When the program has changed the line
                // since then, the program has the newer text and the field
                // must not write its own text into the line.
                property int shownVersion: 0

                x: coloured.x
                width: coloured.width
                height: window.lineHeight
                visible: row.index === Editor.activeLine
                enabled: visible
                textFormat: TextEdit.RichText
                wrapMode: TextEdit.NoWrap
                color: Theme.text
                font.pixelSize: window.fontSize
                font.family: Theme.monoFamily
                selectionColor: Theme.selection
                selectedTextColor: Theme.selectionText
                selectByMouse: true

                // The line takes the keyboard and shows the colours of its
                // pieces.
                // The field reads the text of the line again.
                function readText() {
                    if (row.index !== Editor.activeLine)
                        return;
                    lineEdit.shownVersion = Editor.textVersion;
                    lineEdit.loading = true;
                    lineEdit.text = Editor.richText(row.index);
                    lineEdit.loading = false;
                    lineEdit.cursorPosition = Math.min(Editor.caretColumn, lineEdit.length);
                }

                // The line takes the keyboard.
                function takeOver() {
                    if (Editor.activeLine !== row.index)
                        return;
                    lineEdit.readText();
                    lineEdit.forceActiveFocus();
                }

                Component.onCompleted: lineEdit.takeOver()

                Connections {
                    target: Editor
                    function onActiveLineChanged() {
                        lineEdit.takeOver();
                    }
                }

                // The program has changed the text of the line, the field
                // reads it again.
                Connections {
                    target: Editor
                    function onLineUpdated(index) {
                        if (index !== row.index)
                            return;
                        lineEdit.readText();
                    }
                }

                // The program has changed the line and the view has settled,
                // the field reads the text again.
                Connections {
                    target: Editor
                    function onLineVersionChanged() {
                        lineEdit.readText();
                    }
                }

                onTextChanged: {
                    if (lineEdit.loading)
                        return;
                    // The program has changed the line since the field was
                    // filled. The program has the newer text, the field must
                    // read it again and not write its own text into the line.
                    if (Editor.textVersion !== lineEdit.shownVersion)
                        return;
                    Editor.setLineText(row.index, lineEdit.getText(0, lineEdit.length));
                }

                onCursorPositionChanged: Editor.setCaretColumn(lineEdit.cursorPosition)

                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        Editor.splitLine();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Tab) {
                        Editor.indentLine();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Backspace && lineEdit.cursorPosition === 0) {
                        Editor.joinLine();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Up) {
                        Editor.moveCaret(-1, 0);
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Down) {
                        Editor.moveCaret(1, 0);
                        event.accepted = true;
                        return;
                    }
                }
            }

            // The row of the line can be given to another line, the field
            // has to read the text of the line it shows now.
            onIndexChanged: lineEdit.takeOver()

            // The program has changed the text of the line, the field reads
            // it again. When the text is the text of the field, the user
            // has written it and the field is in step with the line.
            onTextChanged: {
                if (row.index !== Editor.activeLine)
                    return;
                if (lineEdit.getText(0, lineEdit.length) === Editor.lineText(row.index))
                    return;
                lineEdit.readText();
            }

            // The click on a line puts the cursor in it.
            MouseArea {
                anchors.fill: parent
                enabled: row.index !== Editor.activeLine
                cursorShape: Qt.IBeamCursor
                onClicked: (mouse) => {
                    // The width of a letter is needed to know the column the
                    // pointer is in. When the font of the program has no
                    // width at all, the line simply is taken as a whole.
                    var column = window.charWidth > 0
                        ? Math.round((mouse.x - window.numberWidth) / window.charWidth)
                        : 0;
                    Editor.setActiveLine(row.index, Math.max(0, column));
                }
            }
        }
    }

    // ---------------------------------------------------------- the state bar
    Rectangle {
        id: status
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 26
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
            spacing: Theme.spacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Text {
                text: Editor.language.toUpperCase()
                color: Theme.textFaint
                font.pixelSize: Config.statusBarFontSize - 1
                font.family: Theme.monoFamily
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                text: (Editor.activeLine + 1) + ":" + (Editor.caretColumn + 1)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                font.family: Theme.monoFamily
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                text: I18n.t("editor.lines", Editor.lines.count)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            Item {
                Layout.fillWidth: true
            }

            Text {
                visible: Editor.errorText.length > 0
                text: Editor.errorText
                color: Theme.danger
                font.pixelSize: Config.statusBarFontSize - 1
                elide: Text.ElideRight
                Layout.maximumWidth: window.width / 2
                Layout.alignment: Qt.AlignVCenter
            }
        }
    }
}
