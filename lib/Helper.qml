import QtQuick
import Quickshell
import Quickshell.Io

pragma Singleton

// Thin bridge to the batik-helper binary. Commands are queued so that a
// listing request is never dropped by a concurrently running one-shot command.
//
// The commands that take their time, the pictures of the files for example,
// get a process of their own. They never hold up the listing of a folder.
QtObject {
    id: helper

    signal failed(string message)

    readonly property string binary: resolveBinary()

    property var queue: []
    property bool busy: false
    property var currentCallback: null
    // The words of the answer are gathered in a list and joined when the
    // answer is there. Joining them again and again would copy the whole
    // text with every word.
    property var _out: []
    property var _err: []
    property int busyElapsed: -1

    property Process proc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._out.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._err.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finish(exitCode)
    }

    // The pictures of the files. They are made one after the other, but they
    // wait in a queue of their own.
    property var pictureQueue: []
    property bool pictureBusy: false
    property var pictureCallback: null
    property var _pictureOut: []
    property var _pictureErr: []

    property Process pictureProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._pictureOut.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._pictureErr.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishPicture(exitCode)
    }

    // Watchdog: a hung helper (or slow-blocking listing) must not deadlock the
    // whole queue. Kill the process after 120s so callbacks still fire.
    property Timer watchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (helper.proc.running)
                helper.proc.running = false;
            helper.finish(-1);
        }
    }

    // The same for the pictures. A picture that takes a long time must not
    // hold up the ones that come after it for ever.
    property Timer pictureWatchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (helper.pictureProc.running)
                helper.pictureProc.running = false;
            helper.finishPicture(-1);
        }
    }

    // The searches that walk a whole tree take their time, a tree of many
    // files needs a good while. They get a queue of their own so that such
    // a search does not hold up the listing of a folder. Only the newest
    // search is wanted, an older one is stopped.
    property var searchQueue: []
    property bool searchBusy: false
    property bool searchStopping: false
    property var searchCallback: null
    property var _searchOut: []
    property var _searchErr: []

    property Process searchProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._searchOut.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._searchErr.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishSearch(exitCode)
    }

    // The icons of the icon theme. The lookup is quick, but it must not
    // wait behind a listing of a folder that takes its time, so it gets a
    // process of its own.
    property var iconQueue: []
    property bool iconBusy: false
    property var iconCallback: null
    property var _iconOut: []
    property var _iconErr: []

    property Process iconProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._iconOut.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._iconErr.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishIcons(exitCode)
    }

    property Timer iconWatchdog: Timer {
        interval: 30000
        repeat: false
        running: false
        onTriggered: {
            if (helper.iconProc.running)
                helper.iconProc.running = false;
            helper.finishIcons(-1);
        }
    }

    property Timer searchWatchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (helper.searchProc.running)
                helper.searchProc.running = false;
        }
    }

    function resolveBinary() {
        var fromEnv = Quickshell.env("BATIK_HELPER");
        if (fromEnv && fromEnv.length > 0)
            return fromEnv;
        var candidates = [];
        try {
            candidates.push(Quickshell.shellPath("bin/batik-helper"));
        } catch (e) {
        }
        try {
            candidates.push(Quickshell.shellPath("helper/target/release/batik-helper"));
        } catch (e) {
        }
        try {
            candidates.push(Quickshell.shellDir + "/bin/batik-helper");
        } catch (e) {
        }
        for (var i = 0; i < candidates.length; i++) {
            if (candidates[i] && candidates[i].length > 0)
                return candidates[i];
        }
        return "batik-helper";
    }

    function exec(args, callback) {
        queue.push({ "args": args, "cb": callback ? callback : null });
        if (!busy)
            pump();
    }

    // A command that takes its time, it does not wait for the other commands.
    function execPicture(args, callback) {
        pictureQueue.push({ "args": args, "cb": callback ? callback : null });
        if (!pictureBusy)
            pumpPicture();
    }

    // The lookup of the icons. It does not wait for the other commands, so
    // that a theme is drawn at once even when a folder is being listed.
    function execIcons(args, callback) {
        iconQueue.push({ "args": args, "cb": callback ? callback : null });
        if (!iconBusy)
            pumpIcons();
    }

    // A search that walks a whole tree. It does not wait for the other
    // commands either, and a search that is not wanted any more is stopped
    // so that the newest one begins at once.
    function execSearch(args, callback) {
        searchQueue.push({ "args": args, "cb": callback ? callback : null });
        if (searchBusy) {
            stopSearchProcess();
            return;
        }
        pumpSearch();
    }

    // All the searches are given up, the one that runs now is stopped too.
    function stopSearch() {
        searchQueue = [];
        if (searchBusy)
            stopSearchProcess();
    }

    // The search that runs now is ended. Its answer is not wanted, so
    // nothing is said about it when it is gone.
    function stopSearchProcess() {
        searchStopping = true;
        if (searchProc.running)
            searchProc.running = false;
        Qt.callLater(function () {
            // The program was already gone and its end was not told, so the
            // queue is set free here.
            if (searchBusy && searchStopping && !searchProc.running)
                finishSearch(-1);
        });
    }

    // The pictures that are wanted no more are dropped, the one that is
    // running is left alone. The ones that are dropped say so, so that the
    // caller does not wait for them.
    function clearPictures() {
        var dropped = pictureQueue;
        pictureQueue = [];
        for (var i = 0; i < dropped.length; i++) {
            var cb = dropped[i].cb;
            if (!cb)
                continue;
            try {
                cb({ "ok": false, "error": "cancelled" });
            } catch (e) {
                console.warn("picture callback threw:", e);
            }
        }
    }

    function pump() {
        if (queue.length === 0) {
            busy = false;
            currentCallback = null;
            watchdog.stop();
            return;
        }
        busy = true;
        var job = queue.shift();
        currentCallback = job.cb;
        _out = [];
        _err = [];
        proc.command = [binary].concat(job.args);
        proc.running = true;
        watchdog.restart();
    }

    function pumpIcons() {
        if (iconQueue.length === 0) {
            iconBusy = false;
            iconCallback = null;
            iconWatchdog.stop();
            return;
        }
        iconBusy = true;
        var job = iconQueue.shift();
        iconCallback = job.cb;
        _iconOut = [];
        _iconErr = [];
        iconProc.command = [binary].concat(job.args);
        iconProc.running = true;
        iconWatchdog.restart();
    }

    function pumpSearch() {
        if (searchQueue.length === 0) {
            searchBusy = false;
            searchCallback = null;
            searchWatchdog.stop();
            return;
        }
        searchBusy = true;
        var job = searchQueue.shift();
        searchCallback = job.cb;
        _searchOut = [];
        _searchErr = [];
        searchProc.command = [binary].concat(job.args);
        searchProc.running = true;
        searchWatchdog.restart();
        Qt.callLater(function () {
            // The program did not begin, there is nothing to wait for.
            if (searchBusy && !searchProc.running)
                finishSearch(-1);
        });
    }

    function pumpPicture() {
        if (pictureQueue.length === 0) {
            pictureBusy = false;
            pictureCallback = null;
            pictureWatchdog.stop();
            return;
        }
        pictureBusy = true;
        var job = pictureQueue.shift();
        pictureCallback = job.cb;
        _pictureOut = [];
        _pictureErr = [];
        pictureProc.command = [binary].concat(job.args);
        pictureProc.running = true;
        pictureWatchdog.restart();
    }

    function finish(exitCode) {
        watchdog.stop();
        var text = _out.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = JSON.parse(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": exitCode === 0 ? "empty helper output" : (_err.join("").trim() || ("helper exited with " + exitCode))
            };
        }
        if (parsed.ok === false && parsed.error)
            failed(parsed.error);
        var cb = currentCallback;
        currentCallback = null;
        try {
            if (cb)
                cb(parsed);
        } catch (e) {
            // A throwing callback must never deadlock the queue.
            console.warn("helper callback threw:", e);
        } finally {
            pump();
        }
    }

    // The lookup of the icons is done.
    function finishIcons(exitCode) {
        iconWatchdog.stop();
        var text = _iconOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = JSON.parse(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": exitCode === 0 ? "empty helper output" : (_iconErr.join("").trim() || ("helper exited with " + exitCode))
            };
        }
        if (parsed.ok === false && parsed.error)
            failed(parsed.error);
        var cb = iconCallback;
        iconCallback = null;
        try {
            if (cb)
                cb(parsed);
        } catch (e) {
            console.warn("helper callback threw:", e);
        } finally {
            pumpIcons();
        }
    }

    // The search is done. A search that was stopped on purpose says
    // nothing, its answer was not wanted.
    function finishSearch(exitCode) {
        searchWatchdog.stop();
        if (!searchBusy)
            return;
        var stopped = searchStopping;
        searchStopping = false;
        var text = _searchOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = JSON.parse(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": exitCode === 0 ? "empty helper output"
                    : (_searchErr.join("").trim() || ("helper exited with " + exitCode))
            };
        }
        var cb = searchCallback;
        searchCallback = null;
        searchBusy = false;
        if (!stopped) {
            if (parsed.ok === false && parsed.error)
                failed(parsed.error);
            try {
                if (cb)
                    cb(parsed);
            } catch (e) {
                console.warn("search callback threw:", e);
            }
        }
        pumpSearch();
    }

    function finishPicture(exitCode) {
        pictureWatchdog.stop();
        var text = _pictureOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = JSON.parse(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": exitCode === 0 ? "empty helper output"
                    : (_pictureErr.join("").trim() || ("helper exited with " + exitCode))
            };
        }
        var cb = pictureCallback;
        pictureCallback = null;
        try {
            if (cb)
                cb(parsed);
        } catch (e) {
            console.warn("helper callback threw:", e);
        } finally {
            pumpPicture();
        }
    }
}
