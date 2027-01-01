import QtQuick
import Quickshell
import "../lib"

pragma Singleton

// Filesystem state: current directory, entries, filtering, sorting, selection
// and every mutating operation. All writes go through the helper binary.
QtObject {
    id: fs

    signal changed()
    // The folders may have changed: a folder was made, renamed or removed,
    // also one that is only shown in the tree.
    signal treeChanged()
    signal error(string message)
    signal notice(string message)
    signal overwriteConfirmationRequested(string operation, var paths, string destination, var conflicts)
    signal locationChanged()
    // The row that was picked out after a listing, so the view can keep it
    // in sight without guessing it from the selection.
    signal selectionIndexRequested(int index)

    property string path: ""
    property var entries: []
    property var visible: []
    property var selected: []
    // A quick lookup of the selected paths. It is made anew whenever the
    // selection changes, so that a view with many rows does not search the
    // whole list for every row it draws.
    property var selectedLookup: ({})
    // What the selection holds: how many files, how many folders and how
    // big they are together. The folders that are picked out are counted
    // through, so that the folders in them are told of as well.
    property var selectionUsage: null
    readonly property int selectionFiles: selectionUsage ? selectionUsage.files : 0
    readonly property int selectionFolders: selectionUsage ? selectionUsage.folders : 0
    readonly property int selectionSize: selectionUsage ? selectionUsage.size : 0
    // The number of the counting that is running. Only the newest answer
    // is used, the older ones are of no account.
    property int usageQuestion: 0
    property Timer usageTimer: Timer {
        interval: 400
        onTriggered: {
            // The file of the program can be read again while it is being
            // put away, and then the answer is of no use.
            if (typeof fs.updateSelectionUsage === "function")
                fs.updateSelectionUsage();
        }
    }
    onSelectedChanged: {
        var map = Object.create(null);
        for (var i = 0; i < selected.length; i++)
            map[selected[i]] = true;
        selectedLookup = map;
        // The totals of the selection are counted anew, but not at once:
        // picking out many files one after the other must not start a walk
        // of the folders for every one of them.
        // An answer that is still on its way belongs to the old selection
        // and must not be shown for the new one, even before the debounce
        // timer starts the next lookup.
        usageQuestion++;
        selectionUsage = null;
        if (selected.length === 0)
            usageTimer.stop();
        else
            usageTimer.restart();
    }
    // The file that was picked out last. A range of files is taken from it
    // to the file that is picked out next.
    property string anchorPath: ""
    // The keys that were held when a drag of this program began. The key
    // of the control means a copy.
    property int dragModifiers: 0
    property string searchText: ""
    // "Find similar": the entry that is compared with, and the files of
    // this folder that are like it — pictures by their width and height,
    // videos and sound files by how long they run (and the shape of the
    // picture), every other file by size and the day it was changed.
    property bool similarSearch: false
    property var similarReference: null
    property bool filtering: false
    property bool filterPending: false
    onSearchTextChanged: {
        // Searching is a recursive helper call, so debounce typing instead of
        // starting one process per keystroke.
        if (path.length > 0)
            searchTimer.restart();
    }

    property Timer searchTimer: Timer {
        interval: 250
        onTriggered: fs.refresh()
    }
    property bool loading: false
    // The folder whose files are held in `entries`. When another folder is
    // being read the files that are shown are still the ones of the folder
    // that was left, they must not stand in the view of the new folder.
    property string entriesPath: ""
    // The files of the folder that is on the screen are not there yet: the
    // view waits for them instead of showing the folder that was left.
    readonly property bool loadingFolder: loading && entriesPath !== path
    property bool checkingChanges: false
    // The mark of the contents of the folder that is shown. It stays the
    // same as long as nothing in the folder changes.
    property string entryFingerprint: ""
    // The time of the last change of the folder that is shown.
    property string folderStamp: ""
    // How often the folder was looked at. Every fifth time all the files
    // are read, the other times only the folder itself.
    property int watchCount: 0
    property int listRequestToken: 0
    property var places: []
    property var mounts: []
    // The devices that are plugged in: the ones that are mounted and the
    // ones that are not. The ones that are not can be mounted, the ones
    // that are can be unmounted and taken out.
    property var devices: []
    // Mounts excluding system disks (/dev /boot /efi) so they are not shown
    // in the devices sidebar by default. The root mount is shown: it is the
    // drive the system lives on, and its free space matters.
    readonly property var userMounts: mounts.filter(function (m) {
        var p = String(m.path);
        return m.total > 0 && p !== "/dev" && !p.startsWith("/boot") && !p.startsWith("/efi");
    })
    property var history: []
    property int historyIndex: -1
    property var diskSpace: null
    property int diskSpaceRequestToken: 0
    property string clipboardAction: ""
    // The files that were copied or cut, they are pasted with the paste
    // action.
    property var clipboard: []
    property string clipboardMode: "copy"
    // Alt is held down right now. While it is, the tabs show the number
    // of the key that switches to them, in place of their close button.
    property bool altKeyHeld: false

    // Progress of a running batch operation (copy, move, delete, trash,
    // compress, unpack). The bar above the status bar shows it.
    property bool progressActive: false
    property int progressCurrent: 0
    property int progressTotal: 0
    property string progressOperation: ""
    property string progressKind: ""
    // The item that is being worked on right now, in bytes: the words of
    // the helper's progress lines. progressCurrent counts the items that
    // are done; these say how far the one in hand has come.
    property string progressName: ""
    // Where the work takes the item from and puts it, and the name of the
    // item itself. A delete has no destination, an unpacking has no folder
    // of its own to name.
    property string progressSourceDir: ""
    property string progressDestination: ""
    property string progressItemName: ""
    property string progressPhase: ""
    property real progressItemDone: 0
    property real progressItemTotal: 0
    property real progressSpeed: 0
    property real _progressBase: 0
    property real _progressLastAt: 0
    property real _progressLastCum: 0
    // How far the whole work has come: the items that are done, plus the
    // part of the item in hand.
    readonly property real progressFraction: {
        if (progressTotal <= 0)
            return 0;
        var part = progressItemTotal > 0
            ? Math.min(1, progressItemDone / progressItemTotal) : 0;
        return Math.max(0, Math.min(1, (progressCurrent + part) / progressTotal));
    }
    // The work of the helper's queue has a picture of its own, so that a
    // copy that runs for a long time and an unpacking do not share one
    // picture and mix their counts.
    property bool backgroundActive: false
    property bool backgroundRunning: false
    property int backgroundCurrent: 0
    property int backgroundTotal: 0
    property string backgroundOperation: ""
    property string backgroundKind: ""
    // The last finished copy, move or delete waits for Undo or Finish.
    property bool backgroundFinished: false
    property bool backgroundFinishedDuringWork: false
    property string backgroundFinishedId: ""
    property string backgroundFinishedKind: ""
    property int backgroundFinishedCount: 0
    property bool backgroundUndoAvailable: false
    property bool backgroundPaused: false
    property bool backgroundActionBusy: false
    property string backgroundName: ""
    property string backgroundSourceDir: ""
    property string backgroundDestination: ""
    property string backgroundItemName: ""
    property string backgroundPhase: ""
    property real backgroundItemDone: 0
    property real backgroundItemTotal: 0
    property real backgroundSpeed: 0
    property real _backgroundBase: 0
    property real _backgroundLastAt: 0
    property real _backgroundLastCum: 0
    readonly property real backgroundFraction: {
        if (backgroundTotal <= 0)
            return 0;
        var part = backgroundItemTotal > 0
            ? Math.min(1, backgroundItemDone / backgroundItemTotal) : 0;
        return Math.max(0, Math.min(1, (backgroundCurrent + part) / backgroundTotal));
    }
    // The jobs the helper has in hand and the ones that wait behind the one
    // in hand. Each is {id, kind, count}. The helper owns the queue; this is
    // a mirror of it, so that the window may close and open again and find
    // the work going on.
    property var operationQueue: []
    // The jobs that were done before this window was opened are history;
    // they are not told again.
    property bool _queueBaselineSeen: false
    property var _seenFinished: ({})
    // Items the helper reported done one by one, so that they can be
    // shown as they land and not only when their whole job is done.
    property bool _completedBaselineSeen: false
    property var _seenCompleted: ({})
    property string _backgroundKey: ""
    property int _idlePolls: 0

    function startQueueWatch() {
        _idlePolls = 0;
        Helper.startQueueWatch();
    }

    // A new job is given to the helper, which works through it on its own.
    // The window may close; the work goes on.
    function enqueueOperation(job) {
        var kind = job.kind;
        var destination = job.destination ? job.destination : "-";
        Helper.exec(["queue-add", kind, destination], function (res) {
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : I18n.t("op.cannotCheck"));
                return;
            }
            fs.startQueueWatch();
        }, false, JSON.stringify(job.paths || []));
        startQueueWatch();
    }

    // The user stops the work: the helper stops the job in hand and lets go
    // of the ones that wait. An unpacking that this window runs is stopped
    // as well.
    function cancelLocalOperation() {
        Helper.cancelTransfers();
        fs.progressActive = false;
        fs.resetProgressItem();
    }

    function cancelBackgroundOperation() {
        if (backgroundActionBusy)
            return;
        backgroundActionBusy = true;
        Helper.exec(["queue-cancel"], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not stop the operation");
                fs.startQueueWatch();
                return;
            }
            fs.clearFinishedBackground();
            fs.backgroundPaused = false;
            fs.operationQueue = [];
            fs.backgroundActive = false;
            fs.backgroundRunning = false;
            fs.resetBackgroundItem();
            fs.startQueueWatch();
        });
    }

    function pauseBackgroundOperation() {
        if (backgroundActionBusy || backgroundPaused || !backgroundActive
                || (backgroundFinished && !backgroundRunning))
            return;
        backgroundActionBusy = true;
        Helper.exec(["queue-pause"], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not pause the operation");
                return;
            }
            if (res.paused === true)
                fs.backgroundPaused = true;
            fs.startQueueWatch();
        }, false);
    }

    function resumeBackgroundOperation() {
        if (backgroundActionBusy || !backgroundPaused)
            return;
        backgroundActionBusy = true;
        Helper.exec(["queue-resume"], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not resume the operation");
                return;
            }
            fs.backgroundPaused = false;
            fs.startQueueWatch();
        }, false);
    }

    function cancelQueuedOperation(id) {
        if (backgroundActionBusy || !id)
            return;
        var wanted = String(id);
        backgroundActionBusy = true;
        var kept = [];
        for (var i = 0; i < fs.operationQueue.length; i++) {
            if (String(fs.operationQueue[i].id) !== wanted)
                kept.push(fs.operationQueue[i]);
        }
        fs.operationQueue = kept;
        Helper.exec(["queue-cancel-job", wanted], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not cancel the waiting operation");
            }
            fs.startQueueWatch();
        }, false);
    }

    function performQueuedOperation(id) {
        if (backgroundActionBusy || !id)
            return;
        var wanted = String(id);
        backgroundActionBusy = true;
        var kept = [];
        for (var i = 0; i < fs.operationQueue.length; i++) {
            if (String(fs.operationQueue[i].id) !== wanted)
                kept.push(fs.operationQueue[i]);
        }
        fs.operationQueue = kept;
        Helper.exec(["queue-perform", wanted], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok)
                fs.error(res && res.error ? res.error : "Could not perform the waiting operation");
            fs.startQueueWatch();
        }, false);
    }

    function moveQueuedOperation(from, to) {
        var list = fs.operationQueue.slice();
        if (from < 0 || from >= list.length || to < 0 || to >= list.length
                || from === to)
            return;
        var moved = list.splice(from, 1)[0];
        list.splice(to, 0, moved);
        fs.operationQueue = list;
        var ids = [];
        for (var i = 0; i < list.length; i++)
            ids.push(String(list[i].id));
        Helper.exec(["queue-reorder"].concat(ids), function (res) {
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not reorder the waiting operations");
            }
            fs.startQueueWatch();
        }, false);
    }

    function clearFinishedBackground() {
        backgroundFinished = false;
        backgroundFinishedDuringWork = false;
        backgroundFinishedId = "";
        backgroundFinishedKind = "";
        backgroundFinishedCount = 0;
        backgroundUndoAvailable = false;
    }

    // The finished copy, move or delete is kept a little longer so that
    // its old files are still there for Undo. Finish lets them go and
    // clears the bar.
    function finishBackgroundOperation() {
        if (backgroundActionBusy)
            return;
        if (!backgroundFinished || backgroundFinishedId.length === 0) {
            if (!backgroundRunning) {
                backgroundActive = false;
                resetBackgroundItem();
            }
            return;
        }
        backgroundActionBusy = true;
        var id = backgroundFinishedId;
        Helper.exec(["queue-finish", id], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not finish the operation");
                return;
            }
            fs.clearFinishedBackground();
            if (fs.backgroundRunning) {
                fs.startQueueWatch();
                return;
            }
            fs.backgroundActive = false;
            fs.resetBackgroundItem();
        }, false);
    }

    function undoBackgroundOperation() {
        if (backgroundActionBusy || !backgroundFinished
                || !backgroundUndoAvailable || backgroundFinishedId.length === 0)
            return;
        backgroundActionBusy = true;
        var id = backgroundFinishedId;
        var kind = backgroundFinishedKind;
        Helper.exec(["queue-undo", id], function (res) {
            fs.backgroundActionBusy = false;
            if (!res || !res.ok) {
                fs.error(res && res.error ? res.error : "Could not undo the operation");
                return;
            }
            fs.clearFinishedBackground();
            if (!fs.backgroundRunning) {
                fs.backgroundActive = false;
                fs.resetBackgroundItem();
            } else {
                fs.startQueueWatch();
            }
            fs.notice(kind === "copy" ? "Copy undone"
                : kind === "move" ? "Move undone" : "Delete undone");
            fs.refresh();
            fs.treeChanged();
        }, false);
    }

    function cancelOperations() {
        fs.cancelLocalOperation();
        fs.cancelBackgroundOperation();
    }

    function updateProgressSpeed() {
        var now = Date.now();
        var cumulative = fs._progressBase + fs.progressItemDone;
        if (fs._progressLastAt > 0 && now > fs._progressLastAt
                && cumulative >= fs._progressLastCum) {
            var instant = (cumulative - fs._progressLastCum) * 1000
                / (now - fs._progressLastAt);
            fs.progressSpeed = fs.progressSpeed > 0
                ? fs.progressSpeed * 0.6 + instant * 0.4 : instant;
        }
        fs._progressLastAt = now;
        fs._progressLastCum = cumulative;
    }

    function updateBackgroundSpeed() {
        var now = Date.now();
        var cumulative = fs._backgroundBase + fs.backgroundItemDone;
        if (fs._backgroundLastAt > 0 && now > fs._backgroundLastAt
                && cumulative >= fs._backgroundLastCum) {
            var instant = (cumulative - fs._backgroundLastCum) * 1000
                / (now - fs._backgroundLastAt);
            fs.backgroundSpeed = fs.backgroundSpeed > 0
                ? fs.backgroundSpeed * 0.6 + instant * 0.4 : instant;
        }
        fs._backgroundLastAt = now;
        fs._backgroundLastCum = cumulative;
    }

    // The folder that holds a path, and the name a folder for an archive
    // gets: the same words the helper uses, so that the progress window of
    // an unpacking or a packing can say where the work comes from and
    // where it goes, like every other picture.
    function parentDirOf(path) {
        return splitPath(path).dir;
    }

    function folderNameOf(path) {
        var name = splitPath(path).name;
        // A numbered volume of a split archive packs under the name of
        // the archive inside it: photos.zip.001 is "photos.zip".
        var volume = name.match(/\.(zip|7z|rar|tar(\.(gz|bz2|xz))?|tgz|tbz2|txz)\.\d{1,3}$/i);
        if (volume)
            name = name.substring(0, name.length - volume[0].length
                + volume[0].lastIndexOf("."));
        var lower = name.toLowerCase();
        var endings = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz"];
        for (var i = 0; i < endings.length; i++) {
            if (lower.endsWith(endings[i])) {
                var head = name.substring(0, name.length - endings[i].length);
                while (head.endsWith("."))
                    head = head.substring(0, head.length - 1);
                return head.length > 0 ? head : "archive";
            }
        }
        var cut = name.lastIndexOf(".");
        if (cut > 0 && cut < name.length - 1) {
            var head2 = name.substring(0, cut);
            var tail = name.substring(cut + 1);
            if (tail.toLowerCase() === "rar") {
                var lowerHead = head2.toLowerCase();
                var start = lowerHead.length;
                while (start > 0 && lowerHead.charAt(start - 1) >= "0"
                        && lowerHead.charAt(start - 1) <= "9")
                    start--;
                if (start < lowerHead.length && lowerHead.substring(start - 4, start) === "part"
                        && start > 4)
                    return head2.substring(0, start - 4);
            }
            return head2;
        }
        return name;
    }

    // The folder and the name of a file in a path: the words of the progress
    // window tell them apart, so that a long folder does not hide the name.
    function splitPath(path) {
        var text = String(path ? path : "");
        var cut = text.lastIndexOf("/");
        if (cut < 0)
            return { dir: "", name: text };
        return {
            dir: cut === 0 ? "/" : text.substring(0, cut),
            name: text.substring(cut + 1)
        };
    }

    function resetProgressItem() {
        progressKind = "";
        progressName = "";
        progressSourceDir = "";
        progressDestination = "";
        progressItemName = "";
        progressPhase = "";
        progressItemDone = 0;
        progressItemTotal = 0;
        progressSpeed = 0;
        _progressBase = 0;
        _progressLastAt = 0;
        _progressLastCum = 0;
    }

    function resetBackgroundItem() {
        backgroundOperation = "";
        backgroundName = "";
        backgroundSourceDir = "";
        backgroundDestination = "";
        backgroundItemName = "";
        backgroundPhase = "";
        backgroundItemDone = 0;
        backgroundItemTotal = 0;
        backgroundSpeed = 0;
        backgroundCurrent = 0;
        backgroundTotal = 0;
        backgroundKind = "";
        backgroundPaused = false;
        clearFinishedBackground();
        backgroundRunning = false;
        backgroundActionBusy = false;
        _backgroundBase = 0;
        _backgroundLastAt = 0;
        _backgroundLastCum = 0;
        _backgroundKey = "";
    }

    // The helper's progress lines land here. A QtObject holds no child
    // objects, so the signals are connected by hand.
    Component.onCompleted: {
        Helper.progressDetail.connect(function (detail) {
            fs.applyProgressDetail(detail);
        });
        Helper.queueStatus.connect(function (status) {
            fs.applyQueueStatus(status);
        });
        fs.startQueueWatch();
        // Work that still waits from the last time (after a restart, say)
        // is taken up again.
        Helper.exec(["queue-ensure"], null, true);
    }

    function applyProgressDetail(detail) {
        if (!fs.progressActive || !detail)
            return;
        var phase = detail.phase ? String(detail.phase) : "";
        if (phase !== "" && phase !== fs.progressPhase) {
            // A new phase of the same item (a move first copies, then
            // removes): the bytes of the phase that is done stay in the
            // count the speed is measured on.
            if (fs.progressPhase !== "")
                fs._progressBase += fs.progressItemTotal;
            fs.progressPhase = phase;
            fs._progressLastAt = 0;
            fs._progressLastCum = fs._progressBase;
            fs.progressSpeed = 0;
        }
        fs.progressItemDone = Number(detail.done) || 0;
        fs.progressItemTotal = Number(detail.total) || 0;
        fs.progressName = detail.current ? String(detail.current) : "";
        fs.progressItemName = fs.splitPath(fs.progressName).name;
        // An unpacking counts files of its own; the other work counts
        // them where it was begun.
        if (detail.files_total !== undefined) {
            fs.progressCurrent = Number(detail.files_done) || 0;
            fs.progressTotal = Number(detail.files_total) || 0;
        }
        fs.updateProgressSpeed();
    }

    // The state of the helper's queue. The window only reads it; the work
    // itself does not live here and is not stopped when the window closes.
    function applyQueueStatus(status) {
        if (!status)
            return;
        var waiting = status.queue || [];
        operationQueue = waiting.slice();
        var finished = status.finished || [];
        // Forget the jobs and items the helper no longer reports, so
        // the seen-sets do not grow with every job the program ever
        // ran. A job that is still going keeps its finished items.
        var liveFinished = Object.create(null);
        for (var f0 = 0; f0 < finished.length; f0++)
            liveFinished[String(finished[f0].id)] = true;
        for (var q0 = 0; q0 < waiting.length; q0++)
            liveFinished[String(waiting[q0].id)] = true;
        var prunedFinished = Object.create(null);
        for (var pf in _seenFinished) {
            if (liveFinished[pf])
                prunedFinished[pf] = true;
        }
        _seenFinished = prunedFinished;
        if (!_queueBaselineSeen) {
            _queueBaselineSeen = true;
            for (var b = 0; b < finished.length; b++)
                _seenFinished[String(finished[b].id)] = true;
        } else {
            for (var i = 0; i < finished.length; i++) {
                var job = finished[i];
                var id = String(job.id);
                if (_seenFinished[id])
                    continue;
                _seenFinished[id] = true;
                fs.applyFinishedJob(job, status.running === true);
            }
        }
        // Items that finished while their job goes on: show them at once.
        // A moved or deleted item leaves the selection and the clipboard
        // as soon as it is gone, exactly as applyFinishedJob does for a
        // whole job at its end.
        var completed = status.completed || [];
        // Forget completed items of jobs the helper lists no longer.
        var liveCompleted = Object.create(null);
        for (var c0 = 0; c0 < completed.length; c0++)
            liveCompleted[String(completed[c0].jobId) + ":" + completed[c0].index] = true;
        var prunedCompleted = Object.create(null);
        for (var pc in _seenCompleted) {
            if (liveCompleted[pc])
                prunedCompleted[pc] = true;
        }
        _seenCompleted = prunedCompleted;
        if (!_completedBaselineSeen) {
            _completedBaselineSeen = true;
            for (var c = 0; c < completed.length; c++)
                _seenCompleted[String(completed[c].jobId) + ":" + completed[c].index] = true;
        } else {
            var landed = [];
            var gone = [];
            for (var d = 0; d < completed.length; d++) {
                var itemKey = String(completed[d].jobId) + ":" + completed[d].index;
                if (_seenCompleted[itemKey])
                    continue;
                _seenCompleted[itemKey] = true;
                var landedPath = String(completed[d].path);
                landed.push(landedPath);
                if (String(completed[d].kind || "") !== "copy")
                    gone.push(landedPath);
            }
            if (landed.length > 0) {
                // A copy leaves its source in place, so the source stays
                // selected and stays on the clipboard for another paste.
                if (gone.length > 0)
                    forgetFromClipboard(gone);
                var hereNow = fs.path;
                var leftNow = [];
                var dropped = false;
                for (var s2 = 0; s2 < fs.selected.length; s2++) {
                    var selPath = String(fs.selected[s2]);
                    var cut2 = selPath.lastIndexOf("/");
                    var parent2 = cut2 > 0 ? selPath.slice(0, cut2) : "/";
                    if (parent2 === hereNow && gone.indexOf(selPath) !== -1) {
                        dropped = true;
                        continue;
                    }
                    leftNow.push(fs.selected[s2]);
                }
                if (dropped)
                    fs.selected = leftNow;
                fs.refresh();
                fs.treeChanged();
            }
        }
        var hasActiveWork = status.running || waiting.length > 0;
        backgroundRunning = status.running === true;
        backgroundPaused = status.paused === true && hasActiveWork;
        if (hasActiveWork && backgroundFinished && !backgroundFinishedDuringWork) {
            // A new operation takes the place of an older finished one that
            // was waiting while no other work was active. Its leftovers are
            // no longer needed for Undo. A job that finished beside active
            // work keeps its Finish and Undo buttons.
            var previousFinished = backgroundFinishedId;
            clearFinishedBackground();
            if (previousFinished.length > 0)
                Helper.exec(["queue-finish", previousFinished], null, true);
        }
        if (status.running) {
            _idlePolls = 0;
            backgroundActive = true;
            var kind = String(status.kind || "");
            // Several jobs can run at the same time when they work on
            // different drives. Their counts come added up from the
            // helper; the words name the work in hand, or say plainly
            // that several run at once.
            var act = status.active || [];
            var kindsDiffer = false;
            for (var a = 1; a < act.length; a++) {
                if (String(act[a].kind || "") !== kind)
                    kindsDiffer = true;
            }
            if (act.length > 1 || kindsDiffer) {
                backgroundOperation = I18n.t("progress.parallel");
                backgroundKind = "";
            } else {
                backgroundOperation = kind === "move" ? I18n.t("progress.moving")
                    : kind === "copy" ? I18n.t("progress.copying")
                    : kind === "trash" ? I18n.t("progress.trashing")
                    : I18n.t("progress.deleting");
                backgroundKind = kind;
            }
            var filesDone = Number(status.filesDone) || 0;
            backgroundCurrent = filesDone;
            backgroundTotal = Number(status.filesTotal) || 0;
            // A new file begins with its own count of bytes, and a move
            // starts a second phase on the same file.
            var key = act.length > 0
                ? act.map(function (job) { return String(job.jobId || ""); }).join("|")
                    + ":" + filesDone
                : String(status.jobId || "") + ":" + filesDone;
            if (key !== _backgroundKey) {
                _backgroundKey = key;
                backgroundPhase = "";
                _backgroundBase = 0;
                _backgroundLastAt = 0;
                _backgroundLastCum = 0;
                backgroundSpeed = 0;
            }
            var phase = status.phase ? String(status.phase) : "";
            if (phase !== backgroundPhase) {
                if (backgroundPhase !== "")
                    _backgroundBase += backgroundItemTotal;
                backgroundPhase = phase;
                _backgroundLastAt = 0;
                _backgroundLastCum = _backgroundBase;
                backgroundSpeed = 0;
            }
            backgroundItemDone = Number(status.bytesDone) || 0;
            backgroundItemTotal = Number(status.bytesTotal) || 0;
            backgroundName = status.current ? String(status.current) : "";
            var source = fs.splitPath(backgroundName);
            backgroundSourceDir = source.dir;
            backgroundItemName = source.name;
            // A delete and a move to the trash have no folder that they
            // put the item into.
            backgroundDestination = status.destination ? String(status.destination) : "";
            fs.updateBackgroundSpeed();
        } else {
            _backgroundKey = "";
            if (waiting.length > 0) {
                // The helper has jobs waiting but has not begun them yet.
                // Show the queued work instead of an empty spot until the
                // running state arrives. This also covers the moment right
                // after adding a job and a short job that finishes between
                // two readings.
                _idlePolls = 0;
                backgroundActive = true;
                var kindsDiffer = false;
                var firstKind = String(waiting[0].kind || "");
                var waitingTotal = 0;
                for (var w = 0; w < waiting.length; w++) {
                    if (String(waiting[w].kind || "") !== firstKind)
                        kindsDiffer = true;
                    waitingTotal += Number(waiting[w].count) || 0;
                }
                if (kindsDiffer) {
                    backgroundOperation = I18n.t("progress.parallel");
                    backgroundKind = "";
                } else {
                    backgroundOperation = firstKind === "move" ? I18n.t("progress.moving")
                        : firstKind === "copy" ? I18n.t("progress.copying")
                        : firstKind === "trash" ? I18n.t("progress.trashing")
                        : I18n.t("progress.deleting");
                    backgroundKind = firstKind;
                }
                backgroundCurrent = 0;
                backgroundTotal = waitingTotal;
                backgroundName = "";
                backgroundSourceDir = "";
                backgroundDestination = "";
                backgroundItemName = "";
                backgroundPhase = "";
                backgroundItemDone = 0;
                backgroundItemTotal = 0;
                backgroundSpeed = 0;
                _backgroundBase = 0;
                _backgroundLastAt = 0;
                _backgroundLastCum = 0;
            } else if (backgroundFinished) {
                // The done job stands in the bar until Undo or Finish.
                _idlePolls = 0;
                backgroundActive = true;
                backgroundKind = backgroundFinishedKind;
                backgroundOperation = backgroundFinishedKind === "move"
                    ? I18n.t("progress.moving")
                    : backgroundFinishedKind === "copy" ? I18n.t("progress.copying")
                    : I18n.t("progress.deleting");
                backgroundCurrent = backgroundFinishedCount;
                backgroundTotal = backgroundFinishedCount;
                backgroundName = "";
                backgroundSourceDir = "";
                backgroundDestination = "";
                backgroundItemName = "";
                backgroundPhase = "";
                backgroundItemDone = 0;
                backgroundItemTotal = 0;
                backgroundSpeed = 0;
                _backgroundBase = 0;
                _backgroundLastAt = 0;
                _backgroundLastCum = 0;
                _backgroundKey = "";
                Helper.stopQueueWatch();
            } else if (backgroundActive) {
                _idlePolls = 0;
                backgroundActive = false;
                resetBackgroundItem();
            } else {
                _idlePolls = _idlePolls + 1;
                if (_idlePolls >= 4)
                    Helper.stopQueueWatch();
            }
        }
    }

    // A job of the helper is done. The files are told to the user and the
    // folder is read anew, also when this window was closed while it ran.
    function applyFinishedJob(job, duringActive) {
        var paths = job.paths || [];
        var count = paths.length;
        var kind = String(job.kind || "");
        var failed = Number(job.failed) || 0;
        var finishedId = String(job.id || "");
        // A copy keeps its sources, so they stay selected and on the
        // clipboard; moved and deleted paths leave both.
        if (kind !== "copy")
            forgetFromClipboard(paths);
        var here = fs.path;
        var touched = false;
        for (var i = 0; i < paths.length; i++) {
            var p = String(paths[i]);
            var cut = p.lastIndexOf("/");
            var parent = cut > 0 ? p.slice(0, cut) : "/";
            if (parent === here)
                touched = true;
        }
        if (touched && kind !== "copy") {
            var left = [];
            for (var s = 0; s < fs.selected.length; s++) {
                if (paths.indexOf(fs.selected[s]) === -1)
                    left.push(fs.selected[s]);
            }
            fs.selected = left;
        }
        if (failed === 0 && (kind === "copy" || kind === "move" || kind === "delete")) {
            if (backgroundFinished && backgroundFinishedId.length > 0
                    && backgroundFinishedId !== finishedId)
                Helper.exec(["queue-finish", backgroundFinishedId], null, true);
            clearFinishedBackground();
            backgroundFinished = true;
            backgroundFinishedDuringWork = duringActive === true;
            backgroundFinishedId = finishedId;
            backgroundFinishedKind = kind;
            backgroundFinishedCount = count;
            backgroundUndoAvailable = finishedId.length > 0;
        } else if (kind === "copy" || kind === "move" || kind === "delete") {
            // A partly failed job keeps no Undo; let go of its backups.
            if (finishedId.length > 0)
                Helper.exec(["queue-finish", finishedId], null, true);
        }
        if (failed > 0) {
            // Files that could not be trashed or deleted for want of
            // permission are tried once more through the helper queue,
            // where the administrator password is asked for (and the
            // path is then removed with it).
            if ((kind === "trash" || kind === "delete")
                    && (job.failedPaths || []).length > 0
                    && Helper.permissionDenied({ "ok": false, "error": job.error })) {
                fs.retryProtectedWithSudo(kind, job.failedPaths);
                return;
            }
            var why = job.error ? String(job.error) : "";
            if (why === "") {
                why = kind === "copy" ? I18n.t("op.cannotCopy")
                    : kind === "move" ? I18n.t("op.cannotMove")
                    : kind === "trash" ? I18n.t("op.cannotTrash")
                    : I18n.t("op.cannotDelete");
            }
            fs.error(failed === 1 ? why : why + " (" + failed + ")");
        } else if (kind === "copy") {
            fs.notice(I18n.t("op.copied", job.destination));
        } else if (kind === "move") {
            fs.notice(I18n.t("op.moved", job.destination));
        } else if (kind === "trash") {
            fs.notice(count === 1 ? I18n.t("op.trashed") : I18n.t("op.trashedMany", count));
        } else if (kind === "delete") {
            fs.notice(count === 1 ? I18n.t("op.deleted") : I18n.t("op.deletedMany", count));
        }
        fs.refresh();
        fs.treeChanged();
    }

    // The paths a background trashing or deleting could not reach for
    // want of permission, tried again one by one through the helper
    // command queue: the first path that is turned away asks for the
    // administrator password there, and the password then covers the
    // rest. The chain stops at the first path that still fails, so
    // the question is asked at most once.
    function retryProtectedWithSudo(kind, list) {
        var paths = (list || []).slice();
        var at = 0;
        var failure = "";
        var step = function () {
            if (at >= paths.length || failure.length > 0) {
                if (failure.length > 0) {
                    fs.error(failure);
                } else if (kind === "trash") {
                    fs.notice(paths.length === 1
                        ? I18n.t("op.trashed") : I18n.t("op.trashedMany", paths.length));
                } else {
                    fs.notice(paths.length === 1
                        ? I18n.t("op.deleted") : I18n.t("op.deletedMany", paths.length));
                }
                fs.refresh();
                fs.treeChanged();
                return;
            }
            var path = paths[at];
            at += 1;
            Helper.exec([kind, path], function (res) {
                if (!res || !res.ok) {
                    failure = res && res.error ? String(res.error)
                        : I18n.t(kind === "trash" ? "op.cannotTrash" : "op.cannotDelete");
                }
                step();
            });
        };
        step();
    }

    property Timer directoryWatch: Timer {
        interval: 2000
        repeat: true
        // Imperatively assigning `running` would destroy this binding, so
        // search state is read here instead (the check itself also skips
        // while a search is active).
        running: fs.path.length > 0 && !Config.showSettings
            && fs.searchText.trim().length === 0 && !fs.similarSearch
        onTriggered: {
            if (fs.searchText.trim().length === 0 && !fs.similarSearch)
                fs.checkForChanges();
        }
    }

    function checkForChanges() {
        if (!path || loading || checkingChanges)
            return;
        if (searchText.trim().length > 0 || similarSearch)
            return;
        checkingChanges = true;
        var target = path;
        watchCount++;
        // Every now and then all the files of the folder are looked at, so
        // that a file that grows is seen too. The other times only the
        // folder itself is looked at: its time changes when a file is added
        // or removed, and that is much cheaper than reading every file.
        if (watchCount % 5 === 0) {
            Helper.exec(["fingerprint", target], function (res) {
                if (target !== path || !res || !res.ok) {
                    checkingChanges = false;
                    return;
                }
                var mark = res.fingerprint || "";
                if (mark === entryFingerprint) {
                    checkingChanges = false;
                    return;
                }
                readFolder(target);
            }, true);
            return;
        }
        Helper.exec(["stamp", target], function (res) {
            if (target !== path || !res || !res.ok) {
                checkingChanges = false;
                return;
            }
            var stamp = res.stamp || "";
            if (stamp === folderStamp) {
                checkingChanges = false;
                return;
            }
            readFolder(target);
        }, true);
    }

    // Read the whole folder and show it.
    function readFolder(target) {
        Helper.exec(["list", target], function (res) {
            checkingChanges = false;
            if (target !== path || !res || !res.ok)
                return;
            // A search that began while the folder was being read is not
            // replaced by the plain list of its top level.
            if (searchText.trim().length > 0 || similarSearch)
                return;
            entries = res.entries || [];
            entriesPath = target;
            entryFingerprint = res.fingerprint || "";
            folderStamp = res.stamp || folderStamp;
            // A map without a prototype, so that a file called "toString"
            // or "constructor" is not taken for one of the keys of the
            // object itself.
            var seen = Object.create(null);
            for (var j = 0; j < entries.length; j++)
                seen[entries[j].path] = true;
            var existing = [];
            for (var i = 0; i < selected.length; i++) {
                if (seen[selected[i]])
                    existing.push(selected[i]);
            }
            selected = existing;
            applyFilter();
        }, true);
    }

    // The longest piece of a pattern that is plain text. The helper looks for
    // that text while it walks the tree and the pattern itself is checked
    // afterwards, so a pattern is found in the whole tree and not only in the
    // first entries of it. The piece must be one that every match is
    // guaranteed to contain: "cat" is not in "dog", and "colou" is not in
    // "color", so a piece from one side of an alternation or behind an
    // optional sign does not count. A pattern without any such piece (".*"
    // for example) has none and the helper is asked for every entry.
    function literalRunOf(pattern) {
        var runs = [];
        var current = "";
        var depth = 0;
        var i = 0;
        function flush() {
            if (depth === 0 && current.length > 0)
                runs.push(current);
            current = "";
        }
        while (i < pattern.length) {
            var c = pattern.charAt(i);
            if (c === "\\") {
                // An escaped sign stands for itself. An escaped letter such
                // as \d stands for a class of letters, a back reference for
                // what came before, and \x, \u and the like for one letter
                // that is not written here: none of them is plain text, so
                // the piece ends there.
                var next = pattern.charAt(i + 1);
                i += 2;
                if (next.length === 0)
                    break;
                if ("dDwWsSbBpPxuUnrtfv0ck0123456789".indexOf(next) !== -1)
                    flush();
                else if (depth === 0)
                    current += next;
                continue;
            }
            if (c === "[") {
                // A class of characters, up to its unescaped end.
                flush();
                i++;
                while (i < pattern.length && pattern.charAt(i) !== "]")
                    i += pattern.charAt(i) === "\\" ? 2 : 1;
                i++;
                continue;
            }
            if (c === "|")
                return "";
            if (c === "(") {
                // What stands in brackets may be repeated or left out as a
                // whole, so its text is not promised either.
                flush();
                depth++;
                i++;
                continue;
            }
            if (c === ")") {
                flush();
                if (depth > 0)
                    depth--;
                i++;
                continue;
            }
            if (c === "*" || c === "?") {
                // The sign before this one may be missing, so it is not
                // part of the promised piece.
                if (depth === 0 && current.length > 0)
                    current = current.substring(0, current.length - 1);
                flush();
                i++;
                continue;
            }
            if (c === "+") {
                // The sign before this one stands at least once, but what
                // follows it is not next to it in the name.
                flush();
                i++;
                continue;
            }
            if (c === "{") {
                // A counted repetition {m,n}: with m above zero the sign
                // before it stands that many times, with m at zero it may
                // be missing. A brace that is no repetition is plain text.
                var j = i + 1;
                var minText = "";
                while (j < pattern.length && pattern.charAt(j) >= "0" && pattern.charAt(j) <= "9") {
                    minText += pattern.charAt(j);
                    j++;
                }
                var counted = minText.length > 0;
                if (counted && pattern.charAt(j) === ",") {
                    j++;
                    while (j < pattern.length && pattern.charAt(j) >= "0" && pattern.charAt(j) <= "9")
                        j++;
                }
                counted = counted && pattern.charAt(j) === "}";
                if (counted) {
                    if (depth === 0 && parseInt(minText, 10) === 0 && current.length > 0)
                        current = current.substring(0, current.length - 1);
                    flush();
                    i = j + 1;
                } else {
                    if (depth === 0)
                        current += c;
                    i++;
                }
                continue;
            }
            if (c === "." || c === "^" || c === "$") {
                flush();
                i++;
                continue;
            }
            if (depth === 0)
                current += c;
            i++;
        }
        flush();
        var best = "";
        for (var k = 0; k < runs.length; k++)
            if (runs[k].length > best.length)
                best = runs[k];
        return best;
    }

    // ------------------------------------------------------------- loading
    function refresh() {
        if (!path || path.trim().length === 0)
            return;
        if (searchText.trim().length === 0)
            loadPlaces();
        // Do not drop a refresh while another request is running: the token
        // makes older responses harmless and the newest request still runs.
        loading = true;
        var target = path;
        var token = ++listRequestToken;
        var query = searchText.trim();
        // A search for similar files stays in this folder: the plain
        // listing of the folder is read and the entries are compared by
        // their numbers in applyFilter(), so every file of the folder is
        // looked at, not only the first ones a tree walk would bring.
        var useRecursive = query.length > 0 && Config.searchSubfolders;
        // A plain text is matched in the helper while the tree is walked, so
        // matches in the sub-folders are found however deep they lie and
        // however many files the tree holds. A regular expression is looked
        // for by its plainest piece in the helper as well, and the pattern
        // itself is checked in the interface afterwards. A pattern without
        // plain text asks the helper for every entry, and the two toggles
        // tell the helper whether folders or files are wanted.
        var args;
        if (useRecursive) {
            var run = Config.searchRegex ? fs.literalRunOf(query) : "";
            var needle = Config.searchRegex ? run : query;
            args = ["search", target, needle, "5000",
                Config.searchFolders ? "1" : "0",
                Config.searchFiles ? "1" : "0"];
        } else {
            args = ["list", target];
        }
        // A search that walks a whole tree may take a good while. It gets
        // a queue of its own in the helper so that it does not hold up the
        // listing of a folder, and a search that is not wanted any more is
        // stopped, the newest one is the only one that counts.
        var answer = function (res) {
            if (token !== listRequestToken || target !== path)
                return;
            loading = false;
            if (!res || !res.ok) {
                var message = res && res.error ? res.error : "could not read " + target;
                // The remembered folder may be gone; fall back to the home
                // directory instead of leaving an empty window.
                if (message.indexOf("No such file") !== -1 && target !== homeDir()) {
                    navigate(homeDir(), false);
                    return;
                }
                selectAfterLoad = "";
                selectIndexAfterLoad = -1;
                selectPathsAfterLoad = null;
                selectAnchorAfterLoad = "";
                // The files of the folder that was left must not be shown as
                // if they were the files of this one, not even when the
                // failed folder is the one the entries belong to: this
                // folder could not be read, so its listing is not shown.
                entriesPath = "";
                entries = [];
                entryFingerprint = "";
                folderStamp = "";
                error(message);
                applyFilter();
                return;
            }
            // Tell the user when the search had to stop early.
            if (res.truncated)
                notice(I18n.t("search.truncated", 5000));
            entries = res.entries || [];
            entriesPath = target;
            entryFingerprint = res.fingerprint || "";
            folderStamp = res.stamp || "";
            if (selectAfterLoad.length > 0) {
                var wanted = selectAfterLoad;
                selectAfterLoad = "";
                for (var k = 0; k < entries.length; k++) {
                    if (entries[k].path === wanted) {
                        selected = [wanted];
                        break;
                    }
                }
            }
            // A tab that is shown again picks out the files that were picked
            // out in it. Only the files that are still there are picked out.
            if (selectPathsAfterLoad !== null) {
                var restorePaths = selectPathsAfterLoad;
                var restoreAnchor = selectAnchorAfterLoad;
                selectPathsAfterLoad = null;
                selectAnchorAfterLoad = "";
                // The files that are still there are looked up in one walk,
                // not once for every file that was picked out.
                var present = Object.create(null);
                for (var e = 0; e < entries.length; e++)
                    present[entries[e].path] = true;
                var kept = [];
                for (var w = 0; w < restorePaths.length; w++) {
                    if (present[restorePaths[w]])
                        kept.push(restorePaths[w]);
                }
                selected = kept;
                // The file a range of files begins from is only kept when it
                // is still there.
                anchorPath = restoreAnchor.length > 0 && indexOfPath(entries, restoreAnchor) !== -1
                    ? restoreAnchor : "";
            }
            applyFilter();
        };
        if (useRecursive)
            Helper.execSearch(args, answer, true);
        else {
            // A search that is still walking the tree is of no use now.
            Helper.stopSearch();
            Helper.exec(args, answer, true);
        }
    }

    function homeDir() {
        return env("HOME");
    }

    function env(name) {
        try {
            return Quickshell.env(name) || "";
        } catch (e) {
            return "";
        }
    }

    property Timer mountsTimer: Timer {
        interval: 5000
        repeat: true
        running: !Config.showSettings
        onTriggered: Fs.loadPlaces()
    }

    property bool _placesLoading: false
    property bool _placesQueued: false

    // Whether a folder lies on a mount, at the mount folder itself or in
    // one of the folders below it.
    function pathUnderMount(target, mountPoint) {
        var folder = String(target || "");
        var mount = String(mountPoint || "");
        if (folder.length === 0 || mount.length === 0)
            return false;
        while (mount.length > 1 && mount.charAt(mount.length - 1) === "/")
            mount = mount.substring(0, mount.length - 1);
        if (mount === "/")
            return folder.charAt(0) === "/";
        return folder === mount || folder.indexOf(mount + "/") === 0;
    }

    // Places, mounts and devices are read together, one round at a
    // time: the five-second poll and the refreshes ask together, so a
    // second ask while one runs is taken up when it ends instead of
    // queueing three more jobs behind it.
    function loadPlaces() {
        if (_placesLoading) {
            _placesQueued = true;
            return;
        }
        _placesLoading = true;
        _placesQueued = false;
        var previousMounts = mounts || [];
        var done = 0;
        function settled() {
            done += 1;
            if (done < 3)
                return;
            _placesLoading = false;
            if (_placesQueued)
                loadPlaces();
        }
        Helper.exec(["places"], function (res) {
            if (res && res.ok)
                places = res.places || [];
            settled();
        }, true);
        Helper.exec(["mounts"], function (res) {
            if (res && res.ok) {
                var nextMounts = res.mounts || [];
                var shownPath = path;
                var lostMount = false;
                // Leave a folder whose drive went away, whether it was
                // unmounted here or by another program.
                if (shownPath.length > 0) {
                    for (var i = 0; i < previousMounts.length && !lostMount; i++) {
                        var oldPath = String(previousMounts[i].path || "");
                        if (oldPath.length === 0 || oldPath === "/")
                            continue;
                        var present = false;
                        for (var j = 0; j < nextMounts.length; j++) {
                            if (String(nextMounts[j].path || "") === oldPath) {
                                present = true;
                                break;
                            }
                        }
                        if (!present && pathUnderMount(shownPath, oldPath))
                            lostMount = true;
                    }
                }
                mounts = nextMounts;
                if (lostMount && path === shownPath) {
                    var home = homeDir();
                    if (home.length > 0)
                        navigate(home, false);
                }
            }
            settled();
        }, true);
        Helper.exec(["devices"], function (res) {
            if (res && res.ok)
                devices = res.devices || [];
            settled();
        }, true);
    }

    // Mount a device. The disk manager of the desktop does the work, so
    // that the rules of the system are kept.
    function mountDevice(device) {
        Helper.exec(["mount", String(device || "")], function (res) {
            if (!res || !res.ok) {
                error(res && res.error ? res.error : I18n.t("op.cannotMount"));
                return;
            }
            notice(I18n.t("op.mounted", res.path ? res.path : String(device)));
            loadPlaces();
        }, true);
    }

    // Unmount a device, so that it can be taken out of the machine.
    function unmountDevice(device) {
        Helper.exec(["unmount", String(device || "")], function (res) {
            if (!res || !res.ok) {
                error(res && res.error ? res.error : I18n.t("op.cannotUnmount"));
                return;
            }
            notice(I18n.t("op.unmounted", String(device)));
            loadPlaces();
        }, true);
    }

    // Take a device out: it is unmounted and the power is cut, so that it
    // can be pulled out of the machine.
    function ejectDevice(disk) {
        Helper.exec(["eject", String(disk || "")], function (res) {
            if (!res || !res.ok) {
                error(res && res.error ? res.error : I18n.t("op.cannotEject"));
                return;
            }
            notice(I18n.t("op.ejected", String(disk)));
            loadPlaces();
        }, true);
    }

    function loadDiskSpace(target) {
        var pathToRead = String(target || "");
        var token = ++diskSpaceRequestToken;
        diskSpace = null;
        if (pathToRead.length === 0)
            return;
        Helper.exec(["disk", pathToRead], function (res) {
            if (token !== diskSpaceRequestToken || pathToRead !== path)
                return;
            if (res && res.ok)
                diskSpace = { "total": Number(res.total) || 0, "free": Number(res.free) || 0 };
        }, true);
    }

    // ---------------------------------------------------------- navigation
    // Switch to a folder and pick up the view settings stored for it.
    function enter(target) {
        // A search for similar files belongs to the folder that was shown.
        similarSearch = false;
        similarReference = null;
        selectIndexAfterLoad = -1;
        path = target;
        loadDiskSpace(target);
        selected = [];
        // The files of the folder that is left are the files of another
        // folder: they must not stay in the view while this one is read.
        entries = [];
        visible = [];
        entriesPath = "";
        // The pictures of the folder that is left are not wanted any more.
        Helper.clearPictures();
        // The change of the folder is told after the old folder is gone,
        // so that whoever listens reads the new folder and not the old one.
        locationChanged();
        Config.currentFolder = target;
        Config.applyFolderSettings(target);
    }

    function navigate(target, record, search) {
        if (!target || target === "")
            return;
        if (record === undefined)
            record = true;
        if (target === path) {
            // Re-navigating to the current folder (breadcrumb, home, etc.)
            // should leave search mode; only an explicit search preserves it.
            if (search === undefined && searchText !== "") {
                searchTimer.stop();
                searchText = "";
                searchTimer.stop();
                refresh();
            } else if (search !== undefined && String(search) !== searchText) {
                searchTimer.stop();
                searchText = String(search);
                searchTimer.stop();
                refresh();
            } else {
                refresh();
            }
            return;
        }
        enter(target);
        searchTimer.stop();
        searchText = search !== undefined ? String(search) : "";
        searchTimer.stop();
        Config.lastPath = target;
        if (record) {
            var next = history.slice(0, historyIndex + 1);
            next.push(target);
            // Keep memory bounded: the current folder is always last, so the
            // index just follows the trimmed tail.
            if (next.length > 200)
                next = next.slice(-200);
            history = next;
            historyIndex = next.length - 1;
        }
        refresh();
    }

    function goBack() {
        if (historyIndex <= 0)
            return;
        historyIndex = historyIndex - 1;
        navigate(history[historyIndex], false);
    }

    function goForward() {
        if (historyIndex < 0 || historyIndex >= history.length - 1)
            return;
        historyIndex = historyIndex + 1;
        navigate(history[historyIndex], false);
    }

    function goUp() {
        var parent = parentOf(path);
        if (parent && parent !== path) {
            // The folder that is left is picked out in the folder above it,
            // so that the way back is a double click away.
            selectAfterLoad = path;
            navigate(parent);
        }
    }

    function goHome() {
        var home = homeDir();
        if (home)
            navigate(home);
    }

    readonly property bool canGoBack: historyIndex > 0
    readonly property bool canGoForward: historyIndex >= 0 && historyIndex < history.length - 1
    readonly property bool canGoUp: parentOf(path) !== path

    function parentOf(p) {
        if (!p)
            return "";
        var trimmed = p.replace(/\/+$/, "");
        var idx = trimmed.lastIndexOf("/");
        if (idx <= 0)
            return "/";
        return trimmed.substring(0, idx);
    }

    function joinPath(dir, name) {
        if (!dir || dir === "/")
            return "/" + name;
        return dir.replace(/\/+$/, "") + "/" + name;
    }

    // Whether a file is an archive that can be unpacked. The kind of the
    // archive is told by its name, a file that is not one of them cannot be
    // extracted and the menu does not offer it.
    function isArchivePath(name) {
        return Archive.canOpenPath(name);
    }

    function isArchive(entry) {
        if (!entry || entry.dir || entry.link)
            return false;
        return isArchivePath(entry.name);
    }

    function validLeafName(name) {
        var value = String(name || "");
        return value.length > 0 && value !== "." && value !== ".."
            && value.indexOf("/") === -1 && value.indexOf("\u0000") === -1;
    }

    // The name of a new folder may be a path with several folders in it,
    // "a/b/c" or "/a/b/c". Every part of it must be a name of its own.
    function validFolderPath(name) {
        var value = String(name || "");
        if (value.length === 0 || value.indexOf("\u0000") !== -1)
            return false;
        // A path that ends with a slash is the same path.
        while (value.length > 1 && value.charAt(value.length - 1) === "/")
            value = value.substring(0, value.length - 1);
        var parts = value.split("/");
        for (var i = 0; i < parts.length; i++) {
            var part = parts[i];
            // The first part of an absolute path is empty, that is the root.
            if (part.length === 0) {
                if (i === 0 && value.charAt(0) === "/")
                    continue;
                return false;
            }
            if (part === "." || part === "..")
                return false;
        }
        return true;
    }

    // ------------------------------------------------------- filter / sort
    // Does an entry belong to the period the user picked? A period looks at
    // the date a file was created, at the date it was modified, or at both.
    // A file belongs to it when one of the dates that are used is inside
    // its range.
    function matchesPeriod(entry, period) {
        if (!period)
            return true;
        var created = period.created && period.created.enabled === true;
        var modified = period.modified && period.modified.enabled === true;
        if (!created && !modified)
            return true;
        if (modified && inDateRange(entry.mtime, period.modified))
            return true;
        if (created && inDateRange(entry.ctime, period.created))
            return true;
        return false;
    }

    // Is a timestamp inside the range of one side of a period?
    function inDateRange(value, side) {
        if (!value)
            return false;
        var range = Config.periodRange(side);
        if (range.from > 0 && value < range.from)
            return false;
        if (range.to > 0 && value > range.to)
            return false;
        return true;
    }

    function periodForEntry(entry) {
        if (!Config.filters || Config.filters.length === 0) {
            var customAll = Config.customDateFilterFor("all");
            if (customAll)
                return customAll;
            var allId = Config.activeDateFilterFor("all");
            return allId.length > 0 ? Config.dateFilterById(allId, "all") : null;
        }
        var category = Config.categoryOf(entry);
        var scope = category ? category.id : "";
        var customType = scope.length > 0 ? Config.customDateFilterFor(scope) : null;
        if (customType)
            return customType;
        var typeId = scope.length > 0 ? Config.activeDateFilterFor(scope) : "";
        if (typeId.length > 0)
            return Config.dateFilterById(typeId, scope);
        return null;
    }

    // The entry that is picked out when the next listing is there. Going up
    // puts the folder that was left back under the hand.
    property string selectAfterLoad: ""

    // The row that is picked out when the next listing is there, -1 for none.
    // Deleting an entry leaves the view on the row it was done on: the entry
    // that takes the place of the deleted one is selected, so the view does
    // not jump back to the first row.
    property int selectIndexAfterLoad: -1

    // The files that are picked out when the next listing is there. A tab
    // that is shown again picks out the files that were picked out in it.
    // Null means that nothing is to be picked out.
    property var selectPathsAfterLoad: null
    // The file a range of files begins from, when the next listing is
    // there. It is the file that was picked out last.
    property string selectAnchorAfterLoad: ""

    // Pick out the given files when the next listing is there. The anchor
    // is the file that was picked out last: a range of files begins there.
    function pickOutAfterLoad(paths, anchor) {
        selectPathsAfterLoad = paths ? paths.slice() : [];
        selectAnchorAfterLoad = anchor ? String(anchor) : "";
    }

    // The row of the first entry of `paths` that is on view, -1 when none of
    // them is. The row is remembered before the entries are gone, so the same
    // row can be picked out in the listing that follows.
    function visibleRowOfAny(paths) {
        for (var i = 0; i < visible.length; i++) {
            if (paths.indexOf(visible[i].path) !== -1)
                return i;
        }
        return -1;
    }

    // The path of an entry relative to the folder that is shown. Recursive
    // search uses it so that a match in a parent folder name does not make
    // every file below it match as well.
    function relativePathOf(p) {
        if (!p)
            return "";
        if (p === path)
            return "";
        if (path === "/")
            return p.indexOf("/") === 0 ? p.substring(1) : p;
        if (p.indexOf(path + "/") === 0)
            return p.substring(path.length + 1);
        return p;
    }

    // Is the entry like the reference? The reference itself is not a
    // similar file.
    //
    // A picture is like the reference when it has the same width and
    // height: a resized or recompressed copy keeps its measures, even
    // though its size and day change.
    //
    // A video (or a sound file) is like the reference when it lasts just
    // as long — within two seconds or two percent, whichever is more —
    // and, for a video, has about the same shape of picture. Two
    // downloads of the same clip differ in size and bitrate, but not in
    // how long they run.
    //
    // Every other file must match exactly: the same size and changed on
    // the same day. The day, not the exact second: a copy or a fresh
    // download gets a new time, but keeps its day.
    function similarTo(reference, entry) {
        if (!reference || !entry || entry.dir)
            return false;
        if (entry.path === reference.path)
            return false;
        var kind = String(reference.cat || reference.category || "");
        var entryKind = String(entry.cat || entry.category || "");
        var refWidth = Number(reference.width) || 0;
        var refHeight = Number(reference.height) || 0;
        var width = Number(entry.width) || 0;
        var height = Number(entry.height) || 0;
        var refDuration = Number(reference.duration) || 0;
        var duration = Number(entry.duration) || 0;
        if (kind === "image" && refWidth > 0 && refHeight > 0) {
            return entryKind === "image" && width === refWidth && height === refHeight;
        }
        if ((kind === "video" || kind === "audio") && refDuration > 0 && duration > 0) {
            if (entryKind !== kind)
                return false;
            var tolerance = Math.max(2, Math.ceil(refDuration * 0.02));
            if (Math.abs(duration - refDuration) > tolerance)
                return false;
            // A portrait clip is not like a wide one, however long both
            // run. Five percent of leeway covers a cropped or padded
            // copy of the same clip.
            if (kind === "video" && refWidth > 0 && refHeight > 0
                    && width > 0 && height > 0) {
                var refShape = refWidth / refHeight;
                var shape = width / height;
                if (Math.abs(shape - refShape) / refShape > 0.05)
                    return false;
            }
            return true;
        }
        if (kind === "video" && refWidth > 0 && refHeight > 0) {
            // No length is known: the measures are all there is.
            return entryKind === "video" && width === refWidth && height === refHeight;
        }
        if (Number(entry.size) !== Number(reference.size))
            return false;
        var refDay = new Date(Number(reference.mtime) * 1000);
        var day = new Date(Number(entry.mtime) * 1000);
        if (isNaN(refDay.getTime()) || isNaN(day.getTime())
                || refDay.getFullYear() !== day.getFullYear()
                || refDay.getMonth() !== day.getMonth()
                || refDay.getDate() !== day.getDate())
            return false;
        if (kind === "image" || kind === "video" || kind === "audio")
            return entryKind === kind;
        return true;
    }

    // The file the similar ones are looked for: the one that is picked
    // out, else the file the search text names, else the first one shown.
    function similarCandidate() {
        if (selected.length > 0) {
            var at = indexOfPath(entries, selected[0]);
            if (at >= 0)
                return entries[at];
        }
        var query = searchText.trim().toLowerCase();
        if (query.length > 0) {
            var i;
            for (i = 0; i < entries.length; i++) {
                if (!entries[i].dir
                        && String(entries[i].name || "").toLowerCase() === query)
                    return entries[i];
            }
            for (i = 0; i < entries.length; i++) {
                if (!entries[i].dir
                        && String(entries[i].name || "").toLowerCase().indexOf(query) >= 0)
                    return entries[i];
            }
        }
        for (var k = 0; k < visible.length; k++) {
            if (!visible[k].dir)
                return visible[k];
        }
        return null;
    }

    function setSimilarSearch(on) {
        if (!on) {
            if (similarSearch) {
                similarSearch = false;
                similarReference = null;
                refresh();
            }
            return;
        }
        var reference = similarCandidate();
        if (!reference || reference.dir) {
            notice(I18n.t("search.similarNeedFile"));
            return;
        }
        // The similar ones are looked for in the folder the reference
        // lives in. When it was picked out of search results from deeper
        // down, go there first, so the folder and the matches are shown
        // together.
        var home = fs.parentDirOf(reference.path);
        if (home.length > 0 && home !== path)
            navigate(home);
        similarReference = reference;
        similarSearch = true;
        // The comparison takes the place of the name search.
        searchText = "";
        refresh();
    }

    function applyFilter() {
        if (filtering) {
            // A setting or a refresh asked for another pass while this one is
            // still running. Run it once after the current pass instead of
            // dropping the request.
            filterPending = true;
            return;
        }
        filtering = true;
        try {
            var list = entries || [];
            // Keep the query's original case for the regular expression; only
            // the substring fallback is compared case-insensitively. Lowering
            // the whole pattern would turn escapes such as \D into \d.
            var query = searchText.trim();
            var needle = query.toLowerCase();
            // Looking for similar files is a search too, even though the
            // search text is empty while it runs.
            var searching = needle.length > 0 || similarSearch;
            // Time periods are only looked at when one is set, so that a
            // plain listing does not ask the date filters for every entry.
            var anyPeriod = (Config.filters && Config.filters.length > 0)
                || Config.customDateFilterFor("all") !== null
                || Config.activeDateFilterFor("all").length > 0;
            // The regular expression toggle says whether the query is a
            // pattern. Without it every character stands for itself, even a
            // dot: ".pdf" finds the files with that ending. The helper and
            // the interface must read the query the same way, or the answers
            // of the two would not agree.
            var pattern = needle.length > 0 && Config.searchRegex;
            var regexPattern = null;
            var regexTried = false;
            // How many files of the folder have each size, for the
            // "similar size" groups of the similar-files search: a size
            // two or more files share is shown with all of them.
            var sizeCounts = {};
            if (similarSearch) {
                for (var c = 0; c < list.length; c++) {
                    var ce = list[c];
                    if (ce && !ce.dir) {
                        var csize = Number(ce.size) || 0;
                        sizeCounts[csize] = (sizeCounts[csize] || 0) + 1;
                    }
                }
            }
            var out = [];
            for (var i = 0; i < list.length; i++) {
                var e = list[i];
                if (!e)
                    continue;
                // The archives and the unpacking are built beside their
                // place under a name of their own and are moved into place
                // only when they are whole. Such a half-made file is never
                // shown, not even with the hidden files turned on.
                var entryName = String(e.name || "");
                if (entryName.charAt(0) === "."
                        && (entryName.indexOf(".batik-archive-") === 0
                            || entryName.indexOf(".batik-extract") !== -1
                            || entryName.indexOf(".batik-copy-") !== -1
                            || entryName.indexOf(".batik-backup-") !== -1
                            || entryName.indexOf(".batik-write-") !== -1))
                    continue;
                // Hidden entries are only hidden when browsing; when searching
                // they show up in the results so a search can find them.
                if (e.hidden && !Config.showHidden && !searching)
                    continue;
                if (!Config.matchesFilter(e, Config.filters))
                    continue;
                var period = anyPeriod ? periodForEntry(e) : null;
                // Time periods only apply when there is no search text.
                if (!searching && period !== null && !matchesPeriod(e, period))
                    continue;
                // The search for similar files: the files of this folder
                // that match the reference (in size and change time, and,
                // for pictures and videos, in their measures) stay, and
                // so does every file whose size two or more files of the
                // folder share: those stand together in the "similar
                // size" groups below. The reference itself stays too, at
                // the front below, so that the similar ones stand side
                // by side with the file they are compared with.
                if (similarSearch && similarReference) {
                    if (!Config.searchFiles)
                        continue;
                    if (e.path !== similarReference.path
                            && !similarTo(similarReference, e)
                            && (e.dir || sizeCounts[Number(e.size) || 0] < 2))
                        continue;
                }
                // Case-insensitive regular expression search. An invalid
                // pattern falls back to plain substring matching so a typo
                // such as "file[" never breaks the whole view. The pattern is
                // compiled once per pass, not once per entry.
                // The two kinds of entry can be left out of a search.
                if (needle.length > 0) {
                    if (e.dir && !Config.searchFolders)
                        continue;
                    if (!e.dir && !Config.searchFiles)
                        continue;
                    if (pattern && !regexTried) {
                        regexTried = true;
                        try { regexPattern = new RegExp(query, "i"); } catch (e2) { regexPattern = null; }
                    }
                    var haystack = relativePathOf(e.path || "").toLowerCase();
                    if (regexPattern ? !regexPattern.test(haystack) : haystack.indexOf(needle) === -1)
                        continue;
                }
                out.push(e);
            }
            var newVisible = sortEntries(out);
            // In the similar-files search the entries stand in size
            // groups: the reference and the files of its size first, then
            // every other shared size, largest or smallest first as the
            // sort direction has it, the names in order within a group.
            if (similarSearch && similarReference && newVisible.length > 1)
                newVisible = sortSimilarGroups(newVisible);
            // Always assign: a filter that keeps the same number of entries
            // can still change which entries (or their order) are visible.
            visible = newVisible;
            // A row that was asked for before the listing came (the row of a
            // deleted entry) is picked out now: the entry that moved into that
            // place takes the selection, so the view stays where it was.
            if (selectIndexAfterLoad >= 0 && entriesPath === path && !loading) {
                var wantedRow = selectIndexAfterLoad;
                selectIndexAfterLoad = -1;
                if (newVisible.length > 0) {
                    if (wantedRow >= newVisible.length)
                        wantedRow = newVisible.length - 1;
                    selected = [newVisible[wantedRow].path];
                    changed();
                    selectionIndexRequested(wantedRow);
                } else {
                    selected = [];
                    changed();
                }
            }
            // Do not keep files selected after a search or file type filter
            // made them invisible, otherwise a copy would act on files the
            // user cannot see.
            if (selected.length > 0) {
                var shown = {};
                for (var j = 0; j < newVisible.length; j++)
                    shown[newVisible[j].path] = true;
                var keep = [];
                for (var k = 0; k < selected.length; k++) {
                    if (shown[selected[k]])
                        keep.push(selected[k]);
                }
                if (keep.length !== selected.length)
                    selected = keep;
            }
        } catch (e) {
            console.log("Fs.applyFilter error: " + e);
            visible = [];
        }
        filtering = false;
        if (filterPending) {
            filterPending = false;
            applyFilter();
        }
    }

    // Helper output always carries these fields, but a missing one must not
    // throw and blank the whole view.
    function num(v) { return typeof v === "number" && isFinite(v) ? v : 0; }
    function txt(v) { return typeof v === "string" ? v : ""; }
    // The options of the name comparison, made once instead of on every
    // comparison the sort does.
    readonly property var nameCompareOptions: ({ "sensitivity": "base" })

    // Compare two texts the same way everywhere. Type, ending, place and
    // permissions used to compare case-sensitively while the name was
    // compared without case, so entries that looked the same could stand
    // apart or in a different order than the names beside them.
    function compareText(a, b) {
        return String(a).localeCompare(String(b), undefined, nameCompareOptions);
    }

    // The type of an entry as the Type column shows it. Sorting by type
    // follows this text, so the order in the view is the order of the
    // words that are seen there.
    function typeText(entry) {
        if (!entry)
            return "";
        if (entry.dir)
            return I18n.t("column.folder");
        var category = Config.categoryOf(entry);
        return category ? Config.categoryLabel(category) : I18n.t("column.file");
    }

    // The similar-files results in their size groups. The reference
    // leads, with the other files of its size behind it; the remaining
    // groups follow in the sort direction, by name within a group.
    function sortSimilarGroups(list) {
        var dir = Config.sortOrder === "desc" ? -1 : 1;
        var groups = {};
        var sizes = [];
        var reference = null;
        for (var i = 0; i < list.length; i++) {
            var e = list[i];
            var size = Number(e.size) || 0;
            if (!groups[size]) {
                groups[size] = [];
                sizes.push(size);
            }
            groups[size].push(e);
            if (similarReference && e.path === similarReference.path)
                reference = e;
        }
        var byName = function (a, b) {
            var r = compareText(txt(a.name), txt(b.name));
            return r === 0 ? compareText(txt(a.path), txt(b.path)) : r;
        };
        sizes.sort(function (a, b) { return (a - b) * dir; });
        var refSize = reference ? (Number(reference.size) || 0) : null;
        var ordered = [];
        var emit = function (size) {
            var members = groups[size].slice().sort(byName);
            for (var m = 0; m < members.length; m++) {
                if (members[m] === reference)
                    continue;
                ordered.push(members[m]);
            }
        };
        if (reference) {
            ordered.push(reference);
            emit(refSize);
        }
        for (var s = 0; s < sizes.length; s++) {
            if (reference && sizes[s] === refSize)
                continue;
            emit(sizes[s]);
        }
        return ordered;
    }

    function sortEntries(list) {
        var key = Config.sortKey;
        var dir = Config.sortOrder === "desc" ? -1 : 1;
        var arr = list.slice();
        // The type of an entry is looked at once for every entry, not once
        // for every comparison: the category of an entry is found by
        // walking the categories and their endings.
        var typeTexts = null;
        if (key === "type") {
            typeTexts = Object.create(null);
            for (var t = 0; t < arr.length; t++)
                typeTexts[arr[t].path] = typeText(arr[t]);
        }
        arr.sort(function (a, b) {
            // Folders come before the files when the folders are put first.
            // Hidden files come before the other ones when they are put
            // first, and after them otherwise.
            if (Config.foldersFirst && a.dir !== b.dir)
                return a.dir ? -1 : 1;
            if (a.hidden !== b.hidden)
                return Config.hiddenFirst ? (a.hidden ? -1 : 1) : (a.hidden ? 1 : -1);
            var r = 0;
            if (key === "size")
                r = num(a.size) - num(b.size);
            else if (key === "mtime")
                r = num(a.mtime) - num(b.mtime);
            else if (key === "ctime")
                r = num(a.ctime) - num(b.ctime);
            else if (key === "type") {
                r = compareText(typeTexts[a.path] || "", typeTexts[b.path] || "");
                if (r === 0)
                    r = compareText(txt(a.ext), txt(b.ext));
            } else if (key === "ext")
                r = compareText(txt(a.ext), txt(b.ext));
            else if (key === "location")
                r = compareText(
                    txt(a.parent !== undefined ? a.parent : parentOf(a.path)),
                    txt(b.parent !== undefined ? b.parent : parentOf(b.path)));
            else if (key === "dimensions")
                r = (num(a.width) * num(a.height)) - (num(b.width) * num(b.height));
            else if (key === "width")
                r = num(a.width) - num(b.width);
            else if (key === "height")
                r = num(a.height) - num(b.height);
            else if (key === "bitrate")
                r = num(a.bitrate) - num(b.bitrate);
            else if (key === "duration")
                r = num(a.duration) - num(b.duration);
            else if (key === "perms")
                r = compareText(txt(a.mode), txt(b.mode));
            else
                r = compareText(txt(a.name), txt(b.name));
            // Entries that are equal by the chosen key are put in the order
            // of their names. Files that have the same name in different
            // folders of a search are kept apart by their whole path.
            if (r === 0)
                r = compareText(txt(a.name), txt(b.name));
            if (r === 0)
                r = compareText(txt(a.path), txt(b.path));
            return r * dir;
        });
        return arr;
    }

    // ----------------------------------------------------------- selection
    function isSelected(p) {
        return selectedLookup[p] === true;
    }

    function toggleSelection(p) {
        var list = selected.slice();
        var idx = list.indexOf(p);
        if (idx === -1)
            list.push(p);
        else
            list.splice(idx, 1);
        selected = list;
        anchorPath = p || "";
        changed();
    }

    function selectOnly(p) {
        selected = p ? [p] : [];
        anchorPath = p || "";
        changed();
    }

    function selectAll() {
        var list = [];
        for (var i = 0; i < visible.length; i++)
            list.push(visible[i].path);
        selected = list;
        changed();
    }

    function selectRange(p) {
        var list = visible;
        var from = -1;
        var to = -1;
        // The range starts at the file that was picked out last. When that
        // file is not in the view any more, the first picked out file is
        // used instead.
        var start = anchorPath.length > 0 ? anchorPath : (selected.length > 0 ? selected[0] : "");
        from = indexOfPath(list, start);
        // The file that was picked out last can have left the view, a
        // filter or a rename takes it away. The first picked out file takes
        // its place then, as the comment above says.
        if (from < 0 && selected.length > 0)
            from = indexOfPath(list, selected[0]);
        to = indexOfPath(list, p);
        if (from === -1 || to === -1) {
            selectOnly(p);
            return;
        }
        var a = Math.min(from, to);
        var b = Math.max(from, to);
        var out = [];
        for (var j = a; j <= b; j++)
            out.push(list[j].path);
        selected = out;
        changed();
    }

    function indexOfPath(list, path) {
        for (var i = 0; i < list.length; i++) {
            if (list[i].path === path)
                return i;
        }
        return -1;
    }

    // Pick out the given files. The files are taken in the order of the
    // view, so that the selection stands in the order of the view as well.
    // When add is true the files join the ones that are already picked out,
    // otherwise they are the only ones that are picked out.
    function selectPaths(paths, add) {
        var list = add ? selected.slice() : [];
        // The place of every file in the view. A map without a prototype, so
        // that a file called "toString" is not taken for a key of the object
        // itself.
        var order = Object.create(null);
        for (var i = 0; i < visible.length; i++)
            order[visible[i].path] = i;
        var sorted = paths.slice().sort(function (a, b) {
            var ia = order[a] !== undefined ? order[a] : 999999;
            var ib = order[b] !== undefined ? order[b] : 999999;
            return ia - ib;
        });
        for (var j = 0; j < sorted.length; j++) {
            if (list.indexOf(sorted[j]) === -1)
                list.push(sorted[j]);
        }
        selected = list;
        anchorPath = sorted.length > 0 ? sorted[sorted.length - 1] : "";
        changed();
    }

    function clearSelection() {
        if (selected.length === 0)
            return;
        selected = [];
        changed();
    }

    // Forget the files that are picked out and the file a range of files
    // begins from. A tab that is shown picks its own files out again when
    // the listing of its folder arrives.
    function forgetSelection() {
        if (selected.length > 0) {
            selected = [];
            changed();
        }
        anchorPath = "";
    }

    function selectedEntries() {
        var out = [];
        for (var i = 0; i < entries.length; i++) {
            if (selectedLookup[entries[i].path] === true)
                out.push(entries[i]);
        }
        return out;
    }

    // Ask the helper what the selection holds. The walk of the folders can
    // take a while, so the answer comes when it comes; an answer that is
    // not the newest one is of no account.
    function updateSelectionUsage() {
        if (selected.length === 0) {
            selectionUsage = null;
            return;
        }
        var question = ++usageQuestion;
        var paths = selected.slice();
        Helper.execUsage(["usage"].concat(paths), function (res) {
            if (question !== usageQuestion)
                return;
            if (res && res.ok === true)
                selectionUsage = { "files": res.files, "folders": res.folders, "size": res.size };
        });
    }

    // ---------------------------------------------------------- operations
    // Put the selected files on the clipboard.
    function copySelection() {
        copyPaths(selected.slice());
    }

    // Put the given files on the clipboard, whether they are picked out or
    // only the entry of the context menu.
    function copyPaths(paths) {
        if (!paths || paths.length === 0)
            return;
        var list = paths.slice();
        clipboard = list;
        clipboardMode = "copy";
        putOnSystemClipboard(list);
        notice(I18n.t("menu.copied", list.length));
    }

    // Put the selected files on the clipboard, they are moved when they are
    // pasted.
    function cutSelection() {
        cutPaths(selected.slice());
    }

    function cutPaths(paths) {
        if (!paths || paths.length === 0)
            return;
        var list = paths.slice();
        clipboard = list;
        clipboardMode = "cut";
        putOnSystemClipboard(list);
        notice(I18n.t("menu.cut", list.length));
    }

    // A file that is gone from where it was is of no use on the clipboard:
    // it is forgotten, so that it is not pasted although it is no longer
    // there. When nothing is left, the clipboard is empty and the bar of the
    // window says nothing about it any more.
    function forgetFromClipboard(paths) {
        if (!paths || paths.length === 0 || !clipboard || clipboard.length === 0)
            return;
        var gone = Object.create(null);
        for (var i = 0; i < paths.length; i++)
            gone[String(paths[i])] = true;
        var rest = [];
        for (var j = 0; j < clipboard.length; j++) {
            if (gone[String(clipboard[j])] !== true)
                rest.push(clipboard[j]);
        }
        if (rest.length !== clipboard.length)
            clipboard = rest;
    }

    // The files are put on the clipboard of the desktop as well, so that
    // they can be pasted into other programs. The desktop is asked through
    // the helper, it knows the tools of the clipboard. The helper says
    // nothing by itself when it fails, so that only one sign is shown. The
    // names travel through the pipe and not through the command line, so
    // that a long list of files does not outgrow it.
    function putOnSystemClipboard(paths) {
        if (!paths || paths.length === 0)
            return;
        var end = String.fromCharCode(0);
        Helper.exec(["clipboard-files"], function (res) {
            if (res && res.ok === true)
                return;
            error(I18n.t("op.cannotCopy"));
        }, true, paths.join(end) + end);
    }

    // Put the files of the clipboard into the folder that is shown. The
    // files that are already there are asked about first, the same as a
    // copy or a move to another folder.
    function paste() {
        if (!clipboard || clipboard.length === 0) {
            // The program has no files of its own on the clipboard, the
            // files of the desktop are taken, so that the files that were
            // copied in another program can be pasted here as well.
            pasteFromSystemClipboard();
            return;
        }
        var items = clipboard.slice();
        checkTransferTargets(clipboardMode === "cut" ? "move" : "copy", items, path);
    }

    // The files that are on the clipboard of the desktop are put into the
    // folder that is shown. The helper says nothing by itself here: a
    // clipboard that holds no files is not a failure, there is nothing to
    // paste.
    function pasteFromSystemClipboard() {
        // The folder the paste was asked for, held while the
        // clipboard is read: the user may navigate meanwhile, and the
        // files must not land in the folder shown now.
        var dest = path;
        Helper.exec(["clipboard-files-read"], function (res) {
            if (!res || res.ok !== true || !res.paths || res.paths.length === 0)
                return;
            if (path !== dest)
                return;
            clipboard = res.paths.slice();
            clipboardMode = "copy";
            checkTransferTargets("copy", clipboard.slice(), dest);
        }, true);
    }

    // The files that were chosen are put over the ones that are already
    // there, the others keep their place. A file whose name is free is
    // always transferred: it replaces nothing.
    function applyTransferChoice(operation, paths, destination, conflicts, chosen) {
        if (!paths || paths.length === 0 || !destination)
            return;
        var taken = Object.create(null);
        for (var i = 0; i < conflicts.length; i++)
            taken[conflicts[i]] = true;
        var wanted = Object.create(null);
        var picked = chosen || [];
        for (var k = 0; k < picked.length; k++)
            wanted[picked[k]] = true;
        var rest = [];
        for (var j = 0; j < paths.length; j++) {
            var name = String(paths[j]).replace(/\/+$/, "").split("/").pop();
            var target = joinPath(destination, name);
            // A file that is already there stays only when it was picked.
            if (taken[target] && !wanted[target])
                continue;
            rest.push(paths[j]);
        }
        if (rest.length === 0) {
            notice(I18n.t("op.nothingDone"));
            return;
        }
        if (operation === "move")
            moveEntries(rest, destination, true);
        else
            copyEntries(rest, destination, true);
    }

    function createFolder(name) {
        if (!validFolderPath(name)) {
            error(I18n.t("op.badFolderName"));
            return;
        }
        var value = String(name);
        var shown = path;
        // A path that begins with a slash is a path of its own, the other
        // ones are inside the folder that is shown.
        var relative = value.charAt(0) !== "/";
        var target = relative ? joinPath(shown, value) : value;
        // Say plainly why a folder could not be made. The text of the system
        // is not shown, the user gets the reason in the language of the
        // window.
        function failed() {
            error(I18n.t("op.cannotCreateFolder"));
        }
        function report(why) {
            var low = String(why).toLowerCase();
            if (low.indexOf("permission denied") !== -1
                    || low.indexOf("read-only file system") !== -1) {
                error(I18n.t("op.folderNoPermission", shown));
                return;
            }
            if (low.indexOf("no such file or directory") !== -1) {
                error(I18n.t("op.folderMissing", shown));
                return;
            }
            if (low.length > 0)
                error(why);
            else
                failed();
        }
        function make() {
            Helper.exec(["mkdir", target], function (res) {
                if (res && res.ok) {
                    notice(I18n.t("op.folderCreated", value));
                    // The folder that was made is picked out, so that it can
                    // be renamed or filled without looking for it first.
                    selectAfterLoad = target;
                    refresh();
                    treeChanged();
                    return;
                }
                report(res && res.error ? String(res.error) : "");
            });
        }
        if (!relative) {
            make();
            return;
        }
        // A drive that was taken away leaves the window on a folder that is
        // no longer there. A new folder there would build the missing way
        // again, a plain folder in the place of the drive. The folder has to
        // be there before a folder is put into it.
        Helper.exec(["stat", shown], function (stat) {
            if (!stat || !stat.ok)
                error(I18n.t("op.folderMissing", shown));
            else
                make();
        }, true);
    }

    function createFile(name) {
        if (!validLeafName(name)) {
            error(I18n.t("op.badFileName"));
            return;
        }
        var target = joinPath(path, name);
        Helper.exec(["newfile", target], function (res) {
            if (res && res.ok) {
                notice(I18n.t("op.fileCreated", name));
                refresh();
            } else {
                error(res && res.error ? res.error : I18n.t("op.cannotCreateFile"));
            }
        });
    }

    function rename(entry, newName) {
        if (!entry || !validLeafName(newName) || newName === entry.name) {
            if (entry && !validLeafName(newName))
                error(I18n.t("op.badName"));
            return;
        }
        // The file keeps its place, the entry does not have to be in the
        // folder that is shown.
        var target = joinPath(parentOf(entry.path), newName);
        Helper.exec(["rename", entry.path, target], function (res) {
            if (res && res.ok) {
                notice(I18n.t("op.renamed", newName));
                // The file no longer has the name that the clipboard
                // holds, it is of no use there any more.
                forgetFromClipboard([entry.path]);
                // The file is still there under its new name: it is picked
                // out again, so that the selection is not lost.
                selectAfterLoad = target;
                refresh();
                treeChanged();
            } else {
                error(res && res.error ? res.error : I18n.t("op.cannotRename"));
            }
        });
    }

    function trashEntries(paths) {
        if (!paths || paths.length === 0)
            return;
        enqueueOperation({ "kind": "trash", "paths": paths.slice() });
    }

    function deleteEntries(paths) {
        if (!paths || paths.length === 0)
            return;
        enqueueOperation({ "kind": "delete", "paths": paths.slice() });
    }

    function moveEntries(paths, destination, overwrite) {
        if (!paths || paths.length === 0 || !destination)
            return;
        if (overwrite !== true) {
            checkTransferTargets("move", paths, destination);
            return;
        }
        enqueueOperation({
            "kind": "move",
            "paths": paths.slice(),
            "destination": destination
        });
    }

    function copyEntries(paths, destination, overwrite) {
        if (!paths || paths.length === 0 || !destination)
            return;
        if (overwrite !== true) {
            checkTransferTargets("copy", paths, destination);
            return;
        }
        enqueueOperation({
            "kind": "copy",
            "paths": paths.slice(),
            "destination": destination
        });
    }

    // The files that a drag carries: the ones that are picked, or the entry
    // under the mouse when it is not among them. A file that is not picked
    // is dragged on its own, as in every other file manager.
    function dragPaths(entry) {
        if (!entry)
            return selected.slice();
        if (isSelected(entry.path))
            return selected.slice();
        return [entry.path];
    }

    // The data that a drag carries to another program. The addresses of the
    // files stand one in a line, as the standard of such a list says, so
    // that the program that takes the files can read them. The list for
    // batik itself is the list of the paths.
    function dragMimeData(paths) {
        var list = paths || [];
        var urls = [];
        var names = [];
        for (var i = 0; i < list.length; i++) {
            urls.push(Format.fileUrl(list[i]));
            names.push(list[i]);
        }
        return {
            "text/plain": names.join("\n"),
            "text/uri-list": urls.join("\r\n"),
            "application/x-batik-files": list
        };
    }

    // The paths of the files that were dropped. The addresses of the files
    // are read when the drag has them, the plain text of the drop is used
    // when it does not.
    function dropPaths(drop) {
        if (!drop)
            return [];
        var list = [];
        // The addresses of the files.
        var urls = drop.urls;
        if (urls && urls.length > 0) {
            for (var i = 0; i < urls.length; i++) {
                var path = pathOfUrl(String(urls[i]));
                if (path.length > 0)
                    list.push(path);
            }
            if (list.length > 0)
                return list;
        }
        // The text of the drop: one path or one address in a line.
        var text = "";
        if (drop.hasText && drop.text)
            text = String(drop.text);
        else if (drop.hasUrls && typeof drop.getDataAsString === "function")
            text = String(drop.getDataAsString("text/uri-list") || "");
        if (text.length === 0)
            return [];
        var parts = text.split("\n");
        for (var j = 0; j < parts.length; j++) {
            var line = parts[j].replace(/\r+$/, "");
            if (line.length === 0)
                continue;
            var plain = pathOfUrl(line);
            if (plain.length > 0)
                list.push(plain);
        }
        return list;
    }

    // Turn the address of a file into a path of the computer. A path that
    // is not an address stays as it is.
    function pathOfUrl(text) {
        var value = String(text || "").trim();
        if (value.length === 0)
            return "";
        if (value.indexOf("file://") !== 0)
            return value;
        var uri = value.substring(7);
        var slash = uri.indexOf("/");
        if (slash < 0)
            return "";
        uri = uri.substring(slash);
        try {
            return decodeURIComponent(uri);
        } catch (e) {
            return uri;
        }
    }

    // Is the drop a copy? The keys that were held during the drag say it:
    // the control key means a copy. When the keys are not known, a drag of
    // this program knows the keys that were held when it began, a drag of
    // another program says with the action it proposes what it wants.
    function dropIsCopy(drop) {
        if (!drop)
            return false;
        // The keys that were held during the drag say it: the control key
        // means a copy, the shift key means a move.
        var keys = drop.keys;
        if (keys && keys.length > 0) {
            for (var i = 0; i < keys.length; i++) {
                var key = String(keys[i]).toLowerCase();
                if (key === "control" || key === "ctrl")
                    return true;
            }
            return false;
        }
        // The keys are not known. A drag of this program knows the keys
        // that were held when it began, a drag of another program says with
        // the action it proposes what it wants.
        if (drop.source)
            return !!(fs.dragModifiers & Qt.ControlModifier);
        return drop.proposedAction === Qt.CopyAction;
    }

    // Drop target for drag & drop: copy (default) or move (Ctrl) the given
    // paths into the destination folder. The transfer goes through the same
    // conflict check as a paste, so existing files are never overwritten
    // without asking.
    function dropOnTarget(paths, destination, copy) {
        if (!paths || paths.length === 0 || !destination)
            return;
        var dest = destination;
        // Normalize trailing slash.
        if (dest.length > 1 && dest.endsWith("/"))
            dest = dest.slice(0, -1);
        // Guard: do not move a path into itself or into a descendant of itself.
        for (var i = 0; i < paths.length; i++) {
            var p = paths[i];
            if (p === dest)
                return;
            if (p.length > 0 && dest.indexOf(p + "/") === 0)
                return;
        }
        if (copy)
            copyEntries(paths, dest);
        else
            moveEntries(paths, dest);
    }

    // The helper names the place that is not there in its own words. Those
    // words must not be shown as they are: the reason is said in the
    // language of the window.
    function transferFailure(operation, why) {
        var text = String(why || "");
        var low = text.toLowerCase();
        // The last one, a file may have that phrase in its own name.
        var at = low.lastIndexOf(" does not exist");
        if (at !== -1) {
            var missing = text.slice(0, at);
            if (low.indexOf("it has to be a directory") !== -1)
                return I18n.t("op.folderMissing", missing);
            return I18n.t("op.fileMissing", missing);
        }
        if (low.indexOf("into itself") !== -1)
            return I18n.t(operation === "move" ? "op.cannotMove" : "op.cannotCopy");
        return I18n.t("op.cannotCheck");
    }

    function checkTransferTargets(operation, paths, destination) {
        // The names travel through the pipe, a list of thousands of files
        // does not fit in a command line.
        var end = String.fromCharCode(0);
        Helper.exec(["transfer-check", destination], function (res) {
            if (!res || !res.ok) {
                error(res && res.error
                    ? transferFailure(operation, res.error)
                    : I18n.t("op.cannotCheck"));
                return;
            }
            var conflicts = res.conflicts || [];
            if (conflicts.length > 0)
                overwriteConfirmationRequested(operation, paths.slice(), destination, conflicts);
            else if (operation === "copy")
                copyEntries(paths, destination, true);
            else
                moveEntries(paths, destination, true);
        }, true, paths.join(end) + end);
    }

    // Open an archive with the application that was chosen for it. Without
    // a default of its own the viewer of batik shows it. An application of
    // the desktop may be the default of the kind of file as well, the other
    // programs of the session name it in the same files.
    function openArchive(entry) {
        if (Config.archiveDefaultApp === Archive.viewerId) {
            Archive.open(entry);
            return;
        }
        Helper.exec(["apps", entry.path], function (res) {
            if (!res || !res.ok || !res.default
                    || res.default === Archive.viewerId
                    || String(res.default).toLowerCase().indexOf("batik") !== -1) {
                Archive.open(entry);
                return;
            }
            var chosen = null;
            var list = res.apps || [];
            for (var i = 0; i < list.length; i++) {
                if (list[i] && list[i].id === res.default) {
                    chosen = list[i];
                    break;
                }
            }
            if (!chosen) {
                Archive.open(entry);
                return;
            }
            openWith(chosen, [entry.path], false);
        });
    }

    function openEntry(entry) {
        if (!entry)
            return;
        if (entry.dir) {
            navigate(entry.path);
            return;
        }
        // A link that leads nowhere cannot be opened.
        if (entry.broken) {
            error(I18n.t("link.broken", entry.target || entry.path));
            return;
        }
        // An archive is shown in the viewer of batik, the files it holds
        // are seen without unpacking it, unless another application was
        // chosen for the archives.
        if (isArchive(entry)) {
            openArchive(entry);
            return;
        }
        Helper.exec(["open", entry.path], function (res) {
            if (!res || !res.ok)
                error(res && res.error ? res.error : I18n.t("op.cannotOpen", entry.name));
        });
    }

    function openSelectedInDesktop() {
        for (var i = 0; i < selected.length; i++)
            Helper.exec(["open", selected[i]], function () {});
    }

    function editEntry(entry) {
        if (!entry)
            return;
        // A link that leads nowhere cannot be edited.
        if (entry.broken) {
            error(I18n.t("link.broken", entry.target || entry.path));
            return;
        }
        Helper.exec(["edit", entry.path], function (res) {
            if (!res || !res.ok)
                error(res && res.error ? res.error : I18n.t("op.cannotEdit"));
        });
    }

    // Open paths with an application that the user picked. The application
    // is either the object of the list of "open with" or a command line. When
    // "always" is true the application also becomes the default of the kind
    // of the file, so that it opens the next files of that kind too.
    function openWith(app, paths, always) {
        if (!app || !paths || paths.length === 0)
            return;
        var list = [];
        for (var i = 0; i < paths.length; i++)
            list.push(paths[i]);
        var archivePath = isArchivePath(list[0]);
        // The viewer of batik is not a desktop entry. Its choice is kept in
        // the settings of batik, the choice opens the archive here.
        if (typeof app !== "string"
                && (app.internal === true || app.id === Archive.viewerId)) {
            if (always && archivePath)
                Config.archiveDefaultApp = Archive.viewerId;
            var name = list[0].substring(list[0].lastIndexOf("/") + 1);
            Archive.open({ "path": list[0], "name": name, "dir": false });
            return;
        }
        var command = (typeof app === "string") ? app
            : (app.exec ? app.exec : "");
        if (!command) {
            error(I18n.t("openWith.failed"));
            return;
        }
        var launch = function () {
            Helper.exec(["openwith", command].concat(list), function (res) {
                if (!res || !res.ok)
                    error(res && res.error ? res.error : I18n.t("openWith.failed"));
            });
        };
        // The default of the kind of file is set before the file is opened,
        // the application of the list has an id, a command line has none.
        if (always && typeof app !== "string" && app.id) {
            Helper.exec(["setdefault", app.id, list[0]], function (res) {
                if (res && res.ok) {
                    // The desktop application takes the archives again. The
                    // viewer of batik is no longer the chosen default.
                    if (archivePath && Config.archiveDefaultApp === Archive.viewerId)
                        Config.archiveDefaultApp = "";
                    launch();
                } else {
                    error(res && res.error ? res.error : I18n.t("openWith.failed"));
                }
            });
            return;
        }
        launch();
    }

    // -------------------------------------------------------------- totals
    readonly property int totalCount: entries.length
    readonly property int shownCount: visible.length
    readonly property int selectedCount: selected.length
    readonly property int folderCount: {
        var count = 0;
        for (var i = 0; i < visible.length; i++) {
            if (visible[i].dir)
                count++;
        }
        return count;
    }
    readonly property int fileCount: Math.max(0, visible.length - folderCount)

    // The sizes are kept as real numbers: a folder can hold more than the
    // two gigabytes an int can carry.
    readonly property real selectedSize: {
        var total = 0;
        var sel = selectedEntries();
        for (var i = 0; i < sel.length; i++) {
            var size = sel[i] ? sel[i].size : 0;
            total += typeof size === "number" && isFinite(size) ? size : 0;
        }
        return total;
    }

    readonly property real totalSize: {
        var total = 0;
        for (var i = 0; i < entries.length; i++) {
            var size = entries[i] ? entries[i].size : 0;
            total += typeof size === "number" && isFinite(size) ? size : 0;
        }
        return total;
    }
}
