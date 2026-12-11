import QtQuick
import "../lib"

pragma Singleton

// The viewer of the archives of batik.
//
// The archive that is open is read by the helper, the files that are in it
// are shown in a list. The window that shows them is ui/ArchiveWindow.qml.
QtObject {
    id: archive

    // The name of the viewer in the list of applications. It is not a
    // desktop entry of the session, the choice is kept by batik itself.
    readonly property string viewerId: "batik-archive-viewer"

    // The archive that is open.
    property string path: ""
    property string name: ""
    // The kind of the archive: "zip", "tar", "7z", "rar" or "single".
    property string kind: ""
    property bool opened: false
    property bool busy: false
    property string errorText: ""
    // The number of the reading that is wanted now. A reading that is no
    // longer wanted does not write its files into the archive that is open.
    property int request: 0

    // The files of the archive and what is known about them.
    property var entries: []
    // The number of all the things in the archive, the number of the files
    // and their size together.
    property int count: 0
    property int files: 0
    property int size: 0

    // The way the files of the archive are sorted: "name", "size" or "date".
    property string sortKey: "name"
    // The files stand the other way round.
    property bool sortAscending: true
    // The words that the names of the files must hold to be shown. Empty
    // shows every file.
    property string filter: ""
    // The names of the files that are chosen.
    property var selected: []
    // The options of the name comparison, so that names that differ only in
    // their case stand next to each other.
    readonly property var nameCompareOptions: ({ "sensitivity": "base" })

    // The room that the chosen files take together.
    readonly property int selectedSize: {
        var total = 0;
        var chosen = archive.selected;
        if (chosen.length === 0)
            return 0;
        for (var i = 0; i < archive.entries.length; i++) {
            var entry = archive.entries[i];
            if (!entry.dir && chosen.indexOf(entry.name) !== -1)
                total += entry.size || 0;
        }
        return total;
    }

    function compareText(a, b) {
        return String(a).localeCompare(String(b), undefined, archive.nameCompareOptions);
    }

    // The files of the archive in the order they are shown.
    property var sortedEntries: {
        var all = archive.entries;
        var needle = archive.filter.trim().toLowerCase();
        var list = [];
        for (var i = 0; i < all.length; i++) {
            var entry = all[i];
            if (needle.length === 0
                    || String(entry.name || "").toLowerCase().indexOf(needle) !== -1)
                list.push(entry);
        }
        var key = archive.sortKey;
        var sign = archive.sortAscending ? 1 : -1;
        list.sort(function (a, b) {
            var r = 0;
            if (key === "size")
                r = (a.size || 0) - (b.size || 0);
            else if (key === "date")
                r = archive.compareText(a.date || "", b.date || "");
            else
                r = archive.compareText(a.name || "", b.name || "");
            // Two files that look alike are put in a stable order.
            if (r === 0)
                r = archive.compareText(a.name || "", b.name || "");
            if (r === 0)
                r = archive.compareText(a.path || "", b.path || "");
            return sign * r;
        });
        return list;
    }

    // The name of a file of the archive without the folders it stands in.
    function baseName(name) {
        var text = String(name);
        var cut = text.lastIndexOf("/");
        return cut === -1 ? text : text.substring(cut + 1);
    }

    // Whether a name is one of the archives that batik can show. The kind of
    // the archive is told by its name, the same list is used by the menu,
    // the viewer and the chooser of the application.
    function canOpenPath(path) {
        var name = String(path || "").toLowerCase();
        return name.endsWith(".tar.gz") || name.endsWith(".tgz")
            || name.endsWith(".tar.bz2") || name.endsWith(".tbz2")
            || name.endsWith(".tar.xz") || name.endsWith(".txz")
            || name.endsWith(".tar") || name.endsWith(".zip")
            || name.endsWith(".gz") || name.endsWith(".bz2")
            || name.endsWith(".xz") || name.endsWith(".7z")
            || name.endsWith(".rar");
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
        // The mark of the language of the file, the same one the views of
        // the files show.
        var mark = Icons.markForName(name);
        if (mark.length === 0)
            mark = Icons.languageMark(ext);
        if (mark.length > 0)
            return Icons.type(mark);
        var category = Config.categoryOf({ "ext": ext, "dir": false });
        var mapped = category && category.icon ? category.icon : "file";
        return Icons.type(mapped);
    }

    // Open an archive and read what is in it. The window comes up at once
    // and tells that it is reading, so that a big archive does not look
    // like a slow click.
    function open(entry) {
        if (!entry || entry.dir)
            return;
        archive.request += 1;
        var wanted = archive.request;
        archive.path = entry.path;
        archive.name = entry.name;
        archive.kind = "";
        archive.errorText = "";
        archive.entries = [];
        archive.count = 0;
        archive.files = 0;
        archive.size = 0;
        archive.filter = "";
        archive.selected = [];
        // The reading begins before the window comes up, so that the window
        // does not stand without the ring for a moment.
        archive.busy = true;
        archive.opened = true;
        Helper.exec(["archive-list", entry.path], function (res) {
            // Another archive was opened, or this one was closed, while the
            // reading was on its way. Its answer is no longer wanted.
            if (wanted !== archive.request)
                return;
            if (!res || !res.ok) {
                archive.errorText = res && res.error ? res.error
                    : I18n.t("archive.error");
                archive.busy = false;
                return;
            }
            archive.kind = res.kind || "";
            archive.entries = res.entries || [];
            archive.count = res.count || 0;
            archive.files = res.files || 0;
            archive.size = res.size || 0;
            archive.busy = false;
        });
    }

    // Close the archive.
    function close() {
        archive.request += 1;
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
        archive.filter = "";
        archive.selected = [];
    }

    // Sort the files by the given column. The second time the same column
    // is used, the order is the other way round.
    function toggleSort(key) {
        if (archive.sortKey === key)
            archive.sortAscending = !archive.sortAscending;
        else {
            archive.sortKey = key;
            archive.sortAscending = true;
        }
    }

    // Choose a file of the archive or let it go.
    function toggleSelect(name) {
        var list = archive.selected.slice();
        var at = list.indexOf(name);
        if (at === -1)
            list.push(name);
        else
            list.splice(at, 1);
        archive.selected = list;
    }

    // Choose only this file and let every other file go.
    function selectOnly(name) {
        archive.selected = name && name.length > 0 ? [name] : [];
    }

    // Choose the files from one place in the list to another, both counted
    // in the list as it is shown.
    function selectRange(from, to) {
        var list = archive.sortedEntries;
        var start = Math.max(0, Math.min(from, to));
        var end = Math.min(list.length - 1, Math.max(from, to));
        var names = [];
        for (var i = start; i <= end; i++)
            names.push(list[i].name);
        archive.selected = names;
    }

    // Is the file with this name chosen?
    function isSelected(name) {
        return archive.selected.indexOf(name) !== -1;
    }

    // Choose all the files that are shown of the archive.
    function selectAll() {
        var list = [];
        var shown = archive.sortedEntries;
        for (var i = 0; i < shown.length; i++)
            list.push(shown[i].name);
        archive.selected = list;
    }

    // Let every file go.
    function clearSelection() {
        archive.selected = [];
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
        Helper.execLong(["extract-to-folder", source], function (res) {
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

    // Unpack the chosen files of the archive into a folder of its own that
    // stands next to the archive.
    function extractSelected() {
        if (archive.busy || archive.selected.length === 0)
            return;
        var names = archive.selected.slice();
        var args = ["archive-extract", archive.path].concat(names);
        archive.busy = true;
        Fs.progressOperation = I18n.t("progress.extracting");
        Fs.progressCurrent = 0;
        Fs.progressTotal = names.length;
        Fs.progressActive = true;
        Helper.execLong(args, function (res) {
            Fs.progressActive = false;
            archive.busy = false;
            if (res && res.ok) {
                Fs.notice(I18n.t("archive.extractedToFolder",
                    res.folder ? res.folder : res.dest ? res.dest : ""));
                archive.clearSelection();
                Fs.refresh();
            } else {
                Fs.error(I18n.t("menu.extractFailed") + ": "
                    + (res && res.error ? res.error : "unknown error"));
            }
        });
    }
}
