import QtQuick
import Quickshell.Io

pragma Singleton

// The file of sound that is played and the state of the player.
//
// The sound is played by the helper, which runs the decoder of the sound
// through the sound server of the desktop. The place in the sound is kept
// by the player itself, the decoder only says when it is over.
QtObject {
    id: audios

    // The file of sound that is played now.
    property string current: ""
    // The entry of the file, it holds the length of it.
    property var entry: null
    // The name that is shown in the window.
    property string title: ""

    // The length of the sound in seconds.
    property real duration: 0
    // The place in the sound where the player is now.
    property real position: 0
    // The place where the player stood when it was paused.
    property real pausedAt: 0
    property bool playing: false
    property bool muted: false
    // The loudness of the sound, one is the ordinary loudness.
    property real volume: 1
    // The window of the player is open.
    property bool windowOpen: false
    // The message that says that the sound cannot be played.
    property string error: ""

    // The time when the sound began, in milliseconds.
    property real startedAt: 0
    // The place where the sound began.
    property real startOffset: 0
    // The place where the sound shall begin again. The decoder that is
    // running now is ended first, a new one cannot begin before it is gone.
    property real pendingStart: -1
    // The loudness is put into the sound when it begins, so a change waits
    // a moment until the user lets go of the slider.
    property Timer volumeTimer: Timer {
        interval: 250
        repeat: false
        onTriggered: {
            if (audios.playing)
                audios.startAt(audios.position);
        }
    }

    // The decoder of the sound.
    property Process audioProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {}
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => audios.soundError(String(data))
        }
        onExited: (code, status) => audios.soundEnded()
    }

    // The clock of the player, it moves the place in the sound.
    property Timer clock: Timer {
        interval: 250
        repeat: true
        running: audios.playing
        onTriggered: audios.tick()
    }

    // Is the entry a file of sound?
    function isAudio(entry) {
        if (!entry || entry.dir || entry.link)
            return false;
        return entry.cat === "audio";
    }

    // Play a file of sound in the window of the player.
    function open(entry) {
        if (!isAudio(entry))
            return;
        audios.stop();
        audios.current = entry.path;
        audios.entry = entry;
        audios.title = Format.fileName(entry);
        audios.duration = entry.duration > 0 ? entry.duration : 0;
        audios.position = 0;
        audios.pausedAt = 0;
        audios.error = "";
        audios.windowOpen = true;
        audios.playing = true;
        audios.startAt(0);
        // The helper knows the length of a few kinds of sound by itself, the
        // other ones are asked of the program of the desktop.
        if (audios.duration <= 0)
            audios.loadDuration(entry.path);
    }

    // Ask for the length of a file of sound whose length is not known.
    function loadDuration(path) {
        Helper.exec(["audio-info", path], function (res) {
            if (!res || !res.ok)
                return;
            // Another file may be playing now.
            if (path !== audios.current)
                return;
            var length = Number(res.duration);
            if (length > 0)
                audios.duration = length;
        });
    }

    // The sound begins at the given place.
    function startAt(seconds) {
        if (audios.current.length === 0)
            return;
        var at = Math.max(0, Number(seconds));
        if (!isFinite(at))
            return;
        if (audios.duration > 0)
            at = Math.min(at, audios.duration);
        audios.begin(at);
    }

    // Start the decoding of the sound. A decoder that runs does not take a
    // new command, it is ended first and the new one begins when it is gone.
    function begin(at) {
        if (audios.audioProc.running) {
            // The old decoding is ended first, the new one begins when it
            // is gone.
            audios.pendingStart = at;
            audios.audioProc.running = false;
            return;
        }
        audios.pendingStart = -1;
        // A decoding that begins now is not the failed one of before.
        audios.error = "";
        audios.startOffset = at;
        audios.startedAt = Date.now();
        audios.position = at;
        audios.pausedAt = at;
        audios.audioProc.command = [
            Helper.binary, "audio-play", audios.current, at.toFixed(3),
            String(audios.muted ? 0 : audios.volume)
        ];
        audios.audioProc.running = true;
        audios.playing = true;
    }

    // Play or pause the sound.
    function toggle() {
        if (audios.current.length === 0)
            return;
        if (audios.playing)
            audios.pause();
        else
            audios.play();
    }

    function play() {
        if (audios.current.length === 0)
            return;
        var at = audios.pausedAt;
        // A sound that was heard to the end begins again from its first.
        if (audios.duration > 0 && at >= audios.duration - 0.05)
            at = 0;
        audios.startAt(at);
    }

    function pause() {
        if (!audios.playing)
            return;
        // The place where the sound stands is kept.
        audios.pausedAt = audios.position;
        // The player is not playing before the decoder is stopped, the end
        // of the decoder must not be taken for the end of the sound.
        audios.playing = false;
        // The sound that was to begin again is not begun any more.
        audios.pendingStart = -1;
        if (audios.audioProc.running)
            audios.audioProc.running = false;
    }

    // Go to a place in the sound.
    function seekTo(seconds) {
        if (audios.current.length === 0)
            return;
        var at = Math.max(0, Number(seconds));
        if (!isFinite(at))
            return;
        if (audios.duration > 0)
            at = Math.min(at, audios.duration);
        audios.position = at;
        audios.pausedAt = at;
        if (audios.playing)
            audios.startAt(at);
    }

    // The sound on or off.
    function toggleMute() {
        audios.muted = !audios.muted;
        // The sound is begun again with the new loudness, a moment later,
        // so that a change of the loudness and a change of the sound on and
        // off do not cut the sound twice.
        audios.volumeTimer.restart();
    }

    // The loudness of the sound, from zero to a hundred.
    function setVolume(value) {
        var level = Math.max(0, Math.min(1, Number(value) / 100));
        if (!isFinite(level))
            return;
        if (Math.abs(level - audios.volume) < 0.005)
            return;
        audios.volume = level;
        // A sound that was put to silence is heard again when the user
        // asks for a loudness.
        if (level > 0 && audios.muted)
            audios.muted = false;
        audios.volumeTimer.restart();
    }

    // The clock of the player moves the place in the sound.
    function tick() {
        if (!audios.playing)
            return;
        var at = audios.startOffset + (Date.now() - audios.startedAt) / 1000;
        if (audios.duration > 0 && at >= audios.duration) {
            audios.position = audios.duration;
            audios.pausedAt = audios.duration;
            audios.playing = false;
            if (audios.audioProc.running)
                audios.audioProc.running = false;
            return;
        }
        audios.position = at;
    }

    // The sound is over.
    function soundEnded() {
        // A decoder that was ended on purpose is followed by another one.
        if (audios.pendingStart >= 0) {
            const at = audios.pendingStart;
            audios.pendingStart = -1;
            audios.begin(at);
            return;
        }
        if (!audios.playing)
            return;
        audios.playing = false;
        if (audios.duration > 0) {
            audios.position = audios.duration;
            audios.pausedAt = audios.duration;
        }
    }

    // The decoder says that something is wrong.
    function soundError(text) {
        var message = String(text || "").trim();
        if (message.length === 0)
            return;
        audios.error = message.split("\n").pop();
    }

    // Close the player.
    function close() {
        // A pending loudness change must not start a decoder again
        // for a file that is no longer open.
        audios.volumeTimer.stop();
        audios.stop();
        audios.windowOpen = false;
        audios.current = "";
        audios.entry = null;
        audios.title = "";
        audios.duration = 0;
        audios.position = 0;
        audios.pausedAt = 0;
        audios.playing = false;
        audios.error = "";
    }

    // End the sound.
    function stop() {
        audios.volumeTimer.stop();
        audios.pendingStart = -1;
        if (audios.audioProc.running)
            audios.audioProc.running = false;
        audios.playing = false;
    }
}
