import QtQuick
import Quickshell
import Quickshell.Io

// Batik's file dialog for other programs, drawn by Quickshell.
//
// The xdg-desktop-portal backend (batik-filechooser.rs next to this
// file) answers the D-Bus call and starts this window with the ask in
// its environment: mode, title, folder, suggested name, filters. The
// answer goes back as one CHOOSERRESULT line on stdout.
//
// This file intentionally uses no part of lib/: the dialog must stand
// on its own, so the colours of Batik's dark theme are written out
// here instead of imported.
ShellRoot {
    id: root

    // The ask, from the environment the backend set.
    readonly property string mode: Quickshell.env("BATIK_CHOOSER_MODE") || "save"
    readonly property string helper: Quickshell.env("BATIK_CHOOSER_HELPER") || ""
    readonly property string home: Quickshell.env("HOME") || "/"
    readonly property bool multiple: (Quickshell.env("BATIK_CHOOSER_MULTI") || "0") === "1"
    readonly property var filterPatterns: {
        try {
            return JSON.parse(Quickshell.env("BATIK_CHOOSER_FILTERS") || "[]");
        } catch (e) {
            return [];
        }
    }

    property string folder: Quickshell.env("BATIK_CHOOSER_DIR") || home
    property var places: []
    property var devices: []
    property var entries: []
    property var selectedPaths: []
    property string message: ""
    property bool done: false
    // "list", "grid" or "details": the shape of the file area.
    property string viewMode: "list"
    // The column the files are sorted by ("name", "size", "type" or
    // "mtime"), and whether that order runs backwards. Folders stay
    // first either way; the direction turns the column itself.
    property string sortKey: "name"
    property bool sortDesc: false
    // What was typed over the files, looking for a name that starts
    // with it. Cleared when the typing rests.
    property string typeBuffer: ""
    // While saving: asking before a file that is already there is
    // replaced by the save.
    property bool confirmShown: false
    property string pendingUri: ""
    property string pendingFilename: ""

    // Colours, as in Batik's own dark theme.
    readonly property color bg: "#161a21"
    readonly property color surface: "#1b2029"
    readonly property color surfaceHover: "#232a36"
    readonly property color text: "#e7edf5"
    readonly property color textDim: "#97a3b6"
    readonly property color border: "#2a313d"
    readonly property color accent: "#4c8dff"
    readonly property color danger: "#ff7a72"

    function uriFor(path) {
        return "file://" + String(path).split("/").map(function (part) {
            return encodeURIComponent(part);
        }).join("/");
    }

    function finish(response, uris) {
        if (root.done)
            return;
        root.done = true;
        // The folder last browsed to goes with the answer, so the
        // backend can remember it for the next dialog.
        console.log("CHOOSERRESULT " + JSON.stringify(
            { "response": response, "uris": uris,
              "folder": (root.mode === "directory" && root.selectedPaths.length > 0)
                  ? root.selectedPaths[0] : root.folder }));
        Qt.quit();
    }

    function navigate(path) {
        if (!path || path === folder)
            return;
        folder = path;
        pathInput.text = folder;
        selectedPaths = [];
        message = "";
        confirmShown = false;
        loadEntries();
    }

    // --- typing a place in the path box --------------------------------
    // The path box shows the folder being looked at and can be typed
    // in: a folder path goes there, a file path goes to its folder
    // and picks the file out (in the save dialog, its name goes in
    // the name boxes instead).
    property string pendingTypedPath: ""
    // The folder the listing in flight belongs to.
    property string listRunFolder: ""
    property int pendingTypedStage: 0
    property var pathOut: []

    function normalizeTypedPath(raw) {
        var p = String(raw || "").trim();
        if (p.indexOf("file://") === 0) {
            p = p.substring(7);
            try { p = decodeURIComponent(p); } catch (e) { }
        }
        if (p === "~")
            p = home;
        else if (p.indexOf("~/") === 0)
            p = home + p.substring(1);
        if (p.charAt(0) !== "/")
            p = (folder === "/" ? "" : folder) + "/" + p;
        var parts = [];
        var segs = p.split("/");
        for (var i = 0; i < segs.length; i++) {
            if (segs[i] === "" || segs[i] === ".")
                continue;
            if (segs[i] === "..") {
                parts.pop();
            } else {
                parts.push(segs[i]);
            }
        }
        return "/" + parts.join("/");
    }

    function parentOf(p) {
        var cut = p.lastIndexOf("/");
        return cut <= 0 ? "/" : p.substring(0, cut);
    }

    function baseOf(p) {
        return p.substring(p.lastIndexOf("/") + 1);
    }

    function goToTypedPath() {
        if (pathProc.running)
            return;
        var target = normalizeTypedPath(pathInput.text);
        pendingTypedPath = target;
        pendingTypedStage = 0;
        pathOut = [];
        pathProc.command = [helper, "stat", target];
        pathProc.running = true;
    }

    function goUp() {
        if (folder === "/")
            return;
        var cut = folder.lastIndexOf("/");
        navigate(cut <= 0 ? "/" : folder.substring(0, cut));
    }

    // --- the name and extension boxes ---------------------------------
    // A compound ending such as .tar.gz stays whole in the extension box.
    readonly property var compoundExts: [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz"]

    function splitNameExt(name) {
        var lower = name.toLowerCase();
        for (var i = 0; i < compoundExts.length; i++) {
            var ext = compoundExts[i];
            if (lower.endsWith(ext) && name.length > ext.length)
                return { "name": name.substring(0, name.length - ext.length),
                         "ext": name.substring(name.length - ext.length) };
        }
        var dot = name.lastIndexOf(".");
        if (dot > 0)
            return { "name": name.substring(0, dot), "ext": name.substring(dot) };
        return { "name": name, "ext": "" };
    }

    function joinNameExt(name, ext) {
        ext = String(ext || "").trim();
        if (ext.length > 0 && ext.charAt(0) !== ".")
            ext = "." + ext;
        if (ext.length > 0 && name.toLowerCase().endsWith(ext.toLowerCase()))
            return name;
        return name + ext;
    }

    function fillNameBoxes(filename) {
        var parts = splitNameExt(filename);
        nameInput.text = parts.name;
        extInput.text = parts.ext;
    }

    // --- accepting -----------------------------------------------------
    function accept() {
        if (mode === "save") {
            acceptSave();
        } else if (mode === "open") {
            acceptOpen();
        } else if (mode === "savefiles") {
            // The caller puts its files into this folder: whatever
            // was picked out in the list plays no part.
            finish(0, [uriFor(folder)]);
        } else {
            // Picking a folder: the clicked folder when there is
            // one, otherwise the folder being looked at.
            var chosen = selectedPaths.length > 0 ? selectedPaths[0] : folder;
            finish(0, [uriFor(chosen)]);
        }
    }

    function acceptSave() {
        var name = nameInput.text.trim();
        var ext = extInput.text.trim();
        if (name.length === 0) {
            message = "Please enter a name.";
            return;
        }
        // A slash would leave the folder being looked at, and "." or
        // ".." name the folder or its parent, not a file in it.
        if (name.indexOf("/") !== -1 || ext.indexOf("/") !== -1
                || name === "." || name === "..") {
            message = "The name may not contain a slash.";
            return;
        }
        if (statProc.running)
            return;
        pendingFilename = joinNameExt(name, extInput.text);
        var target = (folder === "/" ? "" : folder) + "/" + pendingFilename;
        pendingUri = uriFor(target);
        statOut = [];
        statProc.command = [helper, "stat", target];
        statProc.running = true;
    }

    function acceptOpen() {
        var uris = [];
        for (var i = 0; i < selectedPaths.length; i++)
            uris.push(uriFor(selectedPaths[i]));
        if (uris.length === 0) {
            message = "Please select a file.";
            return;
        }
        finish(0, uris);
    }

    // --- the helper ----------------------------------------------------
    property var listOut: []
    property var placesOut: []
    property var mountsOut: []
    property var statOut: []

    function runProc(proc, out) {
        out.length = 0;
        if (!proc.running)
            proc.running = true;
    }

    function loadEntries() {
        // One listing at a time: a navigation that comes while one is
        // running is taken up when it ends (see listProc), instead of
        // changing the command under the running process.
        if (listProc.running)
            return;
        listRunFolder = folder;
        listOut = [];
        listProc.command = [helper, "list", folder];
        listProc.running = true;
    }

    function parseOut(lines) {
        try {
            return JSON.parse(lines.join("\n"));
        } catch (e) {
            return null;
        }
    }

    // Patterns are matched as the portal sends them: case is kept,
    // and "[...]" is a character class ("[!...]" negates it).
    function globMatches(pattern, name) {
        var regex = "^";
        for (var i = 0; i < pattern.length; i++) {
            var ch = pattern.charAt(i);
            if (ch === "*")
                regex += ".*";
            else if (ch === "?")
                regex += ".";
            else if (ch === "[") {
                var j = i + 1;
                var cls = "";
                if (pattern.charAt(j) === "!") {
                    cls += "^";
                    j++;
                }
                if (pattern.charAt(j) === "]") {
                    cls += "\\]";
                    j++;
                }
                while (j < pattern.length && pattern.charAt(j) !== "]") {
                    var c = pattern.charAt(j);
                    cls += (c === "\\" || c === "^") ? "\\" + c : c;
                    j++;
                }
                if (j >= pattern.length) {
                    regex += "\\[";
                } else {
                    regex += "[" + cls + "]";
                    i = j;
                }
            }
            else
                regex += ch.replace(/[.+^${}()|[\]\\]/g, "\\$&");
        }
        regex += "$";
        return new RegExp(regex).test(name);
    }

    function entryShown(entry) {
        if (!entry || entry.hidden)
            return false;
        // Picking a folder: files are not on offer at all.
        if (mode === "directory")
            return entry.dir;
        if (entry.dir)
            return true;
        if (mode !== "open" || filterPatterns.length === 0)
            return true;
        for (var i = 0; i < filterPatterns.length; i++) {
            if (globMatches(String(filterPatterns[i]), String(entry.name || "")))
                return true;
        }
        return false;
    }

    // The helper lives in <repo>/bin, so the repo's icons are beside it
    // (a relative QML url resolves into Quickshell's own qrc tree).
    readonly property string repoPath: {
        var h = helper;
        var cut = h.lastIndexOf("/bin/");
        return cut > 0 ? h.substring(0, cut) : "";
    }

    function placeIcon(icon) {
        var map = {
            "home": "home", "desktop": "monitor", "document": "file",
            "download": "download", "audio": "volume", "image": "image",
            "video": "videoframe", "trash": "trash"
        };
        return "file://" + repoPath + "/icons/ui/" + (map[icon] || "folder") + ".svg";
    }

    function deviceIcon() {
        return "file://" + repoPath + "/icons/ui/drive.svg";
    }

    // The mark of a folder or a file, from the same coloured type
    // icons the file manager itself uses.
    function entryIcon(entry) {
        var base = "file://" + repoPath + "/icons/type/";
        if (!entry)
            return base + "file.svg";
        if (entry.dir)
            return base + (entry.link ? "folderopen" : "folder") + ".svg";
        if (entry.link)
            return base + "link.svg";
        var byCategory = {
            "image": "image", "video": "video", "audio": "audio",
            "pdf": "pdf", "document": "document", "ebook": "document",
            "spreadsheet": "spreadsheet", "presentation": "presentation",
            "archive": "archive", "code": "code", "config": "config",
            "font": "font", "app": "app", "disk": "disk",
            "hidden": "hidden", "file": "file"
        };
        return base + (byCategory[entry.cat] || "file") + ".svg";
    }

    // The kind of an entry in a word: a folder, a link, or its ending.
    function typeText(entry) {
        if (!entry)
            return "";
        if (entry.dir)
            return entry.link ? "Folder link" : "Folder";
        if (entry.link)
            return "Link";
        if (entry.ext && String(entry.ext).length > 0)
            return String(entry.ext).toUpperCase();
        return "File";
    }

    // The moment an entry was last changed, as the helper tells it
    // (seconds since the epoch).
    function compareText(a, b) {
        var x = String(a || "").toLowerCase();
        var y = String(b || "").toLowerCase();
        return x < y ? -1 : x > y ? 1 : 0;
    }

    // The entries in the order the chosen column asks for: folders
    // first, then by that column (backwards when sortDesc), with the
    // name as the tiebreak so equal rows keep a steady place.
    function sortedEntries(list) {
        var by = sortKey;
        var dir = sortDesc ? -1 : 1;
        var arr = (list || []).slice();
        arr.sort(function (a, b) {
            if (a.dir !== b.dir)
                return a.dir ? -1 : 1;
            var r = 0;
            if (by === "size")
                r = (Number(a.size) || 0) - (Number(b.size) || 0);
            else if (by === "mtime")
                r = (Number(a.mtime) || 0) - (Number(b.mtime) || 0);
            else if (by === "type") {
                r = compareText(typeText(a), typeText(b));
                if (r === 0)
                    r = compareText(a.ext, b.ext);
            } else {
                r = compareText(a.name, b.name);
            }
            if (r !== 0)
                return r * dir;
            return compareText(a.name, b.name);
        });
        return arr;
    }

    // A click on a column heading: the same column turns around,
    // a new one starts forwards. The list goes back to its top.
    function toggleSort(key) {
        if (sortKey === key) {
            sortDesc = !sortDesc;
        } else {
            sortKey = key;
            sortDesc = false;
        }
        entries = sortedEntries(entries);
        fileGrid.contentY = 0;
    }

    function dateText(mtime) {
        var stamp = Number(mtime) || 0;
        if (stamp <= 0)
            return "";
        return Qt.formatDateTime(new Date(stamp * 1000), "yyyy-MM-dd hh:mm");
    }

    // Typing over the files: go to the entry whose name starts with
    // what was typed. A folder is entered (or picked, when a folder
    // is asked for), a file is picked out.
    function typeAheadGo() {
        var needle = typeBuffer.toLowerCase();
        if (needle.length === 0)
            return;
        for (var i = 0; i < entries.length; i++) {
            var entry = entries[i];
            if (String(entry.name || "").toLowerCase().indexOf(needle) !== 0)
                continue;
            if (entry.dir) {
                if (mode === "directory")
                    selectedPaths = [entry.path];
                else
                    navigate(entry.path);
            } else if (mode !== "directory" && mode !== "savefiles") {
                selectedPaths = [entry.path];
            }
            return;
        }
    }

    function sizeText(size) {
        var value = Number(size) || 0;
        var units = ["B", "KiB", "MiB", "GiB", "TiB"];
        for (var i = 0; i < units.length; i++) {
            if (value < 1024 || i === units.length - 1)
                return (i === 0 ? Math.round(value) : value.toFixed(1)) + " " + units[i];
            value /= 1024;
        }
        return value + " B";
    }

    Process {
        id: listProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.listOut.push(data)
        }
        onExited: (exitCode) => {
            // The folder moved on while this listing ran: its answer
            // is stale, ask again for the folder in hand.
            if (root.listRunFolder !== root.folder) {
                root.loadEntries();
                return;
            }
            var res = root.parseOut(root.listOut);
            var all = res && res.entries ? res.entries : [];
            all = root.sortedEntries(all);
            var shown = [];
            for (var i = 0; i < all.length; i++) {
                if (root.entryShown(all[i]))
                    shown.push(all[i]);
            }
            root.entries = shown;
        }
    }

    Process {
        id: placesProc
        command: [root.helper, "places"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.placesOut.push(data)
        }
        onExited: (exitCode) => {
            var res = root.parseOut(root.placesOut);
            root.places = res && res.places ? res.places : [];
        }
    }

    Process {
        id: mountsProc
        command: [root.helper, "mounts"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.mountsOut.push(data)
        }
        onExited: (exitCode) => {
            var res = root.parseOut(root.mountsOut);
            var all = res && res.mounts ? res.mounts : [];
            var junk = { "/proc": true, "/sys": true, "/dev": true,
                         "/dev/pts": true, "/dev/shm": true, "/run": true };
            var shown = [];
            for (var i = 0; i < all.length; i++) {
                var m = all[i];
                var p = String(m.path || "");
                if ((Number(m.total) || 0) <= 0 || junk[p]
                        || p.indexOf("/proc/") === 0 || p.indexOf("/sys/") === 0)
                    continue;
                shown.push(m);
            }
            shown.sort(function (a, b) {
                if (a.path === "/")
                    return -1;
                if (b.path === "/")
                    return 1;
                return String(a.label).toLowerCase()
                    < String(b.label).toLowerCase() ? -1 : 1;
            });
            root.devices = shown;
        }
    }

    Process {
        id: statProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.statOut.push(data)
        }
        onExited: (exitCode) => {
            var res = root.parseOut(root.statOut);
            if (res && res.ok && res.entry && res.entry.dir) {
                // A folder stands where the file should go: replacing
                // it is not on offer.
                root.message = "\"" + root.pendingFilename + "\" is a folder.";
            } else if (res && res.ok) {
                // Warn first: saving now replaces the file that is
                // already there. Nothing is finished until the user
                // chooses Replace in the popup.
                root.confirmShown = true;
            } else {
                root.finish(0, [root.pendingUri]);
            }
        }
    }

    // Answers goToTypedPath(): stage 0 stats the typed place itself,
    // stage 1 (save dialog, place not there yet) stats its folder.
    Process {
        id: pathProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.pathOut.push(data)
        }
        onExited: (exitCode) => {
            var res = root.parseOut(root.pathOut);
            var target = root.pendingTypedPath;

            if (root.pendingTypedStage === 0 && res && res.ok) {
                if (res.entry && res.entry.dir) {
                    root.navigate(target);
                    root.pathInput.text = root.folder;
                } else if (root.mode === "directory") {
                    root.navigate(root.parentOf(target));
                    root.pathInput.text = root.folder;
                    root.message = "That is a file. Please choose a folder.";
                } else if (root.mode === "savefiles") {
                    // The answer is the folder, never a picked file.
                    root.navigate(root.parentOf(target));
                    root.pathInput.text = root.folder;
                    root.message = "That is a file, not a folder.";
                } else {
                    var parent = root.parentOf(target);
                    if (parent !== root.folder)
                        root.navigate(parent);
                    root.selectedPaths = [target];
                    root.pathInput.text = root.folder;
                    if (root.mode === "save")
                        root.fillNameBoxes(root.baseOf(target));
                    else if (root.mode === "open" && !root.multiple)
                        root.finish(0, [root.uriFor(target)]);
                }
                return;
            }

            if (root.mode === "save") {
                if (root.pendingTypedStage === 0) {
                    root.pendingTypedStage = 1;
                    root.pathOut = [];
                    root.pathProc.command = [root.helper, "stat", root.parentOf(target)];
                    root.pathProc.running = true;
                    return;
                }
                if (res && res.ok && res.entry && res.entry.dir) {
                    var into = root.parentOf(target);
                    if (into !== root.folder)
                        root.navigate(into);
                    root.fillNameBoxes(root.baseOf(target));
                    root.pathInput.text = root.folder;
                    root.message = "";
                } else {
                    root.message = "No such folder for that name: " + target;
                    root.pathInput.text = root.folder;
                }
                return;
            }

            root.message = "No such folder or file: " + target;
            root.pathInput.text = root.folder;
        }
    }

    // --- an icon button ----------------------------------------------------
    // Icon only, no label: what the button does is told by `toolTip`,
    // shown under the button while the pointer rests on it. The white
    // uiw/ set is used on the blue primary buttons, ui/ on the others.
    component ChooserButton: Rectangle {
        id: buttonRoot
        property string toolTip: ""
        property string icon: ""
        property bool primary: false
        property bool enabledButton: true
        signal clicked
        implicitWidth: 36
        implicitHeight: 36
        radius: 8
        color: !enabledButton ? root.surface
            : primary ? root.accent
            : buttonMouse.containsMouse ? root.surfaceHover : root.surface
        border.width: 1
        border.color: primary ? root.accent : root.border
        opacity: enabledButton ? 1 : 0.45

        Image {
            anchors.centerIn: parent
            width: 20
            height: 20
            source: "file://" + root.repoPath + "/icons/"
                + (buttonRoot.primary && buttonRoot.enabledButton ? "uiw/" : "ui/")
                + buttonRoot.icon + ".svg"
            smooth: true
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            enabled: parent.enabledButton
            cursorShape: Qt.PointingHandCursor
            onClicked: buttonRoot.clicked()
        }

        Rectangle {
            visible: buttonRoot.toolTip.length > 0 && buttonMouse.containsMouse
            anchors.top: parent.bottom
            anchors.topMargin: 4
            anchors.horizontalCenter: parent.horizontalCenter
            width: tipText.implicitWidth + 16
            height: 22
            radius: 5
            color: root.surfaceHover
            border.width: 1
            border.color: root.border
            z: 20

            Text {
                id: tipText
                anchors.centerIn: parent
                text: buttonRoot.toolTip
                color: root.text
                font.pixelSize: 11
            }
        }
    }

    // One clickable column heading: clicking it sorts by that
    // column, clicking again turns the order around. The column in
    // use carries a small arrow, turned for the backwards order.
    component ColumnHeader: Item {
        property string label: ""
        property string sortField: "name"
        property bool rightAlign: false
        readonly property bool active: root.sortKey === sortField

        Row {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: rightAlign ? undefined : parent.left
            anchors.right: rightAlign ? parent.right : undefined
            spacing: 4

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: parent.parent.label
                color: parent.parent.active ? root.accent
                    : headerMouse.containsMouse ? root.text : root.textDim
                font.pixelSize: 11
                font.bold: true
            }

            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: 11
                height: 11
                visible: parent.parent.active
                rotation: root.sortDesc ? 180 : 0
                source: "file://" + root.repoPath + "/icons/ui/chevdown.svg"
                smooth: true
            }
        }

        MouseArea {
            id: headerMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleSort(parent.sortField)
        }
    }

    // The column headings of the details view, standing over the
    // columns the rows below carry.
    component DetailsHeader: Rectangle {
        height: 28
        color: "transparent"

        Row {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            spacing: 12

            Item { width: 22; height: 1 }

            ColumnHeader {
                width: parent.width - 410
                height: parent.height
                label: "Name"
                sortField: "name"
            }

            ColumnHeader {
                width: 90
                height: parent.height
                label: "Size"
                sortField: "size"
                rightAlign: true
            }

            ColumnHeader {
                width: 110
                height: parent.height
                label: "Type"
                sortField: "type"
            }

            ColumnHeader {
                width: 140
                height: parent.height
                label: "Modified"
                sortField: "mtime"
            }
        }
    }

    // The headings of the list view: its two columns, Name and Size,
    // over the same layout the list rows carry.
    component ListHeader: Rectangle {
        height: 28
        color: "transparent"

        Row {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            spacing: 12

            Item { width: 22; height: 1 }

            ColumnHeader {
                width: parent.width - 140
                height: parent.height
                label: "Name"
                sortField: "name"
            }

            ColumnHeader {
                width: 94
                height: parent.height
                label: "Size"
                sortField: "size"
                rightAlign: true
            }
        }
    }

    // --- the window --------------------------------------------------------
    FloatingWindow {
        title: Quickshell.env("BATIK_CHOOSER_TITLE") || "Save"
        implicitWidth: 960
        implicitHeight: 556
        minimumSize: Qt.size(720, 460)
        color: root.bg

        onClosed: root.finish(1, [])

        Item {
            anchors.fill: parent

            // Sidebar: places and devices.
            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 212
                color: root.surface

                Column {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 6

                    Text {
                        text: "PLACES"
                        color: root.textDim
                        font.pixelSize: 11
                        font.bold: true
                        font.letterSpacing: 1.2
                        bottomPadding: 6
                    }

                    Repeater {
                        model: root.places
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 34
                            radius: 8
                            color: mouse.containsMouse ? root.surfaceHover
                                : root.folder === modelData.path ? root.border : "transparent"

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                width: 17
                                height: 17
                                source: root.placeIcon(modelData.icon)
                                smooth: true
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 40
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                text: modelData.label
                                color: root.text
                                font.pixelSize: 13
                                elide: Text.ElideRight
                            }

                            MouseArea {
                                id: mouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.navigate(modelData.path)
                            }
                        }
                    }

                    Text {
                        topPadding: 18
                        bottomPadding: 6
                        text: "DEVICES"
                        color: root.textDim
                        font.pixelSize: 11
                        font.bold: true
                        font.letterSpacing: 1.2
                    }

                    Repeater {
                        model: root.devices
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 34
                            radius: 8
                            color: mouse.containsMouse ? root.surfaceHover
                                : root.folder === modelData.path ? root.border : "transparent"

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                width: 18
                                height: 18
                                source: root.deviceIcon()
                                smooth: true
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 42
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                spacing: 0

                                Text {
                                    width: parent.width
                                    text: modelData.label
                                    color: root.text
                                    font.pixelSize: 13
                                    elide: Text.ElideRight
                                }

                                Text {
                                    width: parent.width
                                    text: modelData.path
                                    color: root.textDim
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                }
                            }

                            MouseArea {
                                id: mouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.navigate(modelData.path)
                            }
                        }
                    }
                }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.leftMargin: 212
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 1
                color: root.border
            }

            // The files of the folder in hand; the save controls on top.
            // The whole column stands inside a padding of its own, with
            // breathing room between its parts.
            Column {
                anchors.left: parent.left
                anchors.leftMargin: 212 + 1 + 16
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.top: parent.top
                anchors.topMargin: 14
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                spacing: 12

                // Header: up, the place itself, and the view choice.
                Row {
                    width: parent.width
                    height: 40
                    spacing: 10

                    ChooserButton {
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: "Up"
                        icon: "up"
                        enabledButton: root.folder !== "/"
                        onClicked: root.goUp()
                    }

                    // The place being looked at, editable: type a
                    // folder or file path and press Enter to go
                    // there (Ctrl+L jumps into this box).
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 92
                        height: 36
                        radius: 8
                        color: root.surface
                        border.width: 1
                        border.color: pathInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: pathInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            text: root.folder
                            color: root.text
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            selectByMouse: true
                            onAccepted: root.goToTypedPath()
                            onActiveFocusChanged: {
                                if (!activeFocus)
                                    text = root.folder;
                            }
                        }
                    }

                    Shortcut {
                        sequence: "Ctrl+L"
                        onActivated: {
                            pathInput.forceActiveFocus();
                            pathInput.selectAll();
                        }
                    }

                    ChooserButton {
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: root.viewMode === "list" ? "Grid view"
                            : root.viewMode === "grid" ? "Details view"
                            : "List view"
                        icon: root.viewMode === "list" ? "grid"
                            : root.viewMode === "grid" ? "details" : "list"
                        onClicked: root.viewMode = root.viewMode === "list"
                            ? "grid" : root.viewMode === "grid"
                            ? "details" : "list"
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: root.border
                }

                // The name of the file to save, in its own two boxes,
                // with Save (or Open/Choose) and Cancel beside them.
                // Outside the save dialog the boxes are hidden and only
                // the buttons stand in this row.
                Row {
                    width: parent.width
                    height: 40
                    spacing: 10

                    Text {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Name:"
                        color: root.textDim
                        font.pixelSize: 12
                    }

                    Rectangle {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 340
                        height: 36
                        radius: 8
                        color: root.surface
                        border.width: 1
                        border.color: nameInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: nameInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            color: root.text
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            onAccepted: root.accept()
                        }
                    }

                    Text {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Extension:"
                        color: root.textDim
                        font.pixelSize: 12
                    }

                    Rectangle {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        width: 120
                        height: 36
                        radius: 8
                        color: root.surface
                        border.width: 1
                        border.color: extInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: extInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            color: root.text
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            onAccepted: root.accept()
                        }
                    }

                    ChooserButton {
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: root.mode === "directory" ? "Choose"
                            : root.mode === "savefiles" ? "Save"
                            : root.mode === "open" ? "Open" : "Save"
                        icon: root.mode === "open" || root.mode === "directory"
                            ? "folderopen" : "save"
                        primary: true
                        onClicked: root.accept()
                    }

                    ChooserButton {
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: "Cancel"
                        icon: "close"
                        onClicked: root.finish(1, [])
                    }
                }

                Text {
                    visible: root.message.length > 0
                    width: parent.width
                    height: root.message.length > 0 ? 24 : 0
                    leftPadding: 2
                    text: root.message
                    color: root.danger
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: root.border
                }

                // The column headings of the details view.
                DetailsHeader {
                    visible: root.viewMode === "details"
                    width: parent.width
                }

                // The column headings of the list view.
                ListHeader {
                    visible: root.viewMode === "list"
                    width: parent.width
                }

                // The files of the folder, as a list, a grid or details.
                GridView {
                    id: fileGrid
                    width: parent.width
                    height: parent.height - 40 - 1 - 40 - 1
                        - (root.message.length > 0 ? 24 : 0)
                        - (root.viewMode !== "grid" ? 28 : 0)
                        - 12 * (4 + (root.message.length > 0 ? 1 : 0)
                               + (root.viewMode !== "grid" ? 1 : 0))
                    clip: true
                    cellWidth: root.viewMode === "grid" ? 120 : width
                    cellHeight: root.viewMode === "grid" ? 104 : 34
                    model: root.entries

                    // Typing over the files goes to the matching entry;
                    // "/" jumps into the path box. The fields keep
                    // their own typing: the keys only come here while
                    // the list holds the focus.
                    focus: true
                    Keys.onPressed: (event) => {
                        if (event.key === Qt.Key_Slash) {
                            pathInput.forceActiveFocus();
                            pathInput.selectAll();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return
                                || event.key === Qt.Key_Enter) {
                            if (root.selectedPaths.length > 0
                                    && root.typeBuffer.length > 0) {
                                var picked = root.selectedPaths[0];
                                if (root.mode === "save")
                                    root.fillNameBoxes(root.baseOf(picked));
                                else if (root.mode === "open"
                                         && !root.multiple)
                                    root.finish(0, [root.uriFor(picked)]);
                                event.accepted = true;
                            }
                            return;
                        }
                        if (event.text && event.text.length === 1
                                && event.text >= " ") {
                            root.typeBuffer += event.text;
                            root.typeAheadGo();
                            typeTimer.restart();
                            event.accepted = true;
                        }
                    }

                    Timer {
                        id: typeTimer
                        interval: 1000
                        repeat: false
                        onTriggered: root.typeBuffer = ""
                    }

                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        width: fileGrid.cellWidth
                        height: fileGrid.cellHeight
                        radius: 8
                        readonly property bool chosen:
                            root.selectedPaths.indexOf(modelData.path) >= 0
                        color: chosen ? root.border
                            : rowMouse.containsMouse ? root.surfaceHover : "transparent"

                        // List layout: one line per file.
                        Row {
                            visible: root.viewMode === "list"
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 12

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 22
                                height: 22
                                source: root.entryIcon(modelData)
                                smooth: true
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 140
                                text: modelData.name
                                color: root.text
                                font.pixelSize: 13
                                elide: Text.ElideRight
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 94
                                horizontalAlignment: Text.AlignRight
                                text: modelData.dir ? "" : root.sizeText(modelData.size)
                                color: root.textDim
                                font.pixelSize: 12
                            }
                        }

                        // Details layout: the name with its size, kind
                        // and change moment, in fixed columns.
                        Row {
                            visible: root.viewMode === "details"
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 12

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 22
                                height: 22
                                source: root.entryIcon(modelData)
                                smooth: true
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 410
                                text: modelData.name
                                color: root.text
                                font.pixelSize: 13
                                elide: Text.ElideRight
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 90
                                horizontalAlignment: Text.AlignRight
                                text: modelData.dir ? "" : root.sizeText(modelData.size)
                                color: root.textDim
                                font.pixelSize: 12
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 110
                                text: root.typeText(modelData)
                                color: root.textDim
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 140
                                text: root.dateText(modelData.mtime)
                                color: root.textDim
                                font.pixelSize: 12
                            }
                        }

                        // Grid layout: a big mark over the name.
                        Column {
                            visible: root.viewMode === "grid"
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            Image {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 48
                                height: 48
                                source: root.entryIcon(modelData)
                                smooth: true
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData.name
                                color: root.text
                                font.pixelSize: 12
                                elide: Text.ElideRight
                                maximumLineCount: 2
                                wrapMode: Text.Wrap
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                // The list takes the keys: typing now
                                // goes to the matching entry.
                                fileGrid.forceActiveFocus();
                                if (modelData.dir) {
                                    // In the folder picker a click
                                    // picks the folder itself; in the
                                    // other dialogs folders are only
                                    // entered, by double-clicking.
                                    if (root.mode === "directory")
                                        root.selectedPaths = [modelData.path];
                                    return;
                                }
                                // A single click only picks the file
                                // out. In the save dialog it must not
                                // overwrite the name that was typed.
                                if (root.multiple) {
                                    var at = root.selectedPaths.indexOf(modelData.path);
                                    if (at >= 0)
                                        root.selectedPaths.splice(at, 1);
                                    else
                                        root.selectedPaths.push(modelData.path);
                                    root.selectedPaths = root.selectedPaths.slice();
                                } else {
                                    root.selectedPaths = [modelData.path];
                                }
                            }
                            onDoubleClicked: {
                                if (modelData.dir) {
                                    root.navigate(modelData.path);
                                } else if (root.mode === "save") {
                                    root.fillNameBoxes(String(modelData.name));
                                } else if (root.mode === "open" && !root.multiple) {
                                    root.finish(0, [root.uriFor(modelData.path)]);
                                }
                            }
                        }
                    }
                }
            }
        }

        // Warning, asked before a file that is already there is
        // replaced by the save: Replace goes ahead, Cancel goes back
        // to the dialog with the name boxes as they were.
        Rectangle {
            visible: root.confirmShown
            anchors.fill: parent
            color: "#000000"
            opacity: 0.35
            z: 9

            MouseArea { anchors.fill: parent }
        }

        Rectangle {
            visible: root.confirmShown
            anchors.centerIn: parent
            width: 410
            height: 176
            radius: 12
            color: root.surface
            border.width: 1
            border.color: root.border
            z: 10

            Column {
                anchors.fill: parent
                anchors.margins: 20
                spacing: 14

                Row {
                    width: parent.width
                    spacing: 10

                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22
                        height: 22
                        source: "file://" + root.repoPath + "/icons/ui/exclamation.svg"
                        smooth: true
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 32
                        text: "Replace the existing file?"
                        color: root.text
                        font.pixelSize: 16
                        font.bold: true
                    }
                }

                Text {
                    width: parent.width
                    text: "\"" + root.pendingFilename + "\" already exists in this folder. Saving will replace it, and the file that is there now will be gone."
                    color: root.text
                    font.pixelSize: 13
                    wrapMode: Text.Wrap
                }

                Row {
                    spacing: 10

                    ChooserButton {
                        toolTip: "Replace"
                        icon: "save"
                        primary: true
                        onClicked: {
                            root.confirmShown = false;
                            root.finish(0, [root.pendingUri]);
                        }
                    }

                    ChooserButton {
                        toolTip: "Cancel"
                        icon: "close"
                        onClicked: root.confirmShown = false
                    }
                }
            }
        }

        Component.onCompleted: {
            var suggested = Quickshell.env("BATIK_CHOOSER_NAME") || "";
            var parts = root.splitNameExt(suggested);
            nameInput.text = parts.name;
            extInput.text = parts.ext;
            placesOut = [];
            placesProc.running = true;
            mountsOut = [];
            mountsProc.running = true;
            root.navigate(root.folder === "" ? root.home : root.folder);
            // navigate() leaves an unchanged folder alone, so the
            // first listing is asked for directly as well.
            root.loadEntries();
        }
    }
}
