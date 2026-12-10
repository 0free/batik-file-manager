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

    // The search is open, and whether the words that take the place of the
    // found words are shown as well.
    property bool searchOpen: false
    property bool replaceOpen: false
    property string searchTerm: ""
    property string replaceTerm: ""
    // The places of the search and the place that is shown now.
    property var matches: []
    property int matchIndex: -1
    property string matchState: ""
    // The place from which the search begins when the words are written.
    property int anchorLine: 0
    property int anchorColumn: 0

    TextMetrics {
        id: metrics
        font.family: Theme.monoFamily
        font.pixelSize: window.fontSize
        text: "0"
    }

    // The search opens. The keys go to the field of the search, the line
    // that is written must not take them away.
    function openSearch(withReplace) {
        replaceOpen = withReplace;
        searchOpen = true;
        Editor.suppressFocus = true;
        anchorLine = Math.max(0, Editor.activeLine);
        anchorColumn = Math.max(0, Editor.caretColumn);
        if (findInput.text !== searchTerm)
            findInput.setValue(searchTerm);
        if (replaceInput.text !== replaceTerm)
            replaceInput.setValue(replaceTerm);
        if (searchTerm.length > 0)
            refreshSearch();
        // The field of the words comes first; when the words are already
        // there, the hand goes to the field of their place.
        var toReplace = withReplace && searchTerm.length > 0;
        Qt.callLater(function () {
            if (toReplace)
                replaceInput.focusInput();
            else
                findInput.focusInput();
        });
    }

    // The search closes and the keys go back to the text.
    function closeSearch() {
        if (!searchOpen)
            return;
        searchOpen = false;
        replaceOpen = false;
        matches = [];
        matchIndex = -1;
        matchState = "";
        Editor.clearMark();
        Editor.suppressFocus = false;
        Editor.focusActiveLine();
    }

    // The words of the search were changed. A new search begins at the place
    // where the search was opened, so that the writing of the words does not
    // run away from the reader.
    function setSearchTerm(value) {
        if (value.length > 0 && searchTerm.length === 0) {
            anchorLine = Math.max(0, Editor.activeLine);
            anchorColumn = Math.max(0, Editor.caretColumn);
        }
        searchTerm = value;
        refreshSearch();
    }

    function setReplaceTerm(value) {
        replaceTerm = value;
    }

    // The keys belong to the search only while one of its fields has them.
    function updateSuppressFocus() {
        Editor.suppressFocus = window.searchOpen
            && (findInput.input.activeFocus || replaceInput.input.activeFocus);
    }

    // The place of the search that comes first at or after a place of the
    // text. When there is none, the search begins again at the top.
    function firstMatchAtOrAfter(line, column) {
        for (var i = 0; i < matches.length; i++) {
            var match = matches[i];
            if (match.line > line || (match.line === line && match.start >= column))
                return i;
        }
        return 0;
    }

    function showMatch(index) {
        if (index < 0 || index >= matches.length)
            return;
        matchIndex = index;
        matchState = (index + 1) + " / " + matches.length;
        Editor.revealMatch(matches[index]);
    }

    // The places of the search are read again and the first one is shown.
    function refreshSearch() {
        if (!searchOpen || searchTerm.length === 0) {
            matches = [];
            matchIndex = -1;
            matchState = "";
            Editor.clearMark();
            return;
        }
        matches = Editor.findAll(searchTerm, false);
        if (matches.length === 0) {
            matchIndex = -1;
            matchState = I18n.t("editor.noMatch");
            Editor.clearMark();
            return;
        }
        showMatch(firstMatchAtOrAfter(anchorLine, anchorColumn));
    }

    // The next place of the search, or the one before it. The search begins
    // again at the other end when it reaches the end of the file.
    function stepMatch(direction) {
        if (!searchOpen) {
            openSearch(false);
            if (searchTerm.length === 0)
                return;
            // The search has just shown the first place, the key does not
            // jump over it.
            return;
        }
        if (searchTerm.length === 0)
            return;
        if (matches.length === 0) {
            refreshSearch();
            return;
        }
        var index = matchIndex < 0
            ? firstMatchAtOrAfter(anchorLine, anchorColumn)
            : (matchIndex + direction + matches.length) % matches.length;
        showMatch(index);
    }

    // The words that are shown are put in place, then the next place is
    // shown.
    function replaceCurrent() {
        if (!searchOpen || searchTerm.length === 0 || matches.length === 0)
            return;
        var match = matches[Math.max(0, matchIndex)];
        Editor.replaceMatches([match], replaceTerm);
        anchorLine = match.line;
        anchorColumn = match.start + replaceTerm.length;
        refreshSearch();
    }

    // Every place of the search is changed at once.
    function replaceAll() {
        if (!searchOpen || searchTerm.length === 0 || matches.length === 0)
            return;
        Editor.replaceMatches(matches, replaceTerm);
        anchorLine = 0;
        anchorColumn = 0;
        refreshSearch();
    }

    // The keys of the editor. The line that is written keeps its own keys
    // for undo and redo, where the field would otherwise keep them.
    Shortcut {
        sequence: "Ctrl+S"
        context: Qt.WindowShortcut
        onActivated: Editor.save()
    }

    Shortcut {
        sequence: "Ctrl+F"
        context: Qt.WindowShortcut
        onActivated: window.openSearch(false)
    }

    Shortcut {
        sequence: "Ctrl+H"
        context: Qt.WindowShortcut
        onActivated: window.openSearch(true)
    }

    Shortcut {
        sequence: "F3"
        enabled: Editor.opened
        context: Qt.WindowShortcut
        onActivated: window.stepMatch(1)
    }

    Shortcut {
        sequence: "Shift+F3"
        enabled: Editor.opened
        context: Qt.WindowShortcut
        onActivated: window.stepMatch(-1)
    }

    Shortcut {
        sequence: "Escape"
        enabled: window.searchOpen
        context: Qt.WindowShortcut
        onActivated: window.closeSearch()
    }

    Shortcut {
        sequence: "Ctrl+W"
        context: Qt.WindowShortcut
        onActivated: window.closeRequested()
    }

    // Another file comes into the window: the search of the old text closes.
    Connections {
        target: Editor
        function onOpenedChanged() {
            if (window.searchOpen)
                window.closeSearch();
        }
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
                icon: "search"
                tooltip: I18n.t("editor.find")
                onClicked: window.openSearch(false)
            }

            AppButton {
                icon: "replace"
                tooltip: I18n.t("editor.replace")
                onClicked: window.openSearch(true)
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

    // ------------------------------------------------------------- the search
    Rectangle {
        id: searchBar

        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        visible: window.searchOpen
        height: visible ? searchBody.implicitHeight + Theme.spacingSmall * 2 : 0
        color: Theme.bgAlt
        clip: true

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        Connections {
            target: findInput.input
            function onActiveFocusChanged() { window.updateSuppressFocus() }
        }

        Connections {
            target: replaceInput.input
            function onActiveFocusChanged() { window.updateSuppressFocus() }
        }

        ColumnLayout {
            id: searchBody

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacingSmall
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spacingSmall
                layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

                AppInput {
                    id: findInput

                    Layout.fillWidth: true
                    Layout.preferredWidth: 180
                    placeholder: I18n.t("editor.find")
                    showClear: true
                    onEdited: (value) => window.setSearchTerm(value)
                    onAccepted: window.stepMatch(1)
                }

                Text {
                    visible: window.searchTerm.length > 0
                    text: window.matchState
                    color: window.matches.length === 0 ? Theme.danger : Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    font.family: Theme.monoFamily
                    Layout.alignment: Qt.AlignVCenter
                }

                AppButton {
                    icon: "up"
                    tooltip: I18n.t("editor.findPrevious")
                    enabled: window.matches.length > 0
                    onClicked: window.stepMatch(-1)
                }

                AppButton {
                    icon: "down"
                    tooltip: I18n.t("editor.findNext")
                    enabled: window.matches.length > 0
                    onClicked: window.stepMatch(1)
                }

                AppButton {
                    icon: "close"
                    tooltip: I18n.t("editor.closeFind")
                    onClicked: window.closeSearch()
                }
            }

            RowLayout {
                visible: window.replaceOpen
                Layout.fillWidth: true
                spacing: Theme.spacingSmall
                layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

                AppInput {
                    id: replaceInput

                    Layout.fillWidth: true
                    Layout.preferredWidth: 180
                    placeholder: I18n.t("editor.replace")
                    showClear: true
                    onEdited: (value) => window.setReplaceTerm(value)
                    onAccepted: window.replaceCurrent()
                }

                AppButton {
                    caption: I18n.t("editor.replaceOne")
                    enabled: window.matches.length > 0
                    onClicked: window.replaceCurrent()
                }

                AppButton {
                    caption: I18n.t("editor.replaceAll")
                    enabled: window.matches.length > 0
                    onClicked: window.replaceAll()
                }
            }
        }
    }

    // --------------------------------------------------------------- the lines
    ListView {
        id: view

        anchors.top: searchBar.bottom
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
                    lineEdit.applyMark();
                }

                // The search has marked a place in this line.
                function applyMark() {
                    if (row.index !== Editor.activeLine || Editor.markLine !== row.index)
                        return;
                    var from = Math.max(0, Math.min(lineEdit.length, Editor.markFrom));
                    var to = Math.max(0, Math.min(lineEdit.length, Editor.markTo));
                    lineEdit.select(from, to);
                }

                // The line takes the keyboard.
                function takeOver() {
                    if (Editor.activeLine !== row.index)
                        return;
                    lineEdit.readText();
                    // The field of the search has the keys while it is open.
                    if (!Editor.suppressFocus)
                        lineEdit.forceActiveFocus();
                }

                Component.onCompleted: lineEdit.takeOver()

                Connections {
                    target: Editor
                    function onActiveLineChanged() {
                        lineEdit.takeOver();
                    }
                }

                // The line that is written is asked to take the keys again.
                Connections {
                    target: Editor
                    function onFocusVersionChanged() {
                        if (row.index !== Editor.activeLine)
                            return;
                        lineEdit.readText();
                        lineEdit.forceActiveFocus();
                    }
                }

                // The search has marked a place in this line.
                Connections {
                    target: Editor
                    function onMarkVersionChanged() {
                        lineEdit.applyMark();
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
                    if (event.key === Qt.Key_Z && (event.modifiers & Qt.ControlModifier)) {
                        // The field has an undo of its own, but the steps of
                        // the file are the steps of the editor.
                        if (event.modifiers & Qt.ShiftModifier)
                            Editor.redo();
                        else
                            Editor.undo();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Y && (event.modifiers & Qt.ControlModifier)) {
                        Editor.redo();
                        event.accepted = true;
                        return;
                    }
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
                    // The field of the search may have had the keys; a click
                    // on the text gives them back to the line.
                    lineEdit.forceActiveFocus();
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
