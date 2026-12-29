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

    // The size of the video is known now, the window of the player may
    // take it.
    signal videoSizeChanged()
    // The window of the player shall take the size of the video.
    signal windowFitRequested()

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
    // The size of the video is known, the window of the player may take
    // it. The window waits for this, so that it comes up in the right
    // size.
    property bool ready: false
    // The message that says that the video cannot be played.
    property string error: ""

    // The turn of the video, in degrees. The pictures are turned by the
    // decoder, so that they stand the right way up.
    property int rotation: 0
    // The way the frame of the video is shown: "actual" (a pixel of the
    // video is a pixel of the screen), "double" (two pixels of the screen
    // for a pixel of the video), "fit" (the whole frame is seen inside the
    // window) and "full" (the window takes the whole screen).
    // A video is shown the way the last one was shown.
    property string frameMode: "actual"
    // The way the frame was shown before the whole screen was taken.
    property string frameModeBeforeFull: "actual"
    // How much bigger the frame of the video is shown: twice as big or as
    // it is.
    readonly property real frameScale: frameMode === "double" ? 2 : 1
    // The size of the video in pixels, as it stands after the turn. A
    // picture of it is a pixel is a pixel.
    property int videoWidth: 0
    property int videoHeight: 0
    // The video is in the high dynamic range.
    property bool hdrVideo: false
    // The colours of a high dynamic range video are brought down to the
    // ordinary range.
    property bool toneMap: true
    // The window of the player is in the full screen.
    property bool fullScreen: false
    // The decoding is ended as soon as it gives its first picture, so that
    // a paused video stays paused when it is turned.
    property bool pauseWhenReady: false

    // The size of the pictures that are decoded. Zero means that the video
    // keeps its own size.
    readonly property int decodeWidth: frameMode === "fit" ? 1280 : 0
    readonly property int decodeHeight: frameMode === "fit" ? 720 : 0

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

    // The tool that reads the videos: -1 not asked yet, 0 broken, 1 fine.
    // When it is broken the player offers a private copy of it.
    property int ffmpegState: -1
    property string ffmpegError: ""
    property bool askingDownload: false
    property bool downloading: false
    property var pendingOpen: null
    // The opening that is waited for now. A late answer of an older opening
    // must not show a video that the user has left in the meantime.
    property int openToken: 0
    property string downloadTarball: Fs.env("HOME") + "/.cache/batik/ffmpeg.tar.xz"
    property string _downloadOut: ""
    property string _downloadErr: ""

    // The download runs in a process of its own: it takes minutes and must
    // not hold up the other commands of the helper.
    property Process downloadProc: Process {
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => videos._downloadOut += data;
        }
        stderr: SplitParser {
            splitMarker: "\n"
            onRead: (data) => videos._downloadErr += data;
        }
        onExited: (exitCode, exitStatus) => videos.downloadEnded(exitCode)
    }
    // The time when the last picture came, in milliseconds.
    property real lastFrameTime: 0
    // The number of the times that the decoding did not go on and had to be
    // begun again.
    property int stalls: 0

    // The pictures are watched. A decoder that gives up or that hangs must
    // not leave the video without a picture.
    property Timer watchdog: Timer {
        interval: 1000
        repeat: true
        running: true
        onTriggered: videos.checkFrames()
    }

    // The window of the player waits for the size of the video. When the
    // helper is slow, the window comes up anyway.
    property Timer readyTimer: Timer {
        interval: 3000
        repeat: false
        onTriggered: {
            if (!videos.ready)
                videos.ready = true;
        }
    }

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
            onRead: (data) => videos.frameError(String(data))
        }
        onExited: (code, status) => videos.frameExited(code, status)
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

    // Videos that were dropped into the player. They form their own list in
    // the order in which they were dropped.
    property var droppedVideos: []
    property bool showingDropped: false

    // All the videos of the folder that is shown, or the dropped videos.
    readonly property var list: {
        if (showingDropped)
            return droppedVideos;
        var out = [];
        var entries = Fs.visible;
        for (var i = 0; i < entries.length; i++) {
            if (isVideo(entries[i]))
                out.push(entries[i]);
        }
        return out;
    }

    // The place of the video that is played in the list of the videos.
    readonly property int index: {
        if (current.length === 0)
            return -1;
        for (var i = 0; i < list.length; i++) {
            if (list[i].path === current)
                return i;
        }
        return -1;
    }

    // Play the next video. At the end the list begins again.
    function next() {
        if (videos.list.length === 0)
            return;
        // The video that is played is not in the list any more, the first
        // video of the list comes next.
        var at = videos.index < 0 ? 0 : (videos.index + 1) % videos.list.length;
        videos.openEntry(videos.list[at], videos.showingDropped);
    }

    // Play the video before. At the beginning the list ends.
    function previous() {
        if (videos.list.length === 0)
            return;
        // The video that is played is not in the list any more, the last
        // video of the list comes before it.
        var at = videos.index < 0 ? videos.list.length - 1
            : (videos.index - 1 + videos.list.length) % videos.list.length;
        videos.openEntry(videos.list[at], videos.showingDropped);
    }

    // Play the videos among the paths that were dropped into the player.
    function openPaths(paths) {
        if (!paths || paths.length === 0)
            return;
        var found = [];
        var left = paths.length;
        for (var i = 0; i < paths.length; i++) {
            (function (slot, path) {
                Helper.exec(["stat", path], function (res) {
                    if (res && res.ok && isVideo(res.entry))
                        found[slot] = res.entry;
                    left -= 1;
                    if (left === 0)
                        videos.finishOpenPaths(found);
                }, true);
            })(i, String(paths[i]));
        }
    }

    function finishOpenPaths(found) {
        var out = [];
        for (var i = 0; i < found.length; i++) {
            if (found[i])
                out.push(found[i]);
        }
        if (out.length === 0) {
            Fs.notice("No videos to play");
            return;
        }
        droppedVideos = out;
        showingDropped = true;
        videos.openEntry(out[0], true);
    }

    // Play a video in the window of the player.
    function open(entry) {
        if (!isVideo(entry))
            return;
        videos.showingDropped = false;
        videos.droppedVideos = [];
        videos.openEntry(entry, false);
    }

    // Open a video and keep the current list when stepping through it.
    function openEntry(entry, preserveDropped) {
        if (!isVideo(entry))
            return;
        if (!preserveDropped) {
            videos.showingDropped = false;
            videos.droppedVideos = [];
        }
        videos.openToken = videos.openToken + 1;
        var token = videos.openToken;
        // The video that was playing ends at once, not only after the
        // question about the decoder is answered.
        videos.stop();
        // The tool that reads the videos is asked for on every opening: the
        // private copy can be gone and the system's tool can be brought
        // back in order, and asking costs hardly anything. When it does not
        // run on this system the player offers to bring a private copy of
        // it onto the machine instead of failing darkly.
        Helper.exec(["ffmpeg-status"], function (res) {
            if (token !== videos.openToken)
                return;
            if (!res || !res.ok || res.system === "ok" || res.local) {
                videos.ffmpegState = 1;
                videos.openNow(entry);
                return;
            }
            videos.ffmpegState = 0;
            videos.ffmpegError = res.error ? String(res.error) : "";
            videos.pendingOpen = entry;
            // The window comes up and shows the offer.
            videos.current = entry.path;
            videos.entry = entry;
            videos.title = Format.fileName(entry);
            videos.duration = entry.duration > 0 ? entry.duration : 0;
            videos.position = 0;
            videos.pausedAt = 0;
            videos.error = "";
            videos.ready = true;
            videos.playing = false;
            videos.windowOpen = true;
            videos.askingDownload = true;
        });
    }

    // Bring a private ffmpeg onto the machine.
    function acceptDownload() {
        videos.askingDownload = false;
        videos.downloading = true;
        videos.error = I18n.t("ffmpeg.downloading");
        videos._downloadOut = "";
        videos._downloadErr = "";
        videos.downloadProc.command = [Helper.binary, "ffmpeg-download", videos.downloadTarball];
        videos.downloadProc.running = true;
    }

    // The offer is turned down.
    function declineDownload() {
        videos.askingDownload = false;
        videos.pendingOpen = null;
        videos.error = I18n.t("ffmpeg.broken");
    }

    // The download is done: the archive is unpacked and the video is
    // opened again.
    function downloadEnded(code) {
        // The player was closed while the download ran, its answer is not
        // wanted and the video must not come up again by itself.
        if (!videos.downloading)
            return;
        var res = null;
        try {
            res = JSON.parse(videos._downloadOut.trim());
        } catch (e) {
        }
        if (code !== 0 || !res || typeof res !== "object" || res.ok !== true) {
            videos.downloading = false;
            videos.error = I18n.t("ffmpeg.failed");
            return;
        }
        Helper.exec(["ffmpeg-install", videos.downloadTarball], function (res2) {
            if (!videos.downloading)
                return;
            videos.downloading = false;
            if (!res2 || res2.ok !== true) {
                videos.error = I18n.t("ffmpeg.failed");
                return;
            }
            videos.ffmpegState = 1;
            var entry = videos.pendingOpen;
            videos.pendingOpen = null;
            if (entry)
                videos.openNow(entry);
        });
    }

    function openNow(entry) {
        if (!isVideo(entry))
            return;
        // A video that is played now takes the place of an offer that was
        // waiting for a download.
        videos.askingDownload = false;
        videos.pendingOpen = null;
        videos.stop();
        videos.current = entry.path;
        videos.entry = entry;
        videos.title = Format.fileName(entry);
        videos.duration = entry.duration > 0 ? entry.duration : 0;
        videos.position = 0;
        videos.pausedAt = 0;
        videos.error = "";
        // The previous video's sound and HDR verdicts are not this
        // video's: the watchdog could restart decoding with them
        // before video-info answers.
        videos.hasAudio = false;
        videos.hdrVideo = false;
        // The size of the video is not known yet, the window of the player
        // waits for it.
        videos.ready = false;
        videos.readyTimer.restart();
        videos.windowOpen = true;
        videos.playing = true;
        // Every video begins as it is, the turn of the last one is gone.
        videos.rotation = 0;
        // The picture is shown the way the last video was shown.
        videos.frameMode = Config.videoFrameMode;
        videos.videoWidth = 0;
        videos.videoHeight = 0;
        videos.stalls = 0;
        videos.lastFrameTime = Date.now();

        // The helper tells how long the video is and whether it has a
        // sound.
        Helper.exec(["video-info", entry.path], function (res) {
            if (videos.current !== entry.path)
                return;
            if (!res || res.ok !== true) {
                videos.error = res && res.error ? res.error : "";
                videos.playing = false;
                // The window may come up now, it shows the message.
                videos.ready = true;
                return;
            }
            if (res.duration > 0)
                videos.duration = res.duration;
            videos.hasAudio = res.audio === true;
            videos.hdrVideo = res.hdr === true;
            // A video that was recorded on a phone can ask to be turned.
            if (res.rotation === 90 || res.rotation === 180 || res.rotation === 270)
                videos.rotation = res.rotation;
            // The size of the video, a turned video stands the other way
            // round.
            if (res.width > 0 && res.height > 0) {
                if (videos.rotation === 90 || videos.rotation === 270) {
                    videos.videoWidth = res.height;
                    videos.videoHeight = res.width;
                } else {
                    videos.videoWidth = res.width;
                    videos.videoHeight = res.height;
                }
                videos.videoSizeChanged();
            }
            // The window may come up now, it knows the size of the video.
            videos.ready = true;
            videos.startAt(0);
        });
    }

    // Turn the video a quarter.
    function rotate() {
        if (videos.current.length === 0)
            return;
        videos.rotation = (videos.rotation + 90) % 360;
        // A turned video stands the other way round.
        var width = videos.videoWidth;
        videos.videoWidth = videos.videoHeight;
        videos.videoHeight = width;
        if (videos.videoWidth > 0)
            videos.videoSizeChanged();
        videos.restart();
    }

    // The frame of the video is shown in the next of its ways: as it is,
    // twice as big, fitted into the window and the whole screen.
    function cycleFrameMode() {
        if (videos.current.length === 0)
            return;
        if (videos.frameMode === "actual")
            videos.setFrameMode("double");
        else if (videos.frameMode === "double")
            videos.setFrameMode("fit");
        else if (videos.frameMode === "fit")
            videos.setFrameMode("full");
        else
            videos.setFrameMode("actual");
    }

    // The frame of the video is shown in the given way. The window takes
    // the size of the frame, the pictures of the video are made again.
    function setFrameMode(mode) {
        if (mode !== "actual" && mode !== "double" && mode !== "fit"
                && mode !== "full")
            return;
        if (mode === videos.frameMode)
            return;
        if (mode === "full") {
            // The way the frame was shown is kept for the screen.
            videos.frameModeBeforeFull = videos.frameMode;
            videos.fullScreen = true;
        } else {
            videos.fullScreen = false;
        }
        // The pictures of the video are made again when their size changes.
        var wasSmall = videos.frameMode === "fit";
        var isSmall = mode === "fit";
        videos.frameMode = mode;
        // The next video is shown the same way, the screen is not kept.
        if (mode !== "full")
            Config.videoFrameMode = mode;
        if (wasSmall !== isSmall)
            videos.restart();
        // The window takes the size of the frame.
        videos.windowFitRequested();
    }

    // The window of the player shall take the size of the video.
    function fitWindow() {
        if (videos.current.length === 0)
            return;
        videos.windowFitRequested();
    }

    // The colours of a high dynamic range video are brought down or not.
    function toggleToneMap() {
        if (videos.current.length === 0)
            return;
        videos.toneMap = !videos.toneMap;
        videos.restart();
    }

    // The window of the player is in the full screen or not.
    function toggleFullScreen() {
        if (videos.fullScreen)
            videos.setFrameMode(videos.frameModeBeforeFull);
        else
            videos.setFrameMode("full");
    }

    // The decoding begins again at the place where the video is now.
    function restart() {
        if (videos.current.length === 0)
            return;
        var wasPlaying = videos.playing;
        videos.startAt(videos.position);
        if (!wasPlaying) {
            // A video that stands still keeps standing still.
            videos.pauseWhenReady = true;
        }
    }

    // Close the player.
    function close() {
        // A late answer of an opening or a download that is still running
        // must not bring the player back after it was closed.
        videos.openToken = videos.openToken + 1;
        videos.showingDropped = false;
        videos.droppedVideos = [];
        if (videos.downloadProc.running)
            videos.downloadProc.running = false;
        videos.downloading = false;
        videos.askingDownload = false;
        videos.pendingOpen = null;
        videos.stop();
        videos.windowOpen = false;
        videos.ready = false;
        videos.playing = false;
        videos.current = "";
        videos.entry = null;
        videos.title = "";
        videos.position = 0;
        videos.pausedAt = 0;
        videos.duration = 0;
        videos.error = "";
        videos.fullScreen = false;
        // The whole screen is left, the frame is shown as it was.
        if (videos.frameMode === "full")
            videos.frameMode = videos.frameModeBeforeFull;
        videos.hasAudio = false;
        videos.hdrVideo = false;
        videos.pauseWhenReady = false;
        videos.videoWidth = 0;
        videos.videoHeight = 0;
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
        var at = videos.pausedAt;
        // A video that stands at its end plays again from the start. The
        // decoder finds no picture behind the end of the video, it would
        // stop at once with an error.
        if (videos.duration > 0 && at >= videos.duration - 0.5)
            at = 0;
        videos.startAt(at);
    }

    function pause() {
        if (!videos.playing)
            return;
        // The place where the video stands is kept.
        videos.pausedAt = videos.position;
        videos.pendingStart = -1;
        // A sound that is waiting to begin must not begin any more, the
        // video stands still.
        videos.pendingSound = -1;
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
        // The end of the video holds no picture for the decoder any more.
        // A jump to the end lets the video stand there, done.
        if (videos.duration > 0 && at >= videos.duration - 0.5) {
            // The decoder that runs is ended, so that it does not go on
            // drawing the place in the video behind the jump.
            videos.stop();
            videos.position = videos.duration;
            videos.pausedAt = videos.duration;
            videos.playing = false;
            return;
        }
        videos.position = at;
        videos.pausedAt = at;
        if (videos.playing)
            videos.startAt(at);
    }

    // The sound on or off.
    function toggleMute() {
        videos.muted = !videos.muted;
        if (videos.muted) {
            // The sound is ended, a sound that is waiting to begin must
            // not begin any more either.
            videos.stopSound();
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
        // A decoder that begins now is not the failed one of before:
        // its error banner goes away with the new attempt.
        videos.error = "";
        // The video is not stopped any more: the decoding begins and goes
        // on until the video is over or the user stops it. Without this the
        // end of the video would be taken for a stop, and the video would
        // be decoded once more at its end, where it has no picture.
        videos.stopping = false;
        videos.startOffset = at;
        videos.frameProc.command = [
            Helper.binary, "video-frames", videos.current,
            videos.frameFile, at.toFixed(3), String(videos.fps),
            String(videos.decodeWidth), String(videos.decodeHeight),
            String(videos.rotation),
            videos.toneMap && videos.hdrVideo ? "1" : "0"
        ];
        videos.frameProc.running = true;
        videos.playing = true;
        // The pictures have time until the watch notices that they do not
        // come.
        videos.lastFrameTime = Date.now();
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
            // The pictures go on, so nothing stands still.
            videos.lastFrameTime = Date.now();
            videos.stalls = 0;
            // A video that was turned while it stood still keeps standing
            // still after its first new picture.
            if (videos.pauseWhenReady) {
                videos.pauseWhenReady = false;
                videos.pause();
            }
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
            // A decoding that begins at the end of the video finds no
            // picture: that is a video that is over, not a broken one.
            if (videos.duration > 0 && videos.position >= videos.duration - 1) {
                videos.playing = false;
                videos.position = videos.duration;
                videos.pausedAt = videos.duration;
                videos.stopSound();
                return;
            }
            videos.error = answer.error ? answer.error : "";
            videos.playing = false;
            // The sound stops too, the picture and the sound must never
            // disagree.
            videos.stopSound();
        }
    }

    // A word from the decoder of the pictures. It is kept, so that a
    // decoder that gives up says why.
    function frameError(text) {
        var line = String(text).trim();
        if (line.length === 0)
            return;
        console.warn("batik: the decoder of the pictures says: " + line);
        if (videos.error.length === 0)
            videos.error = line;
    }

    // The decoder of the pictures is gone.
    function frameExited(code, status) {
        // A decoder that was ended by us ends with a signal, and the decoder
        // of a video that is over ends without a fault. Neither of them is
        // a fault and neither is reported.
        var expected = videos.stopping || videos.pendingStart >= 0;
        if (!expected && code !== 0)
            console.warn("batik: the decoder of the pictures ended: " + code
                + " " + status);
        videos.frameEnded();
    }

    // The pictures are watched. When they do not come for a while, the
    // decoding is begun again.
    function checkFrames() {
        if (!videos.playing || videos.current.length === 0)
            return;
        // video-info has not answered yet: nothing has begun, and
        // the watchdog must not start the decoder with unknown
        // audio/HDR flags.
        if (!videos.ready)
            return;
        // A new decoding is already on its way, it must not be begun again.
        if (videos.pendingStart >= 0)
            return;
        if (!videos.frameProc.running) {
            // The decoder is gone. When the video stands at its end, it is
            // over: there is no picture behind the end of the video, and a
            // decoding that begins there would only say that the video has
            // no pictures.
            if (videos.duration > 0 && videos.position >= videos.duration - 1) {
                videos.playing = false;
                videos.position = videos.duration;
                videos.pausedAt = videos.duration;
                videos.stopSound();
                return;
            }
            // The decoder is gone, the video goes on.
            videos.restartDecoder();
            return;
        }
        if (Date.now() - videos.lastFrameTime < 2500)
            return;
        videos.restartDecoder();
    }

    // The decoding begins again at the place where it stopped.
    function restartDecoder() {
        videos.stalls = videos.stalls + 1;
        console.warn("batik: the pictures do not come, the decoding begins"
            + " again (" + videos.stalls + ")");
        if (videos.stalls >= 3) {
            // The video does not want to play.
            videos.playing = false;
            videos.stopSound();
            if (videos.error.length === 0)
                videos.error = I18n.t("videos.stalled");
            return;
        }
        videos.startAt(videos.position);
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
        // The video is at its end when the pictures came near the end of
        // it. A decoder that gives up in the middle is a different thing.
        if (videos.duration > 0 && videos.position < videos.duration - 2) {
            if (videos.error.length === 0)
                videos.error = I18n.t("videos.stalled");
            videos.playing = false;
            videos.stopSound();
            return;
        }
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
