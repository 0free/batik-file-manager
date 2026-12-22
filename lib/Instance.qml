import QtQuick
import Quickshell
import Quickshell.Io

pragma Singleton

// One Batik at a time. The helper holds a lock for as long as the program
// lives; a second start is told that the place is taken and leaves before a
// window comes up. Two windows would write the same settings after each
// other and could lose the changes of one another.
QtObject {
    id: instance

    // True when this program holds the lock. The window is shown only then.
    property bool held: false

    readonly property string lockPath: {
        var runtime = Quickshell.env("XDG_RUNTIME_DIR");
        if (runtime && runtime.length > 0)
            return runtime + "/batik-instance.lock";
        return Quickshell.cacheDir + "/batik-instance.lock";
    }

    property Process lockProc: Process {
        stdinEnabled: true
        command: [Helper.binary, "instance-lock", instance.lockPath]
        stdout: SplitParser {
            onRead: (line) => instance.accept(line)
        }
        onExited: (exitCode, exitStatus) => {
            // The lock process must live as long as the app. When it
            // ends, the lock is gone: quit now, held or not. Running on
            // unlocked would let a second Batik start and the two
            // would write the same settings after each other.
            Qt.quit();
        }
    }

    // The helper answers at once. When it does not, something is wrong and
    // the app must not stand in the way of the one that may be running.
    property Timer startTimer: Timer {
        interval: 5000
        repeat: false
        running: true
        onTriggered: {
            if (!instance.held)
                Qt.quit();
        }
    }

    function accept(line) {
        var answer = null;
        try {
            answer = JSON.parse(line);
        } catch (e) {
        }
        if (!answer || answer.ok !== true) {
            Qt.quit();
            return;
        }
        if (answer.locked === true) {
            instance.held = true;
            instance.startTimer.stop();
            return;
        }
        if (answer.locked === false) {
            // Another Batik holds the lock.
            Qt.quit();
            return;
        }
        Qt.quit();
    }

    Component.onCompleted: lockProc.running = true
}
