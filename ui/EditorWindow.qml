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

    // Changes that are not saved stand before the reader: save them, throw
    // them away, or stay. The close that follows a save waits for the
    // writing to be done without a complaint.
    property bool confirmClose: false
    property bool closeAfterSave: false

    // The close button, Ctrl+W and the frame all come here. A changed
    // file is not thrown away without asking.
    function requestClose() {
        if (Editor.saving)
            return;
        if (Editor.dirty) {
            confirmClose = true;
            Editor.suppressFocus = true;
            return;
        }
        closeRequested();
    }

    // The window was closed from its frame while the file was changed.
    // The window comes back and this question is asked here.
    function askClose() {
        if (Editor.saving)
            return;
        confirmClose = true;
        Editor.suppressFocus = true;
    }

    function answerCancel() {
        confirmClose = false;
        closeAfterSave = false;
        Editor.suppressFocus = false;
        Editor.focusActiveLine();
    }

    function answerDiscard() {
        confirmClose = false;
        closeAfterSave = false;
        Editor.suppressFocus = false;
        closeRequested();
    }

    function answerSave() {
        confirmClose = false;
        closeAfterSave = true;
        Editor.suppressFocus = false;
        Editor.save();
    }

    // The size of the letters of the program.
    readonly property int fontSize: Config.editorFontSize
    readonly property int lineHeight: Math.round(fontSize * 1.55)
    // The long lines are broken at the edge of the window.
    readonly property bool wrapLines: Config.editorWordWrap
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

    // The text version the matches were read from. After an edit the
    // places are old and must be read again before they are used.
    property int searchTextVersion: -1

    // The places of the search are read again and the first one is shown.
    function refreshSearch() {
        searchTextVersion = Editor.textVersion;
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
        if (matches.length === 0 || Editor.textVersion !== searchTextVersion) {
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
        if (!searchOpen || searchTerm.length === 0)
            return;
        if (Editor.textVersion !== searchTextVersion)
            refreshSearch();
        if (matches.length === 0)
            return;
        var match = matches[Math.max(0, matchIndex)];
        Editor.replaceMatches([match], replaceTerm);
        anchorLine = match.line;
        anchorColumn = match.start + replaceTerm.length;
        refreshSearch();
    }

    // Every place of the search is changed at once.
    function replaceAll() {
        if (!searchOpen || searchTerm.length === 0)
            return;
        if (Editor.textVersion !== searchTextVersion)
            refreshSearch();
        if (matches.length === 0)
            return;
        Editor.replaceMatches(matches, replaceTerm);
        anchorLine = 0;
        anchorColumn = 0;
        refreshSearch();
    }

    // The line that stands under a place of the pointer. The line that is
    // held begins the count, and the pointer may have left it.
    function lineAtRow(index, y) {
        var line = index + Math.floor(y / window.lineHeight);
        return Math.max(0, Math.min(Editor.lines.count - 1, line));
    }

    // The place of the pointer in a line. The width of a letter is needed
    // to know the column; without it the line is taken as a whole.
    function columnAt(index, x) {
        var length = Editor.lineText(index).length;
        if (window.charWidth <= 0)
            return 0;
        var place = Math.round((x - window.numberWidth) / window.charWidth);
        return Math.max(0, Math.min(length, place));
    }

    // The words of a line that the selection covers, or nothing.
    function selectionSpan(index) {
        return Editor.selectionSpan(index);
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
        onActivated: window.requestClose()
    }

    Shortcut {
        sequence: "Escape"
        enabled: window.confirmClose
        context: Qt.WindowShortcut
        onActivated: window.answerCancel()
    }

    Shortcut {
        sequence: "Alt+Z"
        context: Qt.WindowShortcut
        onActivated: Config.editorWordWrap = !Config.editorWordWrap
    }

    // Another file comes into the window: the search of the old text closes.
    Connections {
        target: Editor
        function onOpenedChanged() {
            if (window.searchOpen)
                window.closeSearch();
            window.confirmClose = false;
            window.closeAfterSave = false;
        }
        // The close that was asked for after a save happens once the
        // writing is done; a save that failed (the file is still changed)
        // leaves the editor open with its complaint.
        function onSavingChanged() {
            if (window.closeAfterSave && !Editor.saving && !Editor.dirty) {
                window.closeAfterSave = false;
                window.closeRequested();
            } else if (window.closeAfterSave && !Editor.saving && Editor.dirty) {
                window.closeAfterSave = false;
            }
        }
        function onDirtyChanged() {
            if (window.closeAfterSave && !Editor.saving && !Editor.dirty) {
                window.closeAfterSave = false;
                window.closeRequested();
            }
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
                icon: "wrap"
                tooltip: I18n.t("editor.wrap")
                checked: window.wrapLines
                onClicked: Config.editorWordWrap = !Config.editorWordWrap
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
                closeButton: true
                tooltip: I18n.t("editor.close")
                onClicked: window.requestClose()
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
                    closeButton: true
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
        // The long lines can be read by moving the view to the side, unless
        // they are broken at the edge of the window.
        contentWidth: window.wrapLines ? width
            : Math.max(width, Editor.longestLine() * window.charWidth
                + window.numberWidth + window.gap * 2)
        // The line that is written stays in the view.
        Connections {
            target: Editor
            function onActiveLineChanged() {
                if (Editor.activeLine >= 0 && Editor.activeLine < view.count)
                    view.positionViewAtIndex(Editor.activeLine, ListView.Contain);
            }
        }

        // The view goes back to the left when the lines are broken, so that
        // the beginning of every line is seen.
        Connections {
            target: window
            function onWrapLinesChanged() {
                view.contentX = 0;
            }
        }

        delegate: Item {
            id: row

            required property int index
            required property string text

            width: Math.max(view.width, view.contentWidth)
            height: window.wrapLines
                ? Math.max(window.lineHeight, row.index === Editor.activeLine
                    ? lineEdit.contentHeight : coloured.implicitHeight)
                : window.lineHeight

            // The places where the words that are picked out are drawn. A
            // line that is broken has a place of its own on every part.
            function selectionRects() {
                var span = window.selectionSpan(row.index);
                if (!span)
                    return [];
                if (!window.wrapLines)
                    return [{ "x": span.start * window.charWidth, "y": 0,
                              "width": span.length * window.charWidth,
                              "height": window.lineHeight }];
                var text = Editor.lineText(row.index);
                var start = Math.max(0, Math.min(text.length, span.start));
                var end = Math.max(start, Math.min(text.length, start + span.length));
                if (end <= start)
                    return [];
                var height = Math.max(1, hit.positionToRectangle(0).height);
                var count = Math.max(1, hit.lineCount);
                var rects = [];
                for (var line = 0; line < count; line++) {
                    var middle = (line + 0.5) * height;
                    var rowStart = hit.positionAt(0, middle);
                    var rowEnd = hit.positionAt(hit.width, middle);
                    if (rowEnd <= rowStart)
                        rowEnd = Math.min(text.length, rowStart + 1);
                    var from = Math.max(start, rowStart);
                    var to = Math.min(end, rowEnd);
                    if (to <= from)
                        continue;
                    var left = Math.max(0, hit.positionToRectangle(from).x);
                    var right = to >= rowEnd ? hit.width
                        : Math.min(hit.width, hit.positionToRectangle(to).x);
                    if (right <= left)
                        continue;
                    rects.push({ "x": left, "y": line * height,
                                 "width": right - left, "height": height });
                }
                return rects;
            }

            // The place of the pointer in a line. The field that knows where
            // the line breaks is asked when the line is broken.
            function columnAtPoint(x, y) {
                if (!window.wrapLines)
                    return window.columnAt(row.index, x);
                var length = Editor.lineText(row.index).length;
                var place = hit.positionAt(Math.max(0, x - hit.x),
                    Math.max(0, y));
                return Math.max(0, Math.min(length, place));
            }

            // The line that stands under a place of the pointer. The lines
            // may have a height of their own when they are broken.
            function lineAtPoint(x, y) {
                if (!window.wrapLines)
                    return window.lineAtRow(row.index, y);
                var point = view.contentItem.mapFromItem(row, x, y);
                var line = view.indexAt(point.x, point.y);
                return line >= 0 ? line : row.index;
            }

            // The line that is written is marked.
            Rectangle {
                anchors.fill: parent
                visible: row.index === Editor.activeLine
                color: Theme.dark ? "#1b222c" : "#e7edf6"
            }

            // The words that are picked out are shown behind the letters.
            // A line that is broken has a place of its own on every part.
            Item {
                id: selection

                property var span: window.selectionSpan(row.index)
                property var rects: row.selectionRects()

                visible: span !== null

                Repeater {
                    model: selection.rects

                    delegate: Rectangle {
                        required property var modelData

                        x: window.numberWidth + modelData.x
                        y: modelData.y
                        width: modelData.width
                        height: modelData.height
                        color: Theme.selection
                    }
                }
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
                height: window.wrapLines
                    ? Math.max(window.lineHeight, implicitHeight)
                    : window.lineHeight
                text: Editor.richText(row.index)
                textFormat: Text.RichText
                wrapMode: window.wrapLines ? Text.WrapAtWordBoundaryOrAnywhere
                    : Text.NoWrap
                color: Theme.text
                font.pixelSize: window.fontSize
                font.family: Theme.monoFamily
                visible: row.index !== Editor.activeLine
            }

            // The line as plain text. It knows where the broken line is and
            // where a place of the pointer stands in it.
            TextEdit {
                id: hit
                x: coloured.x
                y: 0
                width: coloured.width
                text: row.text
                textFormat: TextEdit.PlainText
                wrapMode: window.wrapLines ? TextEdit.WrapAtWordBoundaryOrAnywhere
                    : TextEdit.NoWrap
                color: "transparent"
                selectionColor: "transparent"
                font.pixelSize: window.fontSize
                font.family: Theme.monoFamily
                readOnly: true
                selectByMouse: false
                cursorVisible: false
                enabled: false
                visible: window.wrapLines
                opacity: 0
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
                height: window.wrapLines
                    ? Math.max(window.lineHeight, contentHeight)
                    : window.lineHeight
                visible: row.index === Editor.activeLine
                enabled: row.index === Editor.activeLine
                textFormat: TextEdit.RichText
                wrapMode: window.wrapLines ? TextEdit.WrapAtWordBoundaryOrAnywhere
                    : TextEdit.NoWrap
                color: Theme.text
                font.pixelSize: window.fontSize
                font.family: Theme.monoFamily
                selectionColor: Theme.selection
                selectedTextColor: Theme.selectionText
                // The words are picked out by the editor itself, so that a
                // selection can reach over many lines. The field only shows
                // the part that stands in the line that is written.
                selectByMouse: false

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
                    if (row.index !== Editor.activeLine)
                        return;
                    // The words that the reader picked out are the words that
                    // are shown now, the mark of the search waits.
                    if (Editor.hasSelection) {
                        lineEdit.applySelection();
                        return;
                    }
                    if (Editor.markLine !== row.index) {
                        lineEdit.deselect();
                        lineEdit.syncCaret();
                        return;
                    }
                    var from = Math.max(0, Math.min(lineEdit.length, Editor.markFrom));
                    var to = Math.max(0, Math.min(lineEdit.length, Editor.markTo));
                    lineEdit.select(from, to);
                }

                // The place of the writing cursor in the field follows the
                // place that the editor holds. While words are picked out
                // the field keeps its own selection.
                function syncCaret() {
                    if (Editor.hasSelection)
                        return;
                    var place = Math.min(Editor.caretColumn, lineEdit.length);
                    if (lineEdit.cursorPosition !== place)
                        lineEdit.cursorPosition = place;
                }

                // The part of the selection that stands in this line.
                function applySelection() {
                    if (row.index !== Editor.activeLine)
                        return;
                    var span = Editor.selectionSpan(row.index);
                    if (!span) {
                        lineEdit.deselect();
                        lineEdit.syncCaret();
                        return;
                    }
                    lineEdit.select(span.start, span.start + span.length);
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

                // The reader has picked out other words.
                Connections {
                    target: Editor
                    function onSelectionVersionChanged() {
                        lineEdit.applySelection();
                    }

                    // The cursor has gone to another place without picking
                    // out words, as a simple click does.
                    function onCaretColumnChanged() {
                        lineEdit.syncCaret();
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
                    // A field of a line that is not written any more must not
                    // write its old words into the line it shows now.
                    if (row.index !== Editor.activeLine)
                        return;
                    // The program has changed the line since the field was
                    // filled. The program has the newer text, the field must
                    // read it again and not write its own text into the line.
                    if (Editor.textVersion !== lineEdit.shownVersion)
                        return;
                    Editor.setLineText(row.index, lineEdit.getText(0, lineEdit.length));
                }

                onCursorPositionChanged: {
                    // A new text in the field moves the cursor by itself;
                    // that place is not a place of the editor.
                    if (lineEdit.loading)
                        return;
                    // A line that has just lost the keyboard must not write
                    // its old place over the place of the new line.
                    if (row.index === Editor.activeLine)
                        Editor.setCaretColumn(lineEdit.cursorPosition);
                }

                Keys.onPressed: (event) => {
                    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
                    var shift = (event.modifiers & Qt.ShiftModifier) !== 0;
                    var alt = (event.modifiers & Qt.AltModifier) !== 0;
                    var meta = (event.modifiers & Qt.MetaModifier) !== 0;

                    if (event.key === Qt.Key_Z && ctrl) {
                        // The field has an undo of its own, but the steps of
                        // the file are the steps of the editor.
                        if (shift)
                            Editor.redo();
                        else
                            Editor.undo();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Y && ctrl) {
                        Editor.redo();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_A && ctrl) {
                        Editor.selectAll();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_C && ctrl) {
                        // Without a selection the field copies the mark of
                        // the search in its own way.
                        if (Editor.copySelection())
                            event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_X && ctrl) {
                        if (Editor.cutSelection())
                            event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_V && ctrl) {
                        // The text may hold lines of its own, so it is put
                        // in the file by the editor and not by the field.
                        Editor.paste();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Escape && Editor.hasSelection) {
                        Editor.clearSelection();
                        event.accepted = true;
                        return;
                    }
                    if (Editor.hasSelection
                        && (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete)) {
                        Editor.replaceSelection("");
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        if (Editor.hasSelection)
                            Editor.replaceSelection("\n");
                        else
                            Editor.splitLine();
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Tab) {
                        if (Editor.hasSelection)
                            Editor.replaceSelection("    ");
                        else
                            Editor.indentLine();
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_Left) {
                        Editor.extendHorizontally(-1);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_Right) {
                        Editor.extendHorizontally(1);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_Up) {
                        Editor.extendCaret(-1, -1);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_Down) {
                        Editor.extendCaret(1, -1);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_Home) {
                        Editor.extendToLineEdge(true);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_End) {
                        Editor.extendToLineEdge(false);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_PageUp) {
                        var up = Math.max(1, Math.floor(view.height / window.lineHeight) - 1);
                        Editor.extendCaret(-up, -1);
                        event.accepted = true;
                        return;
                    }
                    if (shift && !ctrl && event.key === Qt.Key_PageDown) {
                        var down = Math.max(1, Math.floor(view.height / window.lineHeight) - 1);
                        Editor.extendCaret(down, -1);
                        event.accepted = true;
                        return;
                    }
                    // A simple arrow lets the selection go; the cursor moves
                    // from the end it is near.
                    if (Editor.hasSelection && event.key === Qt.Key_Left) {
                        Editor.collapseSelection(true);
                        event.accepted = true;
                        return;
                    }
                    if (Editor.hasSelection && event.key === Qt.Key_Right) {
                        Editor.collapseSelection(false);
                        event.accepted = true;
                        return;
                    }
                    if (Editor.hasSelection && event.key === Qt.Key_Up) {
                        Editor.clearSelection();
                    }
                    if (Editor.hasSelection && event.key === Qt.Key_Down) {
                        Editor.clearSelection();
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
                    // A letter takes the place of the words that are picked
                    // out. Without a selection the field writes in its own
                    // way, with the colours of the line.
                    if (Editor.hasSelection && event.text.length > 0
                        && !ctrl && !alt && !meta) {
                        Editor.replaceSelection(event.text);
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

            // The pointer puts the cursor in a line and picks out the words
            // between the place it was pressed and the place it is let go.
            MouseArea {
                id: textMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.IBeamCursor
                acceptedButtons: Qt.LeftButton
                preventStealing: true
                property bool draggingSelection: false
                property bool selectionStarted: false
                property int pressLine: 0
                property int pressColumn: 0

                onPressed: (mouse) => {
                    var column = row.columnAtPoint(mouse.x, mouse.y);
                    if (mouse.modifiers & Qt.ShiftModifier) {
                        Editor.extendSelection(row.index, column);
                        selectionStarted = true;
                    } else {
                        Editor.beginSelection(row.index, column);
                        pressLine = row.index;
                        pressColumn = column;
                        selectionStarted = false;
                    }
                    draggingSelection = true;
                    // The field of the search may have had the keys; a click
                    // on the text gives them back to the line.
                    lineEdit.forceActiveFocus();
                }

                onPositionChanged: (mouse) => {
                    if (!pressed || !draggingSelection)
                        return;
                    var line = row.lineAtPoint(mouse.x, mouse.y);
                    var column = 0;
                    var item = view.itemAtIndex(line);
                    if (window.wrapLines && item && item.columnAtPoint) {
                        var point = view.contentItem.mapFromItem(row,
                            mouse.x, mouse.y);
                        var local = item.mapFromItem(view.contentItem,
                            point.x, point.y);
                        column = item.columnAtPoint(local.x, local.y);
                    } else {
                        column = window.columnAt(line, mouse.x);
                    }
                    if (!selectionStarted
                        && (line !== pressLine || column !== pressColumn)) {
                        Editor.startSelection(pressLine, pressColumn);
                        selectionStarted = true;
                    }
                    if (selectionStarted)
                        Editor.extendSelection(line, column);
                }

                onReleased: draggingSelection = false

                onDoubleClicked: (mouse) => {
                    Editor.selectWordAt(row.index,
                        row.columnAtPoint(mouse.x, mouse.y));
                    lineEdit.forceActiveFocus();
                }

                onWheel: (wheel) => {
                    // The wheel still moves the list under the pointer.
                    wheel.accepted = false;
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

    // ------------------------------------------------- close without saving?
    // The changes are not saved: the reader chooses whether to save the
    // file, throw the changes away, or stay. A click away from the card
    // counts as staying.
    Rectangle {
        anchors.fill: parent
        visible: window.confirmClose
        color: Theme.dark ? "#80000000" : "#66ffffff"
        z: 40

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onClicked: window.answerCancel()
        }
    }

    Rectangle {
        anchors.centerIn: parent
        visible: window.confirmClose
        width: Math.min(window.width - 40, 480)
        height: closeColumn.implicitHeight + 40
        radius: Theme.radiusLarge
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        z: 41

        // A click on the card does not count as staying.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Column {
            id: closeColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: Config.dialogSpacing

            Text {
                width: parent.width
                text: I18n.t("imageEdit.confirmCloseTitle")
                color: Theme.text
                font.pixelSize: Theme.fontSize + 3
                font.bold: true
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            Text {
                width: parent.width
                text: I18n.t("imageEdit.confirmCloseText")
                color: Theme.textDim
                font.pixelSize: Theme.fontSize
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            Row {
                anchors.right: parent.right
                spacing: Theme.spacingSmall

                Rectangle {
                    width: Math.max(96, closeCancelText.implicitWidth + 24)
                    height: 34
                    radius: Theme.radiusSmall
                    color: closeCancelMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        id: closeCancelText
                        anchors.centerIn: parent
                        text: I18n.t("common.cancel")
                        color: Theme.text
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: closeCancelMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: window.answerCancel()
                    }
                }

                Rectangle {
                    width: Math.max(96, closeDiscardText.implicitWidth + 24)
                    height: 34
                    radius: Theme.radiusSmall
                    color: closeDiscardMouse.containsMouse ? Theme.danger : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        id: closeDiscardText
                        anchors.centerIn: parent
                        text: I18n.t("imageEdit.discard")
                        color: closeDiscardMouse.containsMouse ? Theme.accentText : Theme.text
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: closeDiscardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: window.answerDiscard()
                    }
                }

                Rectangle {
                    width: Math.max(96, closeSaveText.implicitWidth + 24)
                    height: 34
                    radius: Theme.radiusSmall
                    color: closeSaveMouse.containsMouse ? Qt.lighter(Theme.accent, 1.1) : Theme.accent

                    Text {
                        id: closeSaveText
                        anchors.centerIn: parent
                        text: I18n.t("common.save")
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: closeSaveMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: window.answerSave()
                    }
                }
            }
        }
    }
}
