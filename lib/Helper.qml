import QtQuick
import Quickshell
import Quickshell.Io

pragma Singleton

// Thin bridge to the batik-helper binary. Commands are queued so that a
// listing request is never dropped by a concurrently running one-shot command.
QtObject {
    id: helper

    signal failed(string message)

    readonly property string binary: resolveBinary()

    property var queue: []
    property bool busy: false
    property var currentCallback: null
    property string _out: ""
    property string _err: ""
    property int busyElapsed: -1

    property Process proc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._out += data;
            }
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {
                helper._err += data;
            }
        }
        onExited: (exitCode, exitStatus) => helper.finish(exitCode)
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
        _out = "";
        _err = "";
        proc.command = [binary].concat(job.args);
        proc.running = true;
        watchdog.restart();
    }

    function finish(exitCode) {
        watchdog.stop();
        var text = _out.trim();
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
                "error": exitCode === 0 ? "empty helper output" : (_err.trim() || ("helper exited with " + exitCode))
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
}
