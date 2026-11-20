import QtQuick

pragma Singleton

// The photos of the folder that is shown and the state of the photo viewer.
//
// The viewer can stand beside the files as a panel, take the place of the
// whole view or live in a window of its own. The mode of the viewer is a
// setting, the photo that is shown is not: it follows the folder.
QtObject {
    id: photos

    // All the images of the folder that is shown.
    readonly property var images: {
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
        current = entry.path;
        if (mode)
            Config.photoViewerMode = mode;
        else if (Config.photoViewerMode === "off")
            Config.photoViewerMode = "panel";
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
        Config.photoViewerMode = "off";
    }

    // Show the viewer as a panel beside the files. The selected image is
    // shown, or the first image of the folder when nothing is selected.
    function show() {
        if (images.length === 0) {
            // There are no pictures in this folder.
            Fs.notice(I18n.t("photos.none"));
            return false;
        }
        var selected = Fs.selectedEntries()[0];
        if (selected && isImage(selected))
            open(selected);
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

    // The folder that is shown has changed: the image that was shown may be
    // gone, the first image of the new folder takes its place.
    property var folderWatcher: Connections {
        target: Fs
        function onLocationChanged() {
            if (photos.index < 0)
                photos.current = photos.images.length > 0 ? photos.images[0].path : "";
        }
    }
}
