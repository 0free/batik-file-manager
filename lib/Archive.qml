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
    // The unpacking that is on its way. It is kept apart from the reading,
    // so that the two cannot finish into each other.
    property bool extracting: false
    // The number of the unpacking that is wanted now. An unpacking that is
    // no longer wanted asks for no password any more.
    property int extractRequest: 0
    property string errorText: ""
    // Work that waits for a password. A locked archive cannot be read or
    // unpacked before the user gives the password, so the work is kept here
    // and the window that asked for it shows the question.
    property var pendingPasswordJob: null
    // Work that waits for a password, kept apart for each window that
    // asks: the file view ("main") and the archive viewer ("archive").
    // One slot for both let the second question overwrite the first.
    property var passwordJobs: ({})
    property string passwordErrorText: ""
    signal passwordRequired(string origin)
    // Unpacking work that waits for the answer to replacing the files
    // that are already there, kept apart for each window the same way
    // as the password work above.
    property var pendingOverwriteJob: null
    property var overwriteJobs: ({})
    signal overwriteRequired(string origin)

    function stashPasswordJob(job) {
        // Every origin keeps its own slot, the archive viewer included:
        // a question from one window must never be answered with the
        // other window's waiting work.
        var origin = job.origin || "main";
        var jobs = {};
        for (var key in archive.passwordJobs)
            jobs[key] = archive.passwordJobs[key];
        jobs[origin] = job;
        archive.passwordJobs = jobs;
        archive.pendingPasswordJob = job;
    }

    function takePasswordJob(origin) {
        if (origin === undefined || origin === null) {
            var job = archive.pendingPasswordJob;
            if (!job)
                return null;
            return archive.takePasswordJob(job.origin || "main");
        }
        var key = origin;
        var waiting = archive.passwordJobs[key];
        if (waiting) {
            var jobs = {};
            for (var other in archive.passwordJobs) {
                if (other !== key)
                    jobs[other] = archive.passwordJobs[other];
            }
            archive.passwordJobs = jobs;
            if (archive.pendingPasswordJob === waiting) {
                archive.pendingPasswordJob = null;
                for (var left in jobs)
                    archive.pendingPasswordJob = jobs[left];
            }
        }
        return waiting || null;
    }

    function stashOverwriteJob(job) {
        var origin = job.origin || "main";
        var jobs = {};
        for (var key in archive.overwriteJobs)
            jobs[key] = archive.overwriteJobs[key];
        jobs[origin] = job;
        archive.overwriteJobs = jobs;
        archive.pendingOverwriteJob = job;
    }

    function takeOverwriteJob(origin) {
        if (origin === undefined || origin === null) {
            var job = archive.pendingOverwriteJob;
            if (!job)
                return null;
            return archive.takeOverwriteJob(job.origin || "main");
        }
        var waiting = archive.overwriteJobs[origin];
        if (waiting) {
            var jobs = {};
            for (var other in archive.overwriteJobs) {
                if (other !== origin)
                    jobs[other] = archive.overwriteJobs[other];
            }
            archive.overwriteJobs = jobs;
            if (archive.pendingOverwriteJob === waiting) {
                archive.pendingOverwriteJob = null;
                for (var left in jobs)
                    archive.pendingOverwriteJob = jobs[left];
            }
        }
        return waiting || null;
    }

    // The files that are to be replaced are chosen. The unpacking goes
    // on, replacing only those; the rest of the files that are there
    // stay as they are.
    function applyExtractChoice(origin, chosen) {
        var job = archive.takeOverwriteJob(
            origin === undefined || origin === null ? undefined : origin);
        if (!job)
            return;
        job.replaceChosen = (chosen || []).slice();
        archive.runExtract(job, job.password);
    }

    // The question of replacing is let go: nothing is unpacked.
    function cancelOverwrite(origin) {
        if (origin !== undefined && origin !== null && origin !== "") {
            archive.takeOverwriteJob(origin);
            return;
        }
        archive.pendingOverwriteJob = null;
        archive.overwriteJobs = ({});
    }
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
            || name.endsWith(".rar")
            // A numbered volume of a split archive, photos.zip.001 to
            // photos.zip.999: the pieces are one archive, read from the
            // first piece, whichever piece was picked.
            || /\.(zip|7z|rar|tar(\.(gz|bz2|xz))?|tgz|tbz2|txz)\.\d{1,3}$/.test(name)
            // The later volumes of a split rar, movie.r00 to movie.r99.
            || name.length >= 5
                && name.charAt(name.length - 4) === "."
                && name.charAt(name.length - 3) === "r"
                && name.charAt(name.length - 2) >= "0" && name.charAt(name.length - 2) <= "9"
                && name.charAt(name.length - 1) >= "0" && name.charAt(name.length - 1) <= "9";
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

    // The tools of the archives say that a password is missing or wrong in
    // words of their own. They all use the word password or encrypted.
    function asksForPassword(message) {
        var text = String(message || "").toLowerCase();
        return text.indexOf("password") !== -1
            || text.indexOf("encrypted") !== -1
            || text.indexOf("decrypt") !== -1
            // 7z calls a locked list "Headers Error" and a locked unpack
            // may end with a break when it cannot ask on its pipe.
            || text.indexOf("headers error") !== -1
            || text.indexOf("break signaled") !== -1;
    }

    // The name of the archive that waits for its password. With an
    // origin, that window's waiting archive is named.
    function passwordName(origin) {
        var job = origin === undefined || origin === null
            ? archive.pendingPasswordJob
            : archive.passwordJobs[origin];
        if (!job)
            return "";
        return archive.baseName(job.path || "");
    }

    // Open an archive and read what is in it. The window comes up at once
    // and tells that it is reading, so that a big archive does not look
    // like a slow click.
    function open(entry, password) {
        if (!entry || entry.dir)
            return;
        archive.request += 1;
        // A save dialog or unpacking that was waiting for the archive that
        // was open before no longer belongs to the one that is opened now.
        if (archive.extracting) {
            archive.extracting = false;
            Fs.progressActive = false;
            Fs.resetProgressItem();
        }
        archive.extractRequest += 1;
        var wanted = archive.request;
        // A fresh reading drops the viewer-side question; a "main"
        // extract that waits keeps its own slot.
        var waitingMain = archive.passwordJobs["main"];
        archive.pendingPasswordJob = null;
        archive.passwordJobs = waitingMain ? { "main": waitingMain } : ({});
        archive.passwordErrorText = "";
        var waitingMainOverwrite = archive.overwriteJobs["main"];
        archive.pendingOverwriteJob = null;
        archive.overwriteJobs = waitingMainOverwrite
            ? { "main": waitingMainOverwrite } : ({});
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
        // The helper reads the password from its pipe. A newline is given
        // when there is none, so that the pipe is closed instead of left
        // waiting for a password that will not come.
        Helper.exec(["archive-list", entry.path], function (res) {
            // Another archive was opened, or this one was closed, while the
            // reading was on its way. Its answer is no longer wanted.
            if (wanted !== archive.request)
                return;
            if (!res || !res.ok) {
                var message = res && res.error ? res.error
                    : I18n.t("archive.error");
                archive.errorText = message;
                archive.busy = false;
                // A locked archive is asked for its password, a retry with
                // a password that is wrong asks again.
                if (archive.asksForPassword(message)) {
                    archive.stashPasswordJob({
                        "mode": "open",
                        "path": entry.path,
                        "entry": entry,
                        "origin": "archive",
                        "passwordFailed": !!password
                    });
                    archive.passwordErrorText = message;
                    archive.passwordRequired("archive");
                }
                return;
            }
            archive.kind = res.kind || "";
            archive.entries = res.entries || [];
            archive.count = res.count || 0;
            archive.files = res.files || 0;
            archive.size = res.size || 0;
            archive.busy = false;
        }, false, password || "\n");
    }

    // Close the archive.
    function close() {
        Fs.progressActive = false;
        Fs.resetProgressItem();
        archive.request += 1;
        archive.extractRequest += 1;
        archive.extracting = false;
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
        // Closing the viewer drops its open question; the file view's
        // waiting extract keeps its own slot.
        var waitingMain = archive.passwordJobs["main"];
        archive.pendingPasswordJob = null;
        archive.passwordJobs = waitingMain ? { "main": waitingMain } : ({});
        archive.passwordErrorText = "";
        var waitingMainOverwrite = archive.overwriteJobs["main"];
        archive.pendingOverwriteJob = null;
        archive.overwriteJobs = waitingMainOverwrite
            ? { "main": waitingMainOverwrite } : ({});
    }

    // Read the open archive again without closing its window.
    function refreshEntries(password) {
        if (!archive.opened || archive.path.length === 0)
            return;
        var source = archive.path;
        archive.request += 1;
        var wanted = archive.request;
        archive.busy = true;
        Helper.exec(["archive-list", source], function (res) {
            if (wanted !== archive.request || !archive.opened
                    || archive.path !== source)
                return;
            archive.busy = false;
            if (!res || !res.ok) {
                var message = res && res.error ? res.error : "unknown error";
                archive.errorText = message;
                Fs.error("Could not read the archive: " + message);
                return;
            }
            archive.errorText = "";
            archive.kind = res.kind || "";
            archive.entries = res.entries || [];
            archive.count = res.count || 0;
            archive.files = res.files || 0;
            archive.size = res.size || 0;
        }, false, password || "\n");
    }

    // Add files or folders to the open archive, or change the entries
    // inside it. The archive is rebuilt beside the old one by the helper,
    // so a failure leaves the archive as it was.
    function runMutation(job, password) {
        if (!job || archive.busy || archive.extracting || !archive.opened)
            return;
        var args = [];
        if (job.mode === "add") {
            var paths = job.paths || [];
            if (paths.length === 0)
                return;
            args = ["archive-add", archive.path].concat(paths);
        } else if (job.mode === "rename") {
            args = ["archive-rename", archive.path, job.name, job.newName];
        } else if (job.mode === "delete") {
            var names = job.names || [];
            if (names.length === 0)
                return;
            args = ["archive-delete", archive.path].concat(names);
        } else {
            return;
        }
        var source = archive.path;
        var origin = job.origin || "archive";
        archive.busy = true;
        archive.extracting = true;
        archive.extractRequest += 1;
        var wanted = archive.extractRequest;
        Fs.progressOperation = I18n.t("progress.compressing");
        Fs.progressCurrent = 0;
        Fs.progressTotal = 0;
        Fs.resetProgressItem();
        Fs.progressKind = "compress";
        Fs.progressSourceDir = Fs.parentDirOf(source);
        Fs.progressDestination = Fs.progressSourceDir;
        Fs.progressActive = true;
        Helper.execLong(args, function (res) {
            if (wanted !== archive.extractRequest || !archive.opened
                    || archive.path !== source)
                return;
            archive.extracting = false;
            Fs.progressActive = false;
            Fs.resetProgressItem();
            archive.busy = false;
            if (res && res.ok) {
                archive.takePasswordJob(origin);
                archive.passwordErrorText = "";
                if (job.mode === "add")
                    Fs.notice("Added to archive");
                else if (job.mode === "rename")
                    Fs.notice("Renamed in archive");
                else
                    Fs.notice("Deleted from archive");
                if (job.mode !== "add")
                    archive.clearSelection();
                archive.refreshEntries(password);
                Fs.refresh();
                return;
            }
            var message = res && res.error ? res.error : "unknown error";
            if (archive.asksForPassword(message)) {
                job.passwordFailed = !!password;
                archive.stashPasswordJob(job);
                archive.passwordErrorText = message;
                archive.passwordRequired(origin);
                return;
            }
            archive.takePasswordJob(origin);
            archive.passwordErrorText = "";
            Fs.error("Could not change the archive: " + message);
        }, false, (password || "") + "\n");
    }

    // Put dropped files and folders into the open archive. An entry with
    // the same name is replaced, all others stay as they are.
    function addPaths(paths, password) {
        if (!archive.opened || archive.path.length === 0
                || archive.busy || archive.extracting)
            return;
        var clean = [];
        if (paths) {
            for (var i = 0; i < paths.length; i++) {
                var path = String(paths[i] || "");
                if (path.length > 0)
                    clean.push(path);
            }
        }
        if (clean.length === 0)
            return;
        archive.runMutation({
            "mode": "add",
            "path": archive.path,
            "paths": clean,
            "origin": "archive",
            "passwordFailed": false
        }, password);
    }

    // Rename one entry inside the open archive. Only the name in its
    // folder changes; the entry keeps its place.
    function renameEntry(oldName, newBase, password) {
        if (!archive.opened || archive.path.length === 0
                || archive.busy || archive.extracting)
            return;
        var old = String(oldName || "").replace(/\/+$/, "");
        var base = String(newBase || "").trim();
        if (old.length === 0 || base.length === 0 || base === "."
                || base === ".." || base.indexOf("/") !== -1) {
            Fs.error("That name cannot be used in the archive");
            return;
        }
        var slash = old.lastIndexOf("/");
        var newName = slash >= 0 ? old.substring(0, slash + 1) + base : base;
        if (newName === old)
            return;
        archive.runMutation({
            "mode": "rename",
            "path": archive.path,
            "name": old,
            "newName": newName,
            "origin": "archive",
            "passwordFailed": false
        }, password);
    }

    // Delete entries from the open archive.
    function deleteEntries(names, password) {
        if (!archive.opened || archive.path.length === 0
                || archive.busy || archive.extracting)
            return;
        var clean = [];
        if (names) {
            for (var i = 0; i < names.length; i++) {
                var name = String(names[i] || "");
                if (name.length > 0)
                    clean.push(name);
            }
        }
        if (clean.length === 0)
            return;
        archive.runMutation({
            "mode": "delete",
            "path": archive.path,
            "names": clean,
            "origin": "archive",
            "passwordFailed": false
        }, password);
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
    function extractToFolder(path, origin) {
        var source = path ? path : archive.path;
        if (!source || source.length === 0)
            return;
        archive.runExtract({
            "mode": "folder",
            "path": source,
            "origin": origin || "main",
            "passwordFailed": false
        });
    }

    // Unpack an archive in the folder that holds it.
    function extractHere(path, origin) {
        if (!path || path.length === 0)
            return;
        archive.runExtract({
            "mode": "here",
            "path": path,
            "origin": origin || "main",
            "passwordFailed": false
        });
    }

    // Unpack an archive in a folder that the user picked.
    function extractTo(path, dest, origin) {
        if (!path || path.length === 0 || !dest || dest.length === 0)
            return;
        archive.runExtract({
            "mode": "to",
            "path": path,
            "dest": dest,
            "origin": origin || "main",
            "passwordFailed": false
        });
    }

    // Unpack the chosen files of the archive into a folder of its own that
    // stands next to the archive.
    function extractSelected(origin) {
        if (archive.selected.length === 0)
            return;
        archive.runExtract({
            "mode": "selected",
            "path": archive.path,
            "names": archive.selected.slice(),
            "origin": origin || "archive",
            "passwordFailed": false
        });
    }

    // The address of an entry drag from the archive viewer, carried in the
    // drag's own kind of data so that a drop into the file view knows to
    // unpack the chosen entries instead of treating them as files on disk.
    readonly property string dragMimeType: "application/x-batik-archive"

    // The names an entry drag carries: every chosen entry when the dragged
    // row is chosen, otherwise the row that was taken.
    function dragNames(name) {
        var list = [];
        if (archive.isSelected(name)) {
            var entries = archive.sortedEntries;
            for (var i = 0; i < entries.length; i++) {
                if (archive.isSelected(entries[i].name))
                    list.push(entries[i].name);
            }
            if (list.length > 0)
                return list;
        }
        return name && name.length > 0 ? [name] : [];
    }

    function dragMimeData(name) {
        var names = archive.dragNames(name);
        if (names.length === 0 || archive.path.length === 0)
            return null;
        var data = {};
        data[archive.dragMimeType] = JSON.stringify({
            "path": archive.path,
            "name": archive.name,
            "names": names
        });
        return data;
    }

    // Is a drag one that began on an entry of the archive viewer?
    function isArchiveDrag(drag) {
        if (!drag)
            return false;
        if (drag.source && drag.source.archiveEntryDrag)
            return true;
        var formats = drag.formats;
        if (formats) {
            for (var i = 0; i < formats.length; i++) {
                if (String(formats[i]) === archive.dragMimeType)
                    return true;
            }
        }
        return false;
    }

    // Read what an entry drag carries. Null when the drag is not one of an
    // archive entry, or carries nothing that can be unpacked.
    function dropPayload(drop) {
        if (!drop || typeof drop.getDataAsString !== "function")
            return null;
        var text = "";
        try {
            text = String(drop.getDataAsString(archive.dragMimeType) || "");
        } catch (e) {
            return null;
        }
        if (text.length === 0)
            return null;
        try {
            var parsed = JSON.parse(text);
            if (!parsed || typeof parsed.path !== "string"
                    || parsed.path.length === 0
                    || !Array.isArray(parsed.names))
                return null;
            var names = [];
            for (var i = 0; i < parsed.names.length; i++) {
                var entryName = String(parsed.names[i] || "");
                if (entryName.length > 0 && names.indexOf(entryName) === -1)
                    names.push(entryName);
            }
            if (names.length === 0)
                return null;
            return {
                "path": parsed.path,
                "name": typeof parsed.name === "string" ? parsed.name : "",
                "names": names
            };
        } catch (e) {
            return null;
        }
    }

    // Unpack the entries of an archive drag into the folder it was dropped
    // on. The answer says whether the drop belonged to an archive, so the
    // caller can let every other drag go its usual way.
    function extractDroppedTo(drop, dest) {
        var payload = archive.dropPayload(drop);
        if (!payload)
            return false;
        var target = String(dest || "");
        if (target.length > 1 && target.endsWith("/"))
            target = target.slice(0, -1);
        if (target.length === 0)
            return false;
        archive.runExtract({
            "mode": "save-selected",
            "path": payload.path,
            "dest": target,
            "names": payload.names,
            "origin": "main",
            "passwordFailed": false,
            "dropped": true
        });
        return true;
    }

    // The entry of the open archive with this name.
    function entryNamed(name) {
        for (var i = 0; i < archive.entries.length; i++) {
            if (archive.entries[i].name === name)
                return archive.entries[i];
        }
        return null;
    }

    // Save the chosen files or folders where the user picks with the XDG
    // desktop portal. One chosen file opens the save dialog and lands under
    // the exact name that is given there; a folder or several chosen entries
    // open a folder dialog and keep their places in the archive.
    function saveSelectedToPortal(origin) {
        if (archive.busy || archive.extracting || archive.selected.length === 0)
            return;
        if (!archive.path || archive.path.length === 0)
            return;
        var chosen = [];
        for (var i = 0; i < archive.selected.length; i++) {
            var entry = archive.entryNamed(archive.selected[i]);
            if (entry)
                chosen.push(entry);
        }
        if (chosen.length === 0)
            return;
        var singleFile = chosen.length === 1 && !chosen[0].dir;
        var source = archive.path;
        var sourceFolder = Fs.parentDirOf(source);
        var originName = origin || "archive";
        archive.busy = true;
        archive.extractRequest += 1;
        var wanted = archive.extractRequest;
        var args = singleFile
            ? ["portal-save-file", "Save file", archive.baseName(chosen[0].name), sourceFolder]
            : ["portal-save-folder", "Choose destination folder", sourceFolder];
        Helper.execPortal(args, function (res) {
            if (wanted !== archive.extractRequest || archive.path !== source)
                return;
            archive.busy = false;
            if (!res || !res.ok) {
                if (res && res.canceled)
                    return;
                var message = res && res.error ? res.error : "unknown error";
                Fs.error("Could not save the chosen files: " + message);
                return;
            }
            if (res.canceled)
                return;
            var dest = res.path || "";
            if (dest.length === 0)
                return;
            if (singleFile) {
                archive.runExtract({
                    "mode": "save-file",
                    "path": source,
                    "entry": chosen[0].name,
                    "dest": dest,
                    "origin": originName,
                    "passwordFailed": false
                });
            } else {
                var names = [];
                for (var j = 0; j < chosen.length; j++)
                    names.push(chosen[j].name);
                archive.runExtract({
                    "mode": "save-selected",
                    "path": source,
                    "dest": dest,
                    "names": names,
                    "origin": originName,
                    "passwordFailed": false
                });
            }
        });
    }

    // The work of unpacking, with a password when one was given. A locked
    // archive puts the work aside and asks for the password instead of
    // telling that the work failed.
    function runExtract(job, password) {
        // Copying and moving in the background show their own progress, but
        // they do not hold the unpacking back: the two are separate kinds
        // of work, and a transfer that runs for a long time must not stand
        // in the way of an extraction.
        if (!job || archive.busy || archive.extracting)
            return;
        // Unpacking where files may already be: ask first which of them
        // are to be replaced, instead of failing on the first one. The
        // unpacking into a fresh folder of its own never meets a file
        // that is there, so it needs no question.
        if ((job.mode === "here" || job.mode === "to"
                || job.mode === "save-file" || job.mode === "save-selected")
                && job.replaceChosen === undefined) {
            archive.checkExtractConflicts(job, password);
            return;
        }
        var args = [];
        if (job.mode === "folder") {
            args = ["extract-to-folder", job.path];
        } else if (job.mode === "here") {
            args = ["extract-here", job.path];
        } else if (job.mode === "to") {
            args = ["extract-to", job.path, job.dest];
        } else if (job.mode === "selected") {
            var names = job.names || [];
            args = ["archive-extract", job.path].concat(names);
        } else if (job.mode === "save-file") {
            args = ["archive-save-file", job.path, job.entry, job.dest];
        } else if (job.mode === "save-selected") {
            var chosenNames = job.names || [];
            args = ["archive-save", job.path, job.dest].concat(chosenNames);
        } else {
            return;
        }
        archive.busy = true;
        archive.extracting = true;
        archive.extractRequest += 1;
        var wanted = archive.extractRequest;
        Fs.progressOperation = I18n.t("progress.extracting");
        // The helper says how many files and bytes the unpacking has in
        // hand, so the count begins at nothing and fills as the work goes.
        Fs.progressCurrent = 0;
        Fs.progressTotal = 0;
        Fs.resetProgressItem();
        Fs.progressKind = "extract";
        // Where the archive stands, and where the unpacked files land, so
        // that this picture's words say as much as any other's.
        Fs.progressSourceDir = Fs.parentDirOf(job.path);
        if (job.mode === "to" || job.mode === "save-file"
                || job.mode === "save-selected") {
            Fs.progressDestination = job.dest || "";
        } else if (job.mode === "folder" || job.mode === "selected") {
            var folder = Fs.folderNameOf(job.path);
            Fs.progressDestination = Fs.progressSourceDir === "/"
                ? "/" + folder
                : Fs.progressSourceDir + "/" + folder;
        } else {
            Fs.progressDestination = Fs.progressSourceDir;
        }
        Fs.progressActive = true;
        // A newline closes the pipe when there is no password; without it
        // the helper would wait for words that are never written. The
        // files that are to be replaced follow it, one by one.
        var input = (password || "") + "\n";
        if (job.replaceChosen && job.replaceChosen.length > 0)
            input += job.replaceChosen.join(String.fromCharCode(0))
                + String.fromCharCode(0);
        Helper.execLong(args, function (res) {
            // The window was closed (or a new unpacking started) while
            // this one was on its way. Its answer is no longer wanted,
            // least of all its question for a password, and it must not
            // touch the flags of the unpacking that followed it.
            if (wanted !== archive.extractRequest)
                return;
            archive.extracting = false;
            Fs.progressActive = false;
            Fs.resetProgressItem();
            archive.busy = false;
            if (res && res.ok) {
                archive.takePasswordJob(job.origin || "main");
                archive.passwordErrorText = "";
                if (job.mode === "save-file" || job.mode === "save-selected") {
                    if (job.dropped)
                        Fs.notice("Extracted to " + (res.dest ? res.dest : job.dest || ""));
                    else
                        Fs.notice("Saved to " + (res.dest ? res.dest : job.dest || ""));
                }
                else if (job.mode === "folder" || job.mode === "selected")
                    Fs.notice(I18n.t("archive.extractedToFolder",
                        res.folder ? res.folder : res.dest ? res.dest : ""));
                else
                    Fs.notice(I18n.t("menu.extracted"));
                if (job.mode === "selected" || job.mode === "save-file"
                        || job.mode === "save-selected")
                    archive.clearSelection();
                Fs.refresh();
                return;
            }
            var message = res && res.error ? res.error : "unknown error";
            if (archive.asksForPassword(message)) {
                job.passwordFailed = !!password;
                archive.stashPasswordJob(job);
                archive.passwordErrorText = message;
                archive.passwordRequired(job.origin || "main");
                return;
            }
            archive.takePasswordJob(job.origin || "main");
            archive.passwordErrorText = "";
            Fs.error(I18n.t("menu.extractFailed") + ": " + message);
        }, false, input);
    }

    // Which files an unpacking here or into a chosen folder would meet
    // that are already there, so the user can be asked before anything
    // is written. A folder that is there is no obstacle: the files of
    // the archive simply land among its own.
    function checkExtractConflicts(job, password) {
        var args = [];
        if (job.mode === "save-file") {
            args = ["archive-save-file-conflicts", job.path, job.entry, job.dest];
        } else if (job.mode === "save-selected") {
            args = ["archive-save-conflicts", job.path, job.dest]
                .concat(job.names || []);
        } else {
            var dest = job.mode === "to" && job.dest && job.dest.length > 0
                ? job.dest : Fs.parentDirOf(job.path);
            job.dest = dest;
            args = ["archive-extract-conflicts", job.path, dest];
        }
        archive.busy = true;
        archive.extractRequest += 1;
        var wanted = archive.extractRequest;
        Helper.exec(args,
            function (res) {
                if (wanted !== archive.extractRequest) {
                    // A newer request owns the flags now; touching them
                    // here would hide its spinner or let a third request
                    // begin beside it.
                    return;
                }
                archive.busy = false;
                if (!res || !res.ok) {
                    var message = res && res.error ? res.error : "unknown error";
                    if (archive.asksForPassword(message)) {
                        // The retry begins again at runExtract, which
                        // asks about the files once more, this time
                        // with the password in hand.
                        job.passwordFailed = !!password;
                        archive.stashPasswordJob(job);
                        archive.passwordErrorText = message;
                        archive.passwordRequired(job.origin || "main");
                        return;
                    }
                    Fs.error(I18n.t("menu.extractFailed") + ": " + message);
                    return;
                }
                var conflicts = res.conflicts || [];
                if (conflicts.length === 0) {
                    // Nothing to replace: say so in the job, or
                    // runExtract would ask the same question again
                    // and again, never unpacking.
                    job.replaceChosen = [];
                    archive.runExtract(job, password);
                    return;
                }
                job.conflicts = conflicts;
                job.password = password;
                archive.stashOverwriteJob(job);
                archive.overwriteRequired(job.origin || "main");
            }, false, password || "\n");
    }

    // The password of the work that waits for one is given. The work is
    // begun again with the password. `origin` names the window that was
    // asked; without it the job in hand (pendingPasswordJob, the oldest
    // question still open) is the one that is retried.
    function retryPassword(password, origin) {
        var job = origin !== undefined && origin !== null
            ? archive.takePasswordJob(origin) : archive.pendingPasswordJob;
        if (!job || !password || password.length === 0)
            return;
        if (origin === undefined || origin === null) {
            archive.pendingPasswordJob = null;
            archive.passwordJobs = ({});
        }
        archive.passwordErrorText = "";
        if (job.mode === "open")
            archive.open(job.entry, password);
        else if (job.mode === "add" || job.mode === "rename"
                || job.mode === "delete")
            archive.runMutation(job, password);
        else
            archive.runExtract(job, password);
    }

    // The question for the password is let go.
    function cancelPassword(origin) {
        if (origin !== undefined && origin !== null) {
            archive.takePasswordJob(origin);
            return;
        }
        archive.pendingPasswordJob = null;
        archive.passwordJobs = ({});
        archive.passwordErrorText = "";
    }
}
