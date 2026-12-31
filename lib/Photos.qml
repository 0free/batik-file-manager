import QtQuick

pragma Singleton

// The photos of the folder that is shown and the state of the photo viewer.
//
// The viewer can stand beside the files as a panel, take the place of the
// whole view or live in a window of its own. The mode of the viewer is a
// setting, the photo that is shown is not: it follows the folder.
QtObject {
    id: photos

    // Images that were dropped into the viewer. They keep their own order
    // until the viewer is opened normally or closed.
    property var droppedImages: []
    property bool showingDropped: false

    // All the images of the folder that is shown, or the dropped images.
    readonly property var images: {
        if (showingDropped)
            return droppedImages;
        var out = [];
        var list = Fs.visible;
        for (var i = 0; i < list.length; i++) {
            var entry = list[i];
            if (!entry.dir && entry.cat === "image")
                out.push(entry);
        }
        return out;
    }

    // The image that is shown now.
    property string current: ""

    // The newest dropped-paths lookup. Older asynchronous stat answers are
    // ignored once another lookup, open, close or show has taken over.
    property int openPathsToken: 0

    readonly property int count: images.length

    // The place of the shown image in the list of the images.
    readonly property int index: {
        if (current.length === 0)
            return -1;
        for (var i = 0; i < images.length; i++) {
            if (images[i].path === current)
                return i;
        }
        return -1;
    }

    readonly property var entry: index >= 0 ? images[index] : null

    // The place of the shown picture in the list of the pictures. It is
    // kept when the picture is gone, so that the picture that takes its
    // place can be shown.
    property int lastIndex: 0
    onIndexChanged: {
        if (index >= 0)
            lastIndex = index;
    }

    // The name of the shown image.
    readonly property string title: {
        if (entry)
            return Format.fileName(entry);
        if (current.length === 0)
            return "";
        var parts = String(current).split("/");
        return parts[parts.length - 1];
    }

    // Is the given entry an image?
    function isImage(entry) {
        return !!entry && !entry.dir && entry.cat === "image";
    }

    // Show the given image. The viewer comes to the front when it was
    // closed. The mode says where the picture is shown: as a panel beside
    // the files or as the whole view.
    function open(entry, mode) {
        if (!isImage(entry))
            return;
        openPathsToken += 1;
        showingDropped = false;
        droppedImages = [];
        awaitingFolder = false;
        current = entry.path;
        if (mode)
            Config.photoViewerMode = mode;
        else if (Config.photoViewerMode === "off")
            Config.photoViewerMode = "panel";
    }

    // Show the images among the paths that were dropped into the viewer.
    // They form their own list in the order in which they were dropped.
    function openPaths(paths, mode) {
        if (!paths || paths.length === 0)
            return;
        var token = ++openPathsToken;
        var found = [];
        var left = paths.length;
        for (var i = 0; i < paths.length; i++) {
            (function (slot, path) {
                Helper.exec(["stat", path], function (res) {
                    if (token !== photos.openPathsToken)
                        return;
                    if (res && res.ok && isImage(res.entry))
                        found[slot] = res.entry;
                    left -= 1;
                    if (left === 0)
                        finishOpenPaths(found, mode, token);
                }, true);
            })(i, String(paths[i]));
        }
    }

    function finishOpenPaths(found, mode, token) {
        if (token !== photos.openPathsToken)
            return;
        var out = [];
        for (var i = 0; i < found.length; i++) {
            if (found[i])
                out.push(found[i]);
        }
        if (out.length === 0) {
            Fs.notice(I18n.t("photos.none"));
            return;
        }
        droppedImages = out;
        showingDropped = true;
        awaitingFolder = false;
        current = out[0].path;
        if (mode)
            Config.photoViewerMode = mode;
        else if (Config.photoViewerMode === "off")
            Config.photoViewerMode = "window";
    }

    // Show the image at the given place.
    function goTo(i) {
        if (images.length === 0)
            return;
        var n = Math.max(0, Math.min(images.length - 1, i));
        current = images[n].path;
    }

    // The next image. At the end the list begins again.
    function next() {
        if (images.length === 0)
            return;
        // The image that is shown is not in the list any more, the first
        // image of the list comes next.
        var at = index < 0 ? 0 : (index + 1) % images.length;
        goTo(at);
    }

    // The image before. At the beginning the list ends.
    function previous() {
        if (images.length === 0)
            return;
        // The image that is shown is not in the list any more, the last
        // image of the list comes before it.
        var at = index < 0 ? images.length - 1 : (index - 1 + images.length) % images.length;
        goTo(at);
    }

    // Close the viewer.
    function close() {
        openPathsToken += 1;
        showingDropped = false;
        droppedImages = [];
        current = "";
        Config.photoViewerMode = "off";
    }

    // Show the viewer as a panel beside the files. The selected image is
    // shown, or the first image of the folder when nothing is selected.
    function show() {
        openPathsToken += 1;
        showingDropped = false;
        droppedImages = [];
        awaitingFolder = false;
        if (images.length === 0) {
            // There are no pictures in this folder.
            Fs.notice(I18n.t("photos.none"));
            return false;
        }
        var entries = Fs.selectedEntries();
        var chosen = null;
        for (var i = 0; i < entries.length; i++) {
            if (isImage(entries[i])) {
                chosen = entries[i];
                break;
            }
        }
        if (chosen)
            open(chosen);
        else
            goTo(0);
        Config.photoViewerMode = "panel";
        return true;
    }

    // Show the viewer or put it away.
    function toggle() {
        if (Config.photoViewerMode !== "off") {
            Config.photoViewerMode = "off";
            return;
        }
        show();
    }

    // Walk through the three places of the viewer: the side panel, the
    // whole view and hidden. The window of its own that the menu opens is
    // put away as well.
    function cycle() {
        if (Config.photoViewerMode === "off")
            show();
        else if (Config.photoViewerMode === "panel")
            Config.photoViewerMode = "view";
        else
            Config.photoViewerMode = "off";
    }

    // The picture that was shown is gone: it was thrown away, deleted or
    // moved somewhere else. The picture that stands at its place now is
    // shown, so that the viewer keeps going instead of going blank.
    function followTheList() {
        if (photos.showingDropped)
            return;
        if (photos.current.length === 0)
            return;
        // The picture is still in the folder, a filter only hides it.
        var entries = Fs.entries;
        for (var i = 0; i < entries.length; i++) {
            if (entries[i].path === photos.current)
                return;
        }
        var list = photos.images;
        if (list.length === 0) {
            photos.current = "";
            return;
        }
        // The picture that now stands at the place of the one that is gone
        // is shown: the next one, or the one before it when the last one of
        // the list was the one that was thrown away.
        var at = Math.max(0, Math.min(photos.lastIndex, list.length - 1));
        photos.current = list[at].path;
    }

    // The folder has changed and its pictures are not read yet. The first
    // picture of the new folder takes its place as soon as they are there.
    property bool awaitingFolder: false

    // The list of the folder has changed: the picture that was shown may be
    // gone, the next picture takes its place.
    property var listWatcher: Connections {
        target: Fs
        function onVisibleChanged() {
            if (photos.showingDropped)
                return;
            if (photos.awaitingFolder && Fs.entriesPath === Fs.path
                && Fs.path.length > 0 && !Fs.loadingFolder) {
                photos.awaitingFolder = false;
                if (photos.index < 0)
                    photos.current = photos.images.length > 0 ? photos.images[0].path : "";
                return;
            }
            photos.followTheList();
        }
    }

    // The folder that is shown has changed: the image that was shown may be
    // gone, the first image of the new folder takes its place.
    property var folderWatcher: Connections {
        target: Fs
        function onLocationChanged() {
            if (photos.showingDropped)
                return;
            if (photos.index < 0)
                photos.awaitingFolder = true;
        }
    }
}
