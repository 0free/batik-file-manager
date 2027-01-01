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
    // A short command was refused for want of permission. The answer is
    // held back while the password is asked for (label = the path that
    // was refused); provideSudoPassword() lets it run again as the
    // administrator, cancelSudo() lets the refusal stand.
    signal sudoRequested(string label)
    // The work in the transfer queue says how far it has come, in bytes:
    // {done, total, phase ("copy"/"remove"), current (the file it is on)}.
    signal progressDetail(var detail)
    // The state of the queue of copying, moving, deleting and trashing that
    // the helper works through on its own, apart from this window. It keeps
    // going when the window is closed.
    signal queueStatus(var status)

    readonly property string binary: resolveBinary()

    property var queue: []
    property bool busy: false
    property var currentCallback: null
    // The job standing in the short queue, with its sudo state. A job that
    // is asked for again as the administrator carries its own password,
    // and the refusal that came first, so that a cancel can answer with it.
    property var currentJob: null
    // The sudo password given at the dialog, kept in memory for this run
    // of the app so that a folder opened with sudo stays usable (its
    // stamp and fingerprint keep being asked) without asking again and
    // again. null means it was never asked for.
    property var sudoPassword: null
    property bool sudoAuthFailed: false
    property var sudoPendingJob: null
    // Paths the user refused the password for: not asked again this run.
    property var sudoDeclined: ({})
    // A command that says by itself what went wrong does not let the
    // helper tell it, so that only one word is shown.
    property bool currentQuiet: false
    // The words that are given to the command through its pipe. A long list
    // of files does not fit in a command line.
    property string currentInput: ""
    // The words of the answer are gathered in a list and joined when the
    // answer is there. Joining them again and again would copy the whole
    // text with every word.
    property var _out: []
    property var _err: []
    property int busyElapsed: -1

    property Process proc: Process {
        // The pipe is open only while words are given to the command, so
        // that a command that wants no words does not wait for an end that
        // never comes.
        stdinEnabled: helper.currentInput.length > 0
        onStarted: {
            if (helper.currentInput.length === 0)
                return;
            var text = helper.currentInput;
            // The words are put in first, then the pipe is closed, so that
            // the command knows where the words end.
            helper.proc.write(text);
            helper.currentInput = "";
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                // A command that tells its progress ahead of its answer
                // (delete, trash) is not to have those lines joined into
                // the answer: the answer would no longer be JSON.
                if (data.startsWith("PROGRESS ")) {
                    try {
                        helper.progressDetail(JSON.parse(data.substring(9)));
                    } catch (e) {
                    }
                    return;
                }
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

    // The work that may take a long time: copying, moving, deleting, and
    // packing or unpacking an archive. It gets a process of its own and a
    // queue of its own, so that the file manager can still list folders,
    // open files and answer the mouse while a big file is on its way.
    //
    // The commands in this queue never wait for the listing of a folder,
    // and the listing never waits for them.
    property var transferQueue: []
    property bool transferBusy: false
    property bool transferCanceled: false
    property var transferCallback: null
    // A command that says by itself what went wrong does not let the
    // helper tell it, so that only one word is shown.
    property bool transferQuiet: false
    property string transferInput: ""
    property var _transferOut: []
    property var _transferErr: []

    property Process transferProc: Process {
        stdinEnabled: helper.transferInput.length > 0
        onStarted: {
            if (helper.transferInput.length === 0)
                return;
            var text = helper.transferInput;
            helper.transferProc.write(text);
            helper.transferInput = "";
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                // Lines of the work itself, ahead of its answer: how far
                // the bytes have come. They are not part of the answer.
                if (data.startsWith("PROGRESS ")) {
                    try {
                        helper.progressDetail(JSON.parse(data.substring(9)));
                    } catch (e) {
                    }
                    return;
                }
                helper._transferOut.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._transferErr.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishTransfer(exitCode)
    }

    // A transfer that does not end when it is asked is killed after a short
    // while. The work may take as long as it needs, but a cancel must not
    // leave a process of the helper behind.
    property Timer transferKillWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.transferProc.running)
                helper.transferProc.signal(9);
        }
    }

    // The save dialogs of the XDG desktop portal. A dialog may stay open
    // for as long as the user needs, so it waits in a queue and a process
    // of its own, apart from copying, moving and unpacking.
    property var portalQueue: []
    property bool portalBusy: false
    property var portalCallback: null
    property var _portalOut: []
    property var _portalErr: []

    property Process portalProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._portalOut.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._portalErr.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishPortal(exitCode)
    }

    // The portal backend gives a dialog ten minutes; this waits a little
    // longer before it takes a stuck helper down.
    property Timer portalWatchdog: Timer {
        interval: 660000
        repeat: false
        running: false
        onTriggered: {
            if (!helper.portalProc.running) {
                helper.finishPortal(-1);
                return;
            }
            helper.portalProc.running = false;
            helper.portalKillWatchdog.restart();
        }
    }

    property Timer portalKillWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.portalProc.running)
                helper.portalProc.signal(9);
        }
    }

    // Copying, moving, deleting and trashing are not done by this window but
    // by a helper that works through a queue of its own. The window only
    // looks at how far that work has come, now and then, so that closing
    // the window does not stop it and opening it again shows the work that
    // still goes on.
    property bool queueWatching: false
    property bool _queueStatusAgain: false
    property var _queueStatusOut: []

    property Process queueStatusProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._queueStatusOut.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishQueueStatus(exitCode)
    }

    property Timer queueStatusTimer: Timer {
        interval: 300
        repeat: true
        running: helper.queueWatching
        onTriggered: helper.readQueueStatus()
    }

    function startQueueWatch() {
        queueWatching = true;
        readQueueStatus();
    }

    function stopQueueWatch() {
        queueWatching = false;
        _queueStatusAgain = false;
    }

    function readQueueStatus() {
        if (queueStatusProc.running) {
            // A job may have been added while this reading is on its way.
            // Its answer can still be the idle state from before the job,
            // so remember to read again as soon as it finishes.
            _queueStatusAgain = true;
            return;
        }
        _queueStatusAgain = false;
        _queueStatusOut = [];
        queueStatusProc.command = [binary, "queue-status"];
        queueStatusProc.running = true;
    }

    function finishQueueStatus(exitCode) {
        var again = _queueStatusAgain;
        _queueStatusAgain = false;
        var text = _queueStatusOut.join("").trim();
        _queueStatusOut = [];
        if (text.length > 0) {
            try {
                var status = JSON.parse(text);
                if (status && typeof status === "object")
                    queueStatus(status);
            } catch (e) {
            }
        }
        if (again) {
            // The reading was asked for again while this one was running.
            // Keep watching, even if the stale answer just stopped an
            // idle watch, and take the fresh state now.
            queueWatching = true;
            Qt.callLater(helper.readQueueStatus);
        }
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

    // The counting of a selection. It walks the folders that are picked out,
    // so it can take its time; it waits in a queue of its own.
    property var usageQueue: []
    property bool usageBusy: false
    property bool usageStopping: false
    property var usageCallback: null
    property var _usageOut: []
    property var _usageErr: []

    property Process usageProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._usageOut.push(data);
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._usageErr.push(data);
            }
        }
        onExited: (exitCode, exitStatus) => helper.finishUsage(exitCode)
    }

    // Watchdog: a hung helper (or slow-blocking listing) must not deadlock the
    // whole queue. Kill the process after 120s so callbacks still fire.
    property Timer watchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (!helper.proc.running) {
                // The program never began, nothing will tell about its end.
                helper.finish(-1);
                return;
            }
            // The program is asked to end and says so when it is gone. It
            // must not be taken for gone here: the next command would start
            // while this one was still on its way, and its end would then be
            // read as the end of the next command.
            helper.proc.running = false;
            helper.killWatchdog.restart();
        }
    }

    // A program that does not end when it is asked is killed.
    property Timer killWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.proc.running)
                helper.proc.signal(9);
        }
    }

    // The same for the pictures. A picture that takes a long time must not
    // hold up the ones that come after it for ever.
    property Timer pictureWatchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (!helper.pictureProc.running) {
                helper.finishPicture(-1);
                return;
            }
            helper.pictureProc.running = false;
            helper.pictureKillWatchdog.restart();
        }
    }

    property Timer pictureKillWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.pictureProc.running)
                helper.pictureProc.signal(9);
        }
    }

    // The same for the counting of a selection.
    property Timer usageWatchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (!helper.usageProc.running) {
                helper.finishUsage(-1);
                return;
            }
            helper.usageProc.running = false;
            helper.usageKillWatchdog.restart();
        }
    }

    property Timer usageKillWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.usageProc.running)
                helper.usageProc.signal(9);
        }
    }

    // The searches that walk a whole tree take their time, a tree of many
    // files needs a good while. They get a queue of their own so that such
    // a search does not hold up the listing of a folder. Only the newest
    // search is wanted, an older one is stopped.
    property var searchQueue: []
    property bool searchBusy: false
    property bool searchStopping: false
    property bool searchQuiet: false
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
            if (!helper.iconProc.running) {
                helper.finishIcons(-1);
                return;
            }
            helper.iconProc.running = false;
            helper.iconKillWatchdog.restart();
        }
    }

    property Timer iconKillWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.iconProc.running)
                helper.iconProc.signal(9);
        }
    }

    property Timer searchWatchdog: Timer {
        interval: 120000
        repeat: false
        running: false
        onTriggered: {
            if (!helper.searchProc.running) {
                // The program never began, nothing will tell about its end.
                helper.finishSearch(-1);
                return;
            }
            helper.searchProc.running = false;
            helper.searchKillWatchdog.restart();
        }
    }

    // A search that does not end when it is asked is killed, so that one
    // stuck search cannot hold up every search after it.
    property Timer searchKillWatchdog: Timer {
        interval: 2000
        repeat: false
        running: false
        onTriggered: {
            if (helper.searchProc.running)
                helper.searchProc.signal(9);
        }
    }

    // A file view that only has to say whether a path is there. It
    // loads the small helper binary to answer, once, at startup.
    property FileView binaryProbe: FileView {
        blockLoading: true
        printErrors: false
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
            if (!candidates[i] || candidates[i].length === 0)
                continue;
            // Only a candidate that is really there may win, or the
            // fallback below it could never be reached.
            binaryProbe.path = candidates[i];
            if (binaryProbe.loaded)
                return candidates[i];
        }
        return "batik-helper";
    }

    // The text of a failure of the helper. A command that never started
    // says plainly that the program is not there, and where it was looked
    // for, instead of a number of an exit that never happened.
    function failureText(exitCode, errText) {
        var err = String(errText || "").trim();
        if (err.length > 0)
            return err;
        if (exitCode === 0)
            return "empty helper output";
        if (exitCode === -1)
            return "the helper could not be started: " + binary;
        return "helper exited with " + exitCode;
    }

    // A command of the helper. When it is quiet, the helper does not tell
    // what went wrong by itself, the caller says it in his own words.
    //
    // The watchdog ends a command that hangs. A command that has no time it
    // must be done in gives 0 as its time: copying a big file to a slow disk
    // can take as long as it takes, and stopping it would only lose the work.
    function exec(args, callback, quiet, input, timeLimit) {
        queue.push({
            "args": args,
            "cb": callback ? callback : null,
            "quiet": quiet === true,
            "input": input === undefined || input === null ? "" : String(input),
            "timeLimit": typeof timeLimit === "number" ? timeLimit : 120000,
            "sudo": false,
            "sudoPassword": "",
            "firstError": "",
            "sudoLabel": "",
            "sudoKey": ""
        });
        if (!busy)
            pump();
    }

    // Stop the work that is on its way and the work that waits behind it.
    // Every command still gets its answer, so that the caller that counts
    // the files can finish its own count instead of waiting for ever.
    function cancelTransfers() {
        if (!transferBusy && transferQueue.length === 0)
            return;
        transferCanceled = true;
        var pending = transferQueue;
        transferQueue = [];
        for (var i = 0; i < pending.length; i++) {
            var job = pending[i];
            if (job.cb) {
                try {
                    job.cb({ "ok": false, "error": "the work was canceled", "canceled": true });
                } catch (e) {
                    console.warn("canceled transfer callback threw:", e);
                }
            }
        }
        if (transferProc.running) {
            transferProc.running = false;
            transferKillWatchdog.restart();
        } else {
            finishTransfer(-1);
        }
    }

    // A command that may take as long as the work needs: a copy, a move, a
    // deletion, or packing and unpacking a large archive. It runs beside
    // the commands of the file manager, in a process of its own, so that
    // the window does not stand still while a big file is on its way.
    function execLong(args, callback, quiet, input) {
        transferQueue.push({
            "args": args,
            "cb": callback ? callback : null,
            "quiet": quiet === true,
            "input": input === undefined || input === null ? "" : String(input)
        });
        if (!transferBusy)
            pumpTransfer();
    }

    // A save dialog of the XDG desktop portal, in a queue of its own so
    // that a dialog waiting for the user does not hold up the file manager.
    function execPortal(args, callback) {
        portalQueue.push({
            "args": args,
            "cb": callback ? callback : null
        });
        if (!portalBusy)
            pumpPortal();
    }

    // A command that takes its time, it does not wait for the other commands.
    function execPicture(args, callback) {
        pictureQueue.push({ "args": args, "cb": callback ? callback : null });
        if (!pictureBusy)
            pumpPicture();
    }

    // The counting of a selection. It does not wait for the other commands,
    // and a counting that is not wanted any more is stopped, so that the
    // newest one begins at once.
    function execUsage(args, callback) {
        usageQueue = [{ "args": args, "cb": callback ? callback : null }];
        if (usageBusy) {
            stopUsageProcess();
            return;
        }
        pumpUsage();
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
    function execSearch(args, callback, quiet) {
        // Only the newest search is wanted. The ones that still wait are
        // given up, otherwise a longer search would walk the tree after the
        // one that replaced it and hold up the answer that counts.
        searchQueue = [{
            "args": args,
            "cb": callback ? callback : null,
            "quiet": quiet === true
        }];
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

    // The counting that runs now is ended, for the same reason as the
    // search: its answer is not wanted any more.
    function stopUsageProcess() {
        usageStopping = true;
        if (usageProc.running)
            usageProc.running = false;
        Qt.callLater(function () {
            if (usageBusy && usageStopping && !usageProc.running)
                finishUsage(-1);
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

    // Whether a refused command may be run again as the administrator.
    // Only the short commands that touch paths: the work of the transfer
    // queue and the long work (packing, unpacking) never waits for a
    // password here.
    function sudoEligible(args) {
        if (!args || args.length === 0)
            return false;
        var kinds = ["list", "list-recursive", "stat", "fingerprint", "stamp",
            "text-read", "text-write", "disk", "usage", "mkdir", "newfile", "rename",
            "open", "edit", "delete", "trash",
            "disks", "disk-gpt", "disk-add", "disk-delete", "disk-format"];
        return kinds.indexOf(String(args[0])) >= 0;
    }

    function permissionDenied(res) {
        if (!res || res.ok !== false || res.sudoAuth === true || res.canceled === true)
            return false;
        var err = String(res.error || "").toLowerCase();
        return err.indexOf("permission denied") !== -1
            || err.indexOf("operation not permitted") !== -1
            || err.indexOf("not permitted") !== -1
            || err.indexOf("run this program as root") !== -1
            || err.indexOf("run as root") !== -1
            || err.indexOf("root privileges") !== -1
            || err.indexOf("requires root") !== -1
            || err.indexOf("need to be root") !== -1
            || err.indexOf("only root") !== -1
            || err.indexOf("error is 13") !== -1
            || err.indexOf("access denied") !== -1;
    }

    // The password was typed (or let go with an empty field, for a sudo
    // whose timestamp is still valid): the held command runs again as
    // the administrator, ahead of everything else.
    function provideSudoPassword(password) {
        if (!sudoPendingJob)
            return;
        var job = sudoPendingJob;
        sudoPendingJob = null;
        sudoAuthFailed = false;
        sudoPassword = String(password || "");
        job.sudo = true;
        job.sudoPassword = sudoPassword;
        queue.unshift(job);
        pump();
    }

    // The password was refused: the held command answers with the refusal
    // it first got, and this path is not asked about again in this run.
    // The refusal is pushed through the same answer the caller expected,
    // so its own words are still said.
    function cancelSudo() {
        if (!sudoPendingJob)
            return;
        var job = sudoPendingJob;
        sudoPendingJob = null;
        sudoAuthFailed = false;
        if (job.sudoKey) {
            var declined = {};
            for (var k in sudoDeclined)
                declined[k] = sudoDeclined[k];
            declined[job.sudoKey] = true;
            sudoDeclined = declined;
        }
        var res = { "ok": false, "error": job.firstError || "permission denied" };
        if (!job.quiet)
            failed(res.error);
        try {
            if (job.cb)
                job.cb(res);
        } catch (e) {
            console.warn("helper callback threw:", e);
        }
        pump();
    }

    function pump() {
        // While a password is being typed the queue stands still, so
        // that the held command is the next one to run.
        if (sudoPendingJob) {
            busy = false;
            return;
        }
        // A command is already running: starting another one would
        // overwrite its command and lose the job in hand. This can be
        // reached when a callback (or a dialog shown from one) pumps
        // the queue re-entrantly; finish() clears busy before pumping.
        if (busy)
            return;
        if (queue.length === 0) {
            busy = false;
            currentCallback = null;
            currentJob = null;
            currentQuiet = false;
            currentInput = "";
            watchdog.stop();
            killWatchdog.stop();
            return;
        }
        busy = true;
        var job = queue.shift();
        currentJob = job;
        currentCallback = job.cb;
        currentQuiet = job.quiet === true;
        // A command run as the administrator gets its password as the
        // first line of its input, which the helper feeds to sudo; the
        // password itself never stands in the command line.
        currentInput = job.input ? job.input : "";
        if (job.sudo) {
            currentInput = (job.sudoPassword || "") + "\n" + currentInput;
            proc.command = [binary, "sudo-run"].concat(job.args);
        } else {
            proc.command = [binary].concat(job.args);
        }
        _out = [];
        _err = [];
        proc.running = true;
        if (job.timeLimit > 0) {
            watchdog.interval = job.timeLimit;
            watchdog.restart();
        } else {
            watchdog.stop();
        }
        Qt.callLater(function () {
            // The program did not begin, there is nothing to wait for.
            if (busy && !proc.running)
                finish(-1);
        });
    }

    function pumpTransfer() {
        if (transferQueue.length === 0) {
            transferBusy = false;
            transferCallback = null;
            transferQuiet = false;
            transferInput = "";
            return;
        }
        transferBusy = true;
        var job = transferQueue.shift();
        transferCallback = job.cb;
        transferQuiet = job.quiet === true;
        transferInput = job.input ? job.input : "";
        _transferOut = [];
        _transferErr = [];
        transferProc.command = [binary].concat(job.args);
        transferProc.running = true;
        Qt.callLater(function () {
            // The program did not begin, there is nothing to wait for.
            if (transferBusy && !transferProc.running)
                finishTransfer(-1);
        });
    }

    function pumpPortal() {
        if (portalQueue.length === 0) {
            portalBusy = false;
            portalCallback = null;
            portalWatchdog.stop();
            portalKillWatchdog.stop();
            return;
        }
        portalBusy = true;
        var job = portalQueue.shift();
        portalCallback = job.cb;
        _portalOut = [];
        _portalErr = [];
        portalProc.command = [binary].concat(job.args);
        portalProc.running = true;
        portalWatchdog.restart();
        Qt.callLater(function () {
            // The program did not begin, there is nothing to wait for.
            if (portalBusy && !portalProc.running)
                finishPortal(-1);
        });
    }

    function pumpIcons() {
        if (iconQueue.length === 0) {
            iconBusy = false;
            iconCallback = null;
            iconWatchdog.stop();
            iconKillWatchdog.stop();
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
        Qt.callLater(function () {
            if (iconBusy && !iconProc.running)
                finishIcons(-1);
        });
    }

    function pumpSearch() {
        if (searchBusy)
            return;
        if (searchQueue.length === 0) {
            searchCallback = null;
            searchQuiet = false;
            searchWatchdog.stop();
            return;
        }
        searchBusy = true;
        // A stop asked for during the previous callback must not make
        // this new search look stopped.
        searchStopping = false;
        var job = searchQueue.shift();
        searchQuiet = job.quiet === true;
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
            pictureKillWatchdog.stop();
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
        Qt.callLater(function () {
            if (pictureBusy && !pictureProc.running)
                finishPicture(-1);
        });
    }

    function pumpUsage() {
        if (usageBusy)
            return;
        if (usageQueue.length === 0) {
            usageCallback = null;
            usageWatchdog.stop();
            usageKillWatchdog.stop();
            return;
        }
        usageBusy = true;
        usageStopping = false;
        var job = usageQueue.shift();
        usageCallback = job.cb;
        _usageOut = [];
        _usageErr = [];
        usageProc.command = [binary].concat(job.args);
        usageProc.running = true;
        usageWatchdog.restart();
        Qt.callLater(function () {
            if (usageBusy && !usageProc.running)
                finishUsage(-1);
        });
    }

    // A helper answer must be an object. "null", a list or a single value
    // is not an answer that can be read, and taking it for one would stop
    // the queue before it is pumped.
    function answerObject(text) {
        try {
            var value = JSON.parse(text);
            if (value && typeof value === "object" && !Array.isArray(value))
                return value;
        } catch (e) {
        }
        return { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
    }

    function finish(exitCode) {
        watchdog.stop();
        killWatchdog.stop();
        currentInput = "";
        if (!busy)
            return;
        var text = _out.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _err.join(""))
            };
        }
        // A refusal for want of permission holds the command back: it
        // is run again as the administrator once the password is typed,
        // and its caller sees none of this refusal.
        var job = currentJob;
        if (job && job.sudo && parsed.ok === false && parsed.sudoAuth === true) {
            sudoPassword = null;
            job.sudo = false;
            job.sudoPassword = "";
            sudoPendingJob = job;
            sudoAuthFailed = true;
            currentCallback = null;
            currentJob = null;
            // Free before asking: the answer handler may re-enter
            // (cancelSudo) and pump the next job itself.
            busy = false;
            sudoRequested(job.sudoLabel || "");
            pump();
            return;
        }
        if (job && !job.sudo && permissionDenied(parsed) && sudoEligible(job.args)) {
            var label = job.args.length > 1 ? String(job.args[1]) : "";
            if (!label || !sudoDeclined[label]) {
                job.firstError = parsed.error;
                job.sudoLabel = label;
                job.sudoKey = label;
                currentCallback = null;
                currentJob = null;
                busy = false;
                if (sudoPassword !== null) {
                    job.sudo = true;
                    job.sudoPassword = sudoPassword;
                    queue.unshift(job);
                } else {
                    sudoPendingJob = job;
                    sudoAuthFailed = false;
                    sudoRequested(label);
                }
                pump();
                return;
            }
        }
        if (parsed.ok === false && parsed.error && !currentQuiet)
            failed(parsed.error);
        var cb = currentCallback;
        currentCallback = null;
        currentJob = null;
        try {
            if (cb)
                cb(parsed);
        } catch (e) {
            // A throwing callback must never deadlock the queue.
            console.warn("helper callback threw:", e);
        } finally {
            busy = false;
            pump();
        }
    }

    // The copy, move, deletion or archive work is done.
    function finishTransfer(exitCode) {
        transferKillWatchdog.stop();
        transferInput = "";
        if (!transferBusy)
            return;
        var canceled = transferCanceled;
        transferCanceled = false;
        var text = _transferOut.join("").trim();
        var parsed = null;
        if (canceled) {
            parsed = { "ok": false, "error": "the work was canceled", "canceled": true };
        } else if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _transferErr.join(""))
            };
        }
        if (parsed.ok === false && parsed.error && !transferQuiet)
            failed(parsed.error);
        var cb = transferCallback;
        transferCallback = null;
        try {
            if (cb)
                cb(parsed);
        } catch (e) {
            // A throwing callback must never stop the work that follows.
            console.warn("helper transfer callback threw:", e);
        } finally {
            pumpTransfer();
        }
    }

    // The portal dialog is done. The answer is handed to the caller, which
    // says what went wrong when it was not a cancel.
    function finishPortal(exitCode) {
        portalWatchdog.stop();
        portalKillWatchdog.stop();
        if (!portalBusy)
            return;
        var text = _portalOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _portalErr.join(""))
            };
        }
        var cb = portalCallback;
        portalCallback = null;
        try {
            if (cb)
                cb(parsed);
        } catch (e) {
            console.warn("helper portal callback threw:", e);
        } finally {
            portalBusy = false;
            pumpPortal();
        }
    }

    // The lookup of the icons is done.
    function finishIcons(exitCode) {
        iconWatchdog.stop();
        iconKillWatchdog.stop();
        if (!iconBusy)
            return;
        var text = _iconOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _iconErr.join(""))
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
        searchKillWatchdog.stop();
        if (!searchBusy)
            return;
        var stopped = searchStopping;
        searchStopping = false;
        var text = _searchOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _searchErr.join(""))
            };
        }
        var cb = searchCallback;
        searchCallback = null;
        // searchBusy stays true while the callback runs, so a search
        // started from inside it queues up instead of being started
        // here and then clobbered by the pump below.
        try {
            if (!stopped) {
                if (parsed.ok === false && parsed.error && !searchQuiet)
                    failed(parsed.error);
                if (cb)
                    cb(parsed);
            }
        } catch (e) {
            console.warn("search callback threw:", e);
        } finally {
            searchBusy = false;
            searchQuiet = false;
            pumpSearch();
        }
    }

    function finishPicture(exitCode) {
        pictureWatchdog.stop();
        pictureKillWatchdog.stop();
        if (!pictureBusy)
            return;
        var text = _pictureOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _pictureErr.join(""))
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

    // The counting of a selection is done. A counting that was stopped on
    // purpose says nothing, its answer was not wanted.
    function finishUsage(exitCode) {
        usageWatchdog.stop();
        usageKillWatchdog.stop();
        if (!usageBusy)
            return;
        var stopped = usageStopping;
        usageStopping = false;
        var text = _usageOut.join("").trim();
        var parsed = null;
        if (text.length > 0) {
            try {
                parsed = answerObject(text);
            } catch (e) {
                parsed = { "ok": false, "error": "malformed helper output: " + text.slice(0, 200) };
            }
        } else {
            parsed = {
                "ok": false,
                "error": failureText(exitCode, _usageErr.join(""))
            };
        }
        var cb = usageCallback;
        usageCallback = null;
        try {
            if (!stopped) {
                if (parsed.ok === false && parsed.error)
                    failed(parsed.error);
                if (cb)
                    cb(parsed);
            }
        } catch (e) {
            console.warn("usage callback threw:", e);
        } finally {
            usageBusy = false;
            pumpUsage();
        }
    }
}
