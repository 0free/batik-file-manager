import QtQuick
import Quickshell.Io
import "../lib"

pragma Singleton

// The editor of batik.
//
// The file is kept line by line in a model, so that a change of one line
// does not move the view. Every line is coloured with the pieces that the
// helper found in it. The line that is written is shown in a text field of
// its own, the colours of the pieces are kept there.
QtObject {
    id: editor

    // The file that is open.
    property string path: ""
    property string name: ""
    property string language: "txt"
    property bool opened: false
    property bool dirty: false
    property string errorText: ""

    // The lines of the file.
    property ListModel lines: ListModel { }

    // The pieces of every line and the state of the scanner before every
    // line. The number of the version is raised when the pieces change, so
    // that the lines are coloured again.
    property var pieces: []
    property var states: []
    property int pieceVersion: 0

    // The line that is written and the place of the cursor in it.
    property int activeLine: -1
    property int caretColumn: 0
    // The text of the line that is written when the line was taken. The text
    // that the user writes is a step of the undo when the line is left.
    property string activeBefore: ""

    // The number of the version of the lines. It is raised every time the
    // program changes a line, so that the field that shows the line knows
    // that the line has changed and that it must not write the text it had
    // into the line.
    property int textVersion: 0

    // A line of the file was changed by the program itself. The field that
    // shows the line has to read the text again, it does not watch the
    // model.
    signal lineUpdated(int index)

    // The number of the version of the lines. It is raised a moment after
    // the program has changed a line, when the view has settled, so that
    // the field of the line is there to read the text.
    property int lineVersion: 0

    property Timer lineTimer: Timer {
        interval: 60
        onTriggered: editor.lineVersion++;
    }

    // The steps that can be taken back.
    property var undoStack: []
    property var redoStack: []

    // The names of the pieces, in the order that the helper gives them.
    readonly property var pieceNames: [
        "plain", "keyword", "type", "number", "string", "comment", "function",
        "operator", "punctuation", "tag", "attribute", "heading", "emphasis",
        "code", "link", "key", "constant"
    ]

    // The file that is written when the file is saved.
    property FileView file: FileView {
        path: editor.path
        blockLoading: true
        printErrors: true
        onSaved: editor.dirty = false
        onSaveFailed: (error) => {
            editor.errorText = I18n.t("editor.saveFailed");
        }
    }

    // The file in the cache that holds the text while it is made ready.
    property FileView cache: FileView {
        path: Fs.env("HOME") + "/.cache/batik/editor.tmp"
        blockLoading: true
        printErrors: true
        onSaved: editor.formatFile()
    }

    // --------------------------------------------------------------- the file

    // The editor can show this file unless it is one of the kinds that are
    // no text. A file of a kind that is not known gets its chance: a text
    // file without a known ending is read just as well, and a file that
    // cannot be read opens with the program of the desktop.
    function canOpen(entry) {
        if (!entry || entry.dir)
            return false;
        var cat = entry.cat;
        return !(cat === "image" || cat === "video" || cat === "audio"
            || cat === "archive" || cat === "font" || cat === "app"
            || cat === "disk" || cat === "pdf" || cat === "spreadsheet"
            || cat === "presentation" || cat === "ebook");
    }

    // Open a file in the editor.
    function open(entry) {
        if (!entry || entry.dir)
            return;
        // A link that leads nowhere has no text to show.
        if (entry.broken) {
            Fs.error(I18n.t("link.broken", entry.target || entry.path));
            return;
        }
        editor.name = entry.name;
        editor.errorText = "";
        editor.opened = false;
        editor.dirty = false;
        Helper.exec(["text-read", entry.path], function (res) {
            if (!res || !res.ok) {
                // Not a text file after all. It goes to the program of the
                // desktop instead of the editor.
                editor.close();
                Fs.editEntry(entry);
                return;
            }
            // The file that is written is the file the link points to: the
            // editor writes a file in one piece and would replace a link
            // with a plain file.
            editor.path = res.path || entry.path;
            editor.language = res.lang || "txt";
            editor.setContent(res.content || "", res.tokens || [], res.states || []);
            editor.opened = true;
        });
    }

    // Close the file.
    function close() {
        editor.lines.clear();
        editor.pieces = [];
        editor.states = [];
        editor.pieceVersion++;
        editor.textVersion++;
        editor.activeLine = -1;
        editor.caretColumn = 0;
        editor.activeBefore = "";
        editor.undoStack = [];
        editor.redoStack = [];
        editor.opened = false;
        editor.dirty = false;
        editor.path = "";
        editor.name = "";
        editor.errorText = "";
    }

    // Put the text of a file into the model.
    function setContent(content, tokens, states) {
        var list = String(content).split("\n");
        // A file that ends with a newline ends with an empty line, that line
        // is not a line of its own.
        if (list.length > 0 && list[list.length - 1] === "")
            list.pop();
        editor.lines.clear();
        editor.pieces = [];
        editor.states = [];
        for (var i = 0; i < list.length; i++) {
            editor.lines.append({ "text": list[i] });
            editor.pieces.push(tokens[i] ? tokens[i] : []);
            editor.states.push(states[i] ? states[i] : 0);
        }
        editor.pieceVersion++;
        editor.textVersion++;
        editor.activeLine = -1;
        editor.caretColumn = 0;
        editor.activeBefore = "";
        editor.undoStack = [];
        editor.redoStack = [];
    }

    // The whole text of the file.
    function content() {
        var list = [];
        for (var i = 0; i < editor.lines.count; i++)
            list.push(String(editor.lines.get(i).text));
        // A file without a line is empty, it does not hold a line that is
        // empty.
        if (list.length === 0)
            return "";
        return list.join("\n") + "\n";
    }

    // The number of the lines of the file.
    readonly property int lineCount: lines.count

    // Save the file.
    function save() {
        if (!editor.opened || editor.path.length === 0)
            return;
        editor.errorText = "";
        file.setText(editor.content());
    }

    // Make the text ready and let the helper put it in order.
    function format() {
        if (!editor.opened)
            return;
        editor.errorText = "";
        cache.setText(editor.content());
    }

    // The helper has put the text in order.
    function formatFile() {
        Helper.exec(["text-format", cache.path, editor.language], function (res) {
            if (!res || !res.ok) {
                editor.errorText = res && res.error ? res.error : I18n.t("editor.formatFailed");
                return;
            }
            var at = editor.activeLine;
            editor.setContent(res.content || "", res.tokens || [], res.states || []);
            editor.dirty = true;
            editor.activeLine = at < editor.lines.count ? at : editor.lines.count - 1;
        });
    }

    // --------------------------------------------------------------- the colour

    // The colour of a piece of a program.
    function colourOf(cls) {
        var name = editor.pieceNames[cls];
        if (!name || Theme.syntax[name] === undefined)
            return Theme.syntax["plain"];
        return "" + Theme.syntax[name];
    }

    // The text of a line, ready to be shown with colours.
    function richText(index) {
        // The number of the version of the pieces is read here. The pieces
        // of a line are made again when the line is left, and the number is
        // raised then. Without the number the text of the line would keep
        // the colours of the text that was there before.
        var _version = editor.pieceVersion;
        var text = index >= 0 && index < editor.lines.count
            ? String(editor.lines.get(index).text) : "";
        var list = editor.pieces[index] || [];
        if (list.length === 0)
            return editor.keepSpaces(text);
        var out = "";
        var at = 0;
        for (var i = 0; i < list.length; i++) {
            var start = list[i][0];
            var len = list[i][1];
            if (start > at)
                out += editor.keepSpaces(text.substring(at, start));
            out += editor.colourSpan(list[i][2], text.substring(start, start + len));
            at = start + len;
        }
        if (at < text.length)
            out += editor.keepSpaces(text.substring(at));
        return out;
    }

    // A piece of a line with the colour of its kind. The room of the piece
    // is kept as it is, the reader of a text with colours gathers the spaces
    // that stand next to each other.
    function colourSpan(cls, text) {
        return "<span style=\"color:" + editor.colourOf(cls)
            + "; white-space: pre;\">" + editor.escapeText(text) + "</span>";
    }

    // The text that stands between the pieces of a line. It is put in a
    // piece of its own that keeps the spaces, otherwise the room of the
    // indentation of the line would be gathered into one space.
    function keepSpaces(text) {
        return "<span style=\"white-space: pre;\">" + editor.escapeText(text) + "</span>";
    }

    // The text without the marks of the colours.
    function escapeText(text) {
        return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    // ----------------------------------------------------------------- writing

    // Set the text of a line.
    function setLineText(index, text) {
        if (index < 0 || index >= editor.lines.count)
            return;
        if (String(editor.lines.get(index).text) === text)
            return;
        editor.lines.setProperty(index, "text", text);
        editor.dirty = true;
    }

    // Set the text of a line and tell the field that shows it that the text
    // has changed. The text that the user writes comes through
    // setLineText(), the text that the program changes comes through here.
    function changeLineText(index, text) {
        editor.setLineText(index, text);
        // The program has changed the line, the field that shows it must
        // not write the text it had into the line.
        editor.textVersion++;
        editor.lineUpdated(index);
        editor.lineTimer.restart();
    }

    // The text of a line.
    function lineText(index) {
        if (index < 0 || index >= editor.lines.count)
            return "";
        return String(editor.lines.get(index).text);
    }

    // The line that is written takes the keyboard.
    function setActiveLine(index, column) {
        if (index === editor.activeLine) {
            editor.caretColumn = column;
            return;
        }
        editor.commitLine();
        // The place of the cursor is known before the line changes, the
        // line that takes the keyboard needs it.
        editor.caretColumn = column;
        editor.activeLine = index;
        // The text that the line has now is the text it had when it took
        // the keyboard, the text that the user writes is a step of the undo.
        editor.activeBefore = index >= 0 && index < editor.lines.count
            ? String(editor.lines.get(index).text) : "";
    }

    // The cursor is placed in the line.
    function setCaretColumn(column) {
        editor.caretColumn = column;
    }

    // The line is left, its colours are made again.
    function commitLine() {
        if (editor.activeLine < 0)
            return;
        var index = editor.activeLine;
        // The text that the user wrote is a step of the undo.
        var step = editor.stepOfTheLine(index);
        if (step)
            editor.pushUndo(step.at, step.before, step.after);
        editor.refreshPieces(index);
    }

    // The colours of a line are made again.
    function refreshPieces(index) {
        if (index < 0 || index >= editor.lines.count)
            return;
        var text = String(editor.lines.get(index).text);
        var state = editor.states[index] ? editor.states[index] : 0;
        Helper.exec(["text-tokens", editor.language, text, state], function (res) {
            if (!res || !res.ok)
                return;
            // The line may have changed while the helper was working. The
            // answer is then about a text that is not there any more and is
            // thrown away.
            if (index >= editor.lines.count)
                return;
            if (String(editor.lines.get(index).text) !== text)
                return;
            // The helper gives the pieces of the line inside the list of the
            // lines of a file, the line is the first one of them.
            var list = res.tokens && res.tokens.length > 0 ? res.tokens[0] : [];
            editor.pieces[index] = list;
            editor.pieceVersion++;
            // The field that shows the line holds the text with the colours
            // of the pieces, it has to read it again.
            editor.lineUpdated(index);
        });
    }

    // The colours of all the lines are made again.
    function refreshAll() {
        for (var i = 0; i < editor.lines.count; i++)
            editor.refreshPieces(i);
    }

    // ----------------------------------------------------------------- the keys

    // The line is cut in two.
    function splitLine() {
        var index = editor.activeLine;
        if (index < 0 || index >= editor.lines.count)
            return;
        var text = String(editor.lines.get(index).text);
        var column = Math.max(0, Math.min(text.length, editor.caretColumn));
        var before = text.substring(0, column);
        var after = text.substring(column);
        editor.pushUndo(index, [text], [before, after]);
        editor.lines.setProperty(index, "text", before);
        editor.lines.insert(index + 1, { "text": after });
        editor.pieces.splice(index, 1, editor.pieces[index] || [], []);
        editor.states.splice(index, 1, editor.states[index] || 0, 0);
        editor.pieceVersion++;
        editor.textVersion++;
        editor.dirty = true;
        // The cursor goes to the beginning of the new line.
        editor.activeLine = index + 1;
        editor.caretColumn = 0;
    }

    // The line is joined with the line above it.
    function joinLine() {
        var index = editor.activeLine;
        if (index <= 0 || index >= editor.lines.count)
            return;
        var text = String(editor.lines.get(index).text);
        var above = String(editor.lines.get(index - 1).text);
        editor.pushUndo(index - 1, [above, text], [above + text]);
        editor.lines.setProperty(index - 1, "text", above + text);
        editor.lines.remove(index);
        editor.pieces.splice(index - 1, 2, editor.pieces[index - 1] || []);
        editor.states.splice(index - 1, 2, editor.states[index - 1] || 0);
        editor.pieceVersion++;
        editor.textVersion++;
        editor.dirty = true;
        editor.activeLine = index - 1;
        editor.caretColumn = above.length;
    }

    // The line is moved to the right or to the left.
    function indentLine() {
        var index = editor.activeLine;
        if (index < 0 || index >= editor.lines.count)
            return;
        var text = String(editor.lines.get(index).text);
        var room = editor.indentUnit();
        var spaces = 0;
        while (spaces < text.length && text.charAt(spaces) === " ")
            spaces++;
        var next;
        if (spaces >= room) {
            // The line goes to the left.
            next = text.substring(0, spaces - room) + text.substring(spaces);
            editor.caretColumn = Math.max(0, editor.caretColumn - room);
        } else {
            // The line goes to the right.
            next = text.substring(0, spaces) + " ".repeat(room - spaces)
                + text.substring(spaces);
            editor.caretColumn = Math.min(text.length + room, editor.caretColumn + room);
        }
        // The place of the cursor is known before the text changes, the
        // field that shows the line needs it.
        editor.changeLineText(index, next);
        // The colours of the line are made again, the room of the
        // indentation has moved the pieces.
        editor.refreshPieces(index);
        editor.dirty = true;
    }

    // The room of one step of the indentation.
    function indentUnit() {
        return editor.language === "py" ? 4 : 4;
    }

    // The cursor goes to the line above or below.
    function moveCaret(delta, column) {
        var index = editor.activeLine + delta;
        if (index < 0 || index >= editor.lines.count)
            return;
        editor.setActiveLine(index, column > 0 ? column : editor.caretColumn);
    }

    // The number of the letters of the longest line.
    function longestLine() {
        var longest = 0;
        for (var i = 0; i < editor.lines.count; i++) {
            var length = String(editor.lines.get(i).text).length;
            if (length > longest)
                longest = length;
        }
        return longest;
    }

    // ------------------------------------------------------------------ undo

    // A step of the undo is kept.
    function pushUndo(at, before, after) {
        editor.undoStack.push({ "at": at, "before": before, "after": after });
        if (editor.undoStack.length > 80)
            editor.undoStack.shift();
        editor.redoStack = [];
    }

    // The step of the text that the user wrote in the line that is written.
    // The step is empty when the line has the text it had when it took the
    // keyboard.
    function stepOfTheLine(index) {
        if (index < 0 || index >= editor.lines.count)
            return null;
        var text = String(editor.lines.get(index).text);
        if (text === editor.activeBefore)
            return null;
        var step = { "at": index, "before": [editor.activeBefore], "after": [text] };
        editor.activeBefore = text;
        return step;
    }

    // Take a step back.
    function undo() {
        // The text that the user wrote in the line that is written is the
        // first step that is taken back.
        var step = editor.stepOfTheLine(editor.activeLine);
        if (step) {
            editor.redoStack.push(step);
            editor.applyStep(step.at, step.after, step.before);
            return;
        }
        if (editor.undoStack.length === 0)
            return;
        var old = editor.undoStack.pop();
        editor.redoStack.push(old);
        editor.applyStep(old.at, old.after, old.before);
    }

    // Take a step forward.
    function redo() {
        if (editor.redoStack.length === 0)
            return;
        var step = editor.redoStack.pop();
        editor.undoStack.push(step);
        editor.applyStep(step.at, step.before, step.after);
    }

    // The lines of a step are put in place.
    function applyStep(at, remove, texts) {
        if (remove.length === texts.length) {
            // The lines stay where they are, the view does not move them.
            for (var s = 0; s < texts.length; s++)
                editor.lines.setProperty(at + s, "text", texts[s]);
        } else {
            for (var i = 0; i < remove.length; i++)
                editor.lines.remove(at);
            for (var j = 0; j < texts.length; j++)
                editor.lines.insert(at + j, { "text": texts[j] });
        }
        editor.pieces.splice(at, remove.length);
        editor.states.splice(at, remove.length);
        for (var k = 0; k < texts.length; k++) {
            editor.pieces.splice(at + k, 0, []);
            editor.states.splice(at + k, 0, 0);
        }
        editor.pieceVersion++;
        editor.textVersion++;
        editor.dirty = true;
        editor.activeLine = at;
        editor.caretColumn = 0;
        // The text that the line has now is the text it had when it took
        // the keyboard.
        editor.activeBefore = texts.length > 0 ? String(texts[0]) : "";
        // The field that shows the line reads the text again.
        editor.lineUpdated(at);
        editor.lineTimer.restart();
        editor.refreshPieces(at);
        if (texts.length > 1)
            editor.refreshPieces(at + 1);
    }
}
