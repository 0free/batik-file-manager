import QtQuick

pragma Singleton

// The state of the image editor.
//
// Every change is kept as a short word, and the picture with the words is
// made by the helper. The original file is not touched until the user saves:
// the changes are shown on a copy in the cache.
QtObject {
    id: photoEditor

    property bool opened: false
    property string path: ""
    property string name: ""
    // The changes in the order they are put on the picture. A turn is "r1"
    // or "r2", a mirror "fh" or "fv", a cut "c<x>,<y>,<w>,<h>" with the
    // place and the size as parts of the picture.
    property var ops: []
    // The picture with the changes, and the copy the helper made for it.
    property string previewSource: ""
    property string previewPath: ""
    property int previewWidth: 0
    property int previewHeight: 0
    // The size of the original, used while the first preview is made.
    property int sourceWidth: 0
    property int sourceHeight: 0
    property bool busy: false
    property bool saving: false
    property string errorText: ""

    readonly property bool dirty: ops.length > 0
    // The size of the picture as it is shown, with the changes.
    readonly property int shownWidth: previewWidth > 0 ? previewWidth : sourceWidth
    readonly property int shownHeight: previewHeight > 0 ? previewHeight : sourceHeight

    // The changes that were made while the preview is being made. A reply
    // that comes for an older picture is of no use any more.
    property int previewToken: 0
    property int pendingToken: 0

    signal saved()
    signal saveFailed(string reason)
    signal openRefused()

    // The formats the built-in editor can write. Other pictures are opened
    // in a program of the desktop.
    function canEdit(entry) {
        if (!entry || entry.dir)
            return false;
        var name = String(entry.path || "");
        var dot = name.lastIndexOf(".");
        if (dot < 0)
            return false;
        var ext = name.substring(dot + 1).toLowerCase();
        return ext === "png" || ext === "jpg" || ext === "jpeg"
            || ext === "webp" || ext === "bmp";
    }

    function open(entry) {
        if (!canEdit(entry)) {
            Fs.notice(I18n.t("imageEdit.unsupported"));
            return false;
        }
        // The changes of another picture are not thrown away behind the
        // back of the user.
        if (opened && (dirty || saving)) {
            openRefused();
            return false;
        }
        if (opened && previewPath.length > 0)
            Helper.exec(["image-edit-clean", previewPath], function () {}, true);
        previewToken++;
        previewTimer.stop();
        reloadTimer.stop();
        opened = true;
        path = entry.path;
        name = Format.fileName(entry);
        ops = [];
        previewSource = Format.fileUrl(path);
        previewPath = "";
        previewWidth = 0;
        previewHeight = 0;
        sourceWidth = Number(entry.width) || 0;
        sourceHeight = Number(entry.height) || 0;
        busy = false;
        saving = false;
        errorText = "";
        schedulePreview();
        return true;
    }

    function opsSpec() {
        return ops.join(";");
    }

    function addOp(op) {
        if (!opened || saving)
            return;
        ops = ops.concat([op]);
        schedulePreview();
    }

    function rotateLeft() {
        addOp("r2");
    }

    function rotateRight() {
        addOp("r1");
    }

    function flipHorizontal() {
        addOp("fh");
    }

    function flipVertical() {
        addOp("fv");
    }

    function crop(x, y, width, height) {
        function part(value) {
            return String(Math.max(0, Math.min(1, Number(value))));
        }
        addOp("c" + part(x) + "," + part(y) + "," + part(width) + "," + part(height));
    }

    function undo() {
        if (!opened || saving || ops.length === 0)
            return;
        ops = ops.slice(0, ops.length - 1);
        schedulePreview();
    }

    function reset() {
        if (!opened || saving || ops.length === 0)
            return;
        ops = [];
        schedulePreview();
    }

    // The picture is made again a moment after the last change, so that a
    // quick row of clicks makes one copy and not one for every click.
    property Timer previewTimer: Timer {
        interval: 120
        repeat: false
        onTriggered: photoEditor.requestPreview(photoEditor.pendingToken)
    }

    // After a save the file on the disk is read again. The source is emptied
    // for a moment, or the viewer would keep the picture it already holds.
    property Timer reloadTimer: Timer {
        interval: 60
        repeat: false
        onTriggered: {
            if (photoEditor.opened && photoEditor.path.length > 0)
                photoEditor.previewSource = Format.fileUrl(photoEditor.path);
        }
    }

    function schedulePreview() {
        if (!opened)
            return;
        pendingToken = ++previewToken;
        busy = true;
        errorText = "";
        previewTimer.restart();
    }

    function requestPreview(token) {
        if (!opened || token !== previewToken)
            return;
        var before = previewPath;
        var spec = opsSpec();
        Helper.exec(["image-edit-preview", path, spec, before], function (res) {
            if (!opened || token !== previewToken) {
                // The editor was closed or another picture was opened while
                // the copy was being made. The copy is of no use to anyone.
                if (res && res.ok && res.path)
                    Helper.exec(["image-edit-clean", String(res.path)],
                        function () {}, true);
                return;
            }
            busy = false;
            if (res && res.ok) {
                previewPath = String(res.path || "");
                previewSource = Format.fileUrl(previewPath);
                previewWidth = Number(res.width) || 0;
                previewHeight = Number(res.height) || 0;
                errorText = "";
            } else {
                errorText = I18n.t("imageEdit.previewFailed");
            }
        }, true);
    }

    // Write the changes into the original. The helper writes a new picture
    // beside the old one and moves it over the old one when it is complete.
    function save() {
        if (!opened || !dirty || saving)
            return;
        var savedPath = path;
        saving = true;
        busy = true;
        previewTimer.stop();
        previewToken++;
        var spec = opsSpec();
        Helper.exec(["image-edit-save", path, spec], function (res) {
            // The save belongs to the picture that was open when it began.
            if (!opened || path !== savedPath)
                return;
            saving = false;
            if (res && res.ok) {
                var oldPreview = previewPath;
                var width = Number(res.width) || 0;
                var height = Number(res.height) || 0;
                ops = [];
                errorText = "";
                busy = false;
                // The picture on the disk is the picture of the editor now.
                // No copy has to be made for it.
                previewPath = "";
                previewSource = "";
                if (width > 0) {
                    previewWidth = width;
                    sourceWidth = width;
                }
                if (height > 0) {
                    previewHeight = height;
                    sourceHeight = height;
                }
                saved();
                Fs.refresh();
                reloadTimer.restart();
                if (oldPreview.length > 0)
                    Helper.exec(["image-edit-clean", oldPreview], function () {}, true);
            } else {
                busy = false;
                errorText = I18n.t("imageEdit.saveFailed");
                saveFailed(res && res.error ? String(res.error) : "");
                // The changes are still there, so the picture with them is
                // shown again.
                schedulePreview();
            }
        }, true);
    }

    function close() {
        if (!opened)
            return;
        var old = previewPath;
        previewToken++;
        previewTimer.stop();
        reloadTimer.stop();
        opened = false;
        path = "";
        name = "";
        ops = [];
        previewSource = "";
        previewPath = "";
        previewWidth = 0;
        previewHeight = 0;
        sourceWidth = 0;
        sourceHeight = 0;
        busy = false;
        saving = false;
        errorText = "";
        if (old.length > 0)
            Helper.exec(["image-edit-clean", old], function () {}, true);
    }
}
