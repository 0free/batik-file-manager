import QtQuick
import Quickshell
import Quickshell.Io

pragma Singleton

// The video that is played and the state of the player.
//
// The pictures of a video are decoded by the helper and written into a file
// in the cache of the user. The interface reads that file again and again,
// the number in the end of the address makes it read the picture that is
// new. The sound is a second decoder, it plays through the sound server of
// the desktop.
QtObject {
    id: videos

    // The video that is played now.
    property string current: ""
    // The entry of the video, it holds the size and the length of it.
    property var entry: null
    // The name that is shown in the window.
    property string title: ""

    // The length of the video in seconds.
    property real duration: 0
    // The place in the video where the player is now.
    property real position: 0
    // The place where the player stood when it was paused.
    property real pausedAt: 0
    property bool playing: false
    property bool muted: false
    // The video has a sound.
    property bool hasAudio: false
    // The window of the player is open.
    property bool windowOpen: false
    // The message that says that the video cannot be played.
    property string error: ""

    // The message that is shown. The reason of the decoder is kept, but a
    // file that holds no video information at all gets a clear word: it is
    // broken or the download of it was never finished.
    readonly property string errorText: {
        if (error.length === 0)
            return "";
        var text = error.toLowerCase();
        if (text.indexOf("invalid data found") !== -1
                || text.indexOf("moov atom not found") !== -1
                || text.indexOf("could not find codec parameters") !== -1
                || text.indexOf("no video information") !== -1)
            return I18n.t("videos.broken");
        return error;
    }

    // The number in the address of the picture. It grows with every picture,
    // so that the picture is read again.
    property int frameSeq: 0
    // The number of the picture in the run that is going on.
    property int frameNumber: 0
    // The pictures per second the video is decoded with.
    readonly property int fps: 25
    // The place in the video where the decoding began.
    property real startOffset: 0
    // The place where the next decoding begins, -1 when there is none.
    property real pendingStart: -1
    // The place where the next sound begins, -1 when there is none.
    property real pendingSound: -1
    // The decoding is ended by the player itself.
    property bool stopping: false

    // Where the picture of the frame is written. It is in the cache of the
    // user, never in a folder that is browsed.
    readonly property string frameFile: {
        var base = Quickshell.env("XDG_CACHE_HOME");
        if (!base || base.length === 0)
            base = Quickshell.env("HOME") + "/.cache";
        return base + "/batik/video/frame.jpg";
    }

    // The address of the picture of the frame. The number in the end makes
    // the picture be read again, the file holds one picture only.
    readonly property string frameUrl: Format.fileUrl(frameFile) + "?seq=" + frameSeq;

    // The decoder of the pictures.
    property Process frameProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => videos.readLine(data)
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {}
        }
        onExited: (code, status) => videos.frameEnded()
    }

    // The decoder of the sound.
    property Process audioProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {}
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => {}
        }
        onExited: (code, status) => videos.soundEnded()
    }

    // Is the entry a video?
    function isVideo(entry) {
        if (!entry || entry.dir || entry.link)
            return false;
        return entry.cat === "video";
    }

    // Play a video in the window of the player.
    function open(entry) {
        if (!isVideo(entry))
            return;
        videos.stop();
        videos.current = entry.path;
        videos.entry = entry;
        videos.title = Format.fileName(entry);
        videos.duration = entry.duration > 0 ? entry.duration : 0;
        videos.position = 0;
        videos.pausedAt = 0;
        videos.error = "";
        videos.windowOpen = true;
        videos.playing = true;

        // The helper tells how long the video is and whether it has a
        // sound.
        Helper.exec(["video-info", entry.path], function (res) {
            if (videos.current !== entry.path)
                return;
            if (!res || res.ok !== true) {
                videos.error = res && res.error ? res.error : "";
                videos.playing = false;
                return;
            }
            if (res.duration > 0)
                videos.duration = res.duration;
            videos.hasAudio = res.audio === true;
            videos.startAt(0);
        });
    }

    // Close the player.
    function close() {
        videos.stop();
        videos.windowOpen = false;
        videos.playing = false;
        videos.current = "";
        videos.entry = null;
        videos.title = "";
        videos.position = 0;
        videos.pausedAt = 0;
        videos.duration = 0;
        videos.error = "";
    }

    // Play or pause the video.
    function toggle() {
        if (videos.current.length === 0)
            return;
        if (videos.playing)
            videos.pause();
        else
            videos.play();
    }

    function play() {
        if (videos.current.length === 0)
            return;
        videos.startAt(videos.pausedAt);
    }

    function pause() {
        if (!videos.playing)
            return;
        // The place where the video stands is kept.
        videos.pausedAt = videos.position;
        videos.pendingStart = -1;
        videos.stopping = true;
        if (videos.frameProc.running)
            videos.frameProc.running = false;
        if (videos.audioProc.running)
            videos.audioProc.running = false;
        videos.playing = false;
    }

    // Go to a place in the video.
    function seekTo(seconds) {
        if (videos.current.length === 0)
            return;
        var at = Math.max(0, Number(seconds));
        if (videos.duration > 0)
            at = Math.min(at, videos.duration);
        videos.position = at;
        videos.pausedAt = at;
        if (videos.playing)
            videos.startAt(at);
    }

    // The sound on or off.
    function toggleMute() {
        videos.muted = !videos.muted;
        if (videos.muted) {
            if (videos.audioProc.running)
                videos.audioProc.running = false;
        } else if (videos.playing) {
            videos.startSound(videos.position);
        }
    }

    // The decoding begins at the given place.
    function startAt(seconds) {
        if (videos.current.length === 0)
            return;
        var at = Math.max(0, Number(seconds));
        if (videos.frameProc.running) {
            // The old decoding is ended first, the new one begins when it
            // is gone.
            videos.pendingStart = at;
            videos.frameProc.running = false;
            return;
        }
        videos.begin(at);
    }

    // Start the decoding and the sound.
    function begin(at) {
        videos.pendingStart = -1;
        videos.startOffset = at;
        videos.frameProc.command = [
            Helper.binary, "video-frames", videos.current,
            videos.frameFile, at.toFixed(3), String(videos.fps)
        ];
        videos.frameProc.running = true;
        videos.playing = true;
        if (videos.hasAudio && !videos.muted)
            videos.startSound(at);
    }

    // Start the sound of the video.
    function startSound(at) {
        if (videos.audioProc.running) {
            videos.pendingSound = at;
            videos.audioProc.running = false;
            return;
        }
        videos.beginSound(at);
    }

    function beginSound(at) {
        videos.pendingSound = -1;
        videos.audioProc.command = [
            Helper.binary, "video-audio", videos.current, at.toFixed(3)
        ];
        videos.audioProc.running = true;
    }

    // End the decoding and the sound.
    function stop() {
        videos.pendingStart = -1;
        videos.pendingSound = -1;
        videos.stopping = true;
        if (videos.frameProc.running)
            videos.frameProc.running = false;
        if (videos.audioProc.running)
            videos.audioProc.running = false;
    }

    // A line from the decoder of the pictures.
    function readLine(data) {
        var line = String(data).trim();
        if (line.length === 0)
            return;
        if (line.charAt(0) === "f") {
            var number = parseInt(line.substring(1).trim(), 10);
            if (isNaN(number))
                return;
            videos.frameNumber = number;
            videos.frameSeq = videos.frameSeq + 1;
            // The place in the video follows the pictures.
            videos.position = videos.startOffset + (number - 1) / videos.fps;
            return;
        }
        // The last line of the helper is the answer.
        var answer = null;
        try {
            answer = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (answer && answer.ok === false) {
            videos.error = answer.error ? answer.error : "";
            videos.playing = false;
        }
    }

    // The decoding is over.
    function frameEnded() {
        var wasStopping = videos.stopping;
        videos.stopping = false;
        if (videos.pendingStart >= 0) {
            // The next decoding begins now.
            videos.begin(videos.pendingStart);
            return;
        }
        if (wasStopping || videos.current.length === 0)
            return;
        // The video is at its end.
        videos.playing = false;
        if (videos.duration > 0)
            videos.position = videos.duration;
        videos.pausedAt = videos.position;
        videos.stopSound();
    }

    // The sound is over.
    function soundEnded() {
        if (videos.pendingSound >= 0) {
            videos.beginSound(videos.pendingSound);
            return;
        }
    }

    function stopSound() {
        videos.pendingSound = -1;
        if (videos.audioProc.running)
            videos.audioProc.running = false;
    }
}
