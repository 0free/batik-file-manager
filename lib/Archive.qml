import QtQuick
import "../lib"

pragma Singleton

// The viewer of the archives of batik.
//
// The archive that is open is read by the helper, the files that are in it
// are shown in a list. The window that shows them is ui/ArchiveWindow.qml.
QtObject {
    id: archive

    // The archive that is open.
    property string path: ""
    property string name: ""
    // The kind of the archive: "zip", "tar", "7z" or "single".
    property string kind: ""
    property bool opened: false
    property bool busy: false
    property string errorText: ""

    // The files of the archive and what is known about them.
    property var entries: []
    // The number of all the things in the archive, the number of the files
    // and their size together.
    property int count: 0
    property int files: 0
    property int size: 0

    // The name of a file of the archive without the folders it stands in.
    function baseName(name) {
        var text = String(name);
        var cut = text.lastIndexOf("/");
        return cut === -1 ? text : text.substring(cut + 1);
    }

    // The mark of a file of the archive. The kind of the file is told by its
    // ending, the same way it is told in the views of the files.
    function iconFor(entry) {
        if (!entry)
            return Icons.type("file");
        if (entry.dir)
            return Icons.type("folder");
        var name = baseName(entry.name);
        var dot = name.lastIndexOf(".");
        var ext = dot > 0 ? name.substring(dot + 1).toLowerCase() : "";
        var category = Config.categoryOf({ "ext": ext, "dir": false });
        var mapped = category && category.icon ? category.icon : "file";
        return Icons.type(mapped);
    }

    // Open an archive and read what is in it.
    function open(entry) {
        if (!entry || entry.dir)
            return;
        archive.path = entry.path;
        archive.name = entry.name;
        archive.kind = "";
        archive.errorText = "";
        archive.busy = true;
        archive.entries = [];
        archive.count = 0;
        archive.files = 0;
        archive.size = 0;
        Helper.exec(["archive-list", entry.path], function (res) {
            archive.busy = false;
            if (!res || !res.ok) {
                archive.errorText = res && res.error ? res.error
                    : I18n.t("archive.error");
                archive.opened = true;
                return;
            }
            archive.kind = res.kind || "";
            archive.entries = res.entries || [];
            archive.count = res.count || 0;
            archive.files = res.files || 0;
            archive.size = res.size || 0;
            archive.opened = true;
        });
    }

    // Close the archive.
    function close() {
        archive.opened = false;
        archive.busy = false;
        archive.path = "";
        archive.name = "";
        archive.kind = "";
        archive.entries = [];
        archive.count = 0;
        archive.files = 0;
        archive.size = 0;
        archive.errorText = "";
    }

    // Unpack an archive into a folder of its own that stands next to it. The
    // folder has the name of the archive without the ending of the archive.
    function extractToFolder(path) {
        var source = path ? path : archive.path;
        if (!source || source.length === 0 || archive.busy)
            return;
        archive.busy = true;
        Fs.progressOperation = I18n.t("progress.extracting");
        Fs.progressCurrent = 0;
        Fs.progressTotal = 1;
        Fs.progressActive = true;
        Helper.exec(["extract-to-folder", source], function (res) {
            Fs.progressActive = false;
            archive.busy = false;
            if (res && res.ok) {
                Fs.notice(I18n.t("archive.extractedToFolder",
                    res.folder ? res.folder : res.dest ? res.dest : ""));
                Fs.refresh();
            } else {
                Fs.error(I18n.t("menu.extractFailed") + ": "
                    + (res && res.error ? res.error : "unknown error"));
            }
        });
    }
}
