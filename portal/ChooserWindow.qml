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
// on its own. The user's UI settings (theme, accent, font, radius,
// view defaults, icon theme) are read by the backend from the same
// settings file the main window uses and handed over here, and the
// palettes of lib/Theme.qml are written out for both colour schemes.
ShellRoot {
    id: root

    // The ask, from the environment the backend set.
    readonly property string mode: Quickshell.env("BATIK_CHOOSER_MODE") || "save"
    readonly property string helper: Quickshell.env("BATIK_CHOOSER_HELPER") || ""
    // The answer line must carry this token, so nothing a path echoes into
    // the log can be taken for the dialog's answer.
    readonly property string resultToken: Quickshell.env("BATIK_CHOOSER_TOKEN") || ""
    readonly property string home: Quickshell.env("HOME") || "/"
    readonly property bool multiple: (Quickshell.env("BATIK_CHOOSER_MULTI") || "0") === "1"
    readonly property var filterPatterns: {
        try {
            return JSON.parse(Quickshell.env("BATIK_CHOOSER_FILTERS") || "[]");
        } catch (e) {
            return [];
        }
    }

    // The user's UI settings, picked out by the backend (see there).
    readonly property var uiSettings: {
        try {
            var parsed = JSON.parse(Quickshell.env("BATIK_CHOOSER_UI") || "{}");
            return parsed && typeof parsed === "object" ? parsed : {};
        } catch (e) {
            return {};
        }
    }
    readonly property string uiTheme: String(uiSettings.theme || "dark")
    readonly property string uiAccentName: String(uiSettings.accentName || "blue")
    readonly property string uiIconTheme: String(uiSettings.iconTheme || "batik")

    // What the helper finds out about the desktop, for the "system"
    // choices among the settings above.
    property string detectedScheme: ""
    property string detectedAccent: ""
    property string detectedIconTheme: ""
    property var iconPaths: ({})
    property int iconRevision: 0

    property string folder: Quickshell.env("BATIK_CHOOSER_DIR") || home
    property var places: []
    property var devices: []
    property var entries: []
    property var selectedPaths: []
    property string message: ""
    property bool done: false
    // "list", "grid" or "details": the shape of the file area. The
    // dialog opens in the view it was last closed in, else in the
    // user's default view (compact has no portal equivalent and uses
    // the list view), else in the details view.
    property string viewMode: {
        var last = String(uiSettings.lastView || "");
        if (["list", "grid", "details"].indexOf(last) >= 0)
            return last;
        var def = String(uiSettings.defaultViewMode || "details");
        if (def === "compact")
            def = "list";
        return ["list", "grid", "details"].indexOf(def) >= 0 ? def : "details";
    }
    // The column the files are sorted by ("name", "size", "type" or
    // "mtime"), and whether that order runs backwards. The dialog
    // opens with the sort it was last closed in, else the user's
    // default sort, else by modified time, oldest first. Folders stay
    // first (when the settings want them first); the direction turns
    // the column itself.
    property string sortKey: {
        var last = String(uiSettings.lastSortKey || "");
        if (["name", "size", "type", "mtime"].indexOf(last) >= 0)
            return last;
        var def = String(uiSettings.defaultSortKey || "mtime");
        return ["name", "size", "type", "mtime"].indexOf(def) >= 0 ? def : "mtime";
    }
    property bool sortDesc: typeof uiSettings.lastSortDesc === "boolean"
        ? uiSettings.lastSortDesc
        : String(uiSettings.defaultSortOrder || "asc") === "desc"
    readonly property bool showHiddenUi: uiSettings.showHidden === true
    readonly property bool foldersFirstUi: uiSettings.foldersFirst !== false
    // The height of a list row, from the settings (default 32).
    readonly property int rowHeightUi: Math.max(24, Math.min(64,
        Number(uiSettings.rowHeight) > 0 ? Number(uiSettings.rowHeight) : 32))
    // What was typed over the files, looking for a name that starts
    // with it. Cleared when the typing rests.
    property string typeBuffer: ""
    // --- folder name completion for the path box -----------------------
    // While a path is typed, the folders of the folder the typed part
    // names stand under the box. The listing of that folder is asked
    // of the helper; an answer that comes after the typing moved on is
    // dropped.
    property var pathSuggestions: []
    property int pathSuggestIndex: 0
    property string suggestRunDir: ""
    property string suggestRunQuery: ""
    property int suggestRunGen: -1
    property int suggestGen: 0
    property string pendingSuggestDir: ""
    property string pendingSuggestQuery: ""
    property bool pathSuggestQuiet: false
    // An arrow picked a suggestion out; Enter may take it. Plain Enter
    // always goes where the typed path says.
    property bool pathSuggestPicked: false
    property var suggestOut: []
    // While saving: asking before a file that is already there is
    // replaced by the save.
    property bool confirmShown: false
    property string pendingUri: ""
    property string pendingFilename: ""
    // The folder a pending save (or typed path) belongs to, with the
    // navigation generation: an answer arriving after the user has
    // moved on must not be acted on.
    property string pendingFolder: ""
    property int pendingGen: -1
    // Per-request tokens: a stopped or superseded helper process whose
    // answer still lands later must not be taken for the current ask.
    property int statToken: 0
    property int statRunToken: -1
    property int pathToken: 0
    property int pathRunToken: -1
    property int mkdirToken: 0
    property int mkdirRunToken: -1
    // The new-folder prompt (save dialog): a name is asked for, the
    // folder is made in the folder in hand, and the dialog goes into
    // it. The generation guards the helper's answer like the save
    // check's.
    property bool newFolderShown: false
    property string newFolderError: ""
    property string mkdirFolder: ""
    property string mkdirPath: ""
    property int mkdirGen: -1
    // While a card stands over the dialog the fields behind it take no
    // input, so the pending save cannot go stale under the question.
    readonly property bool modalOpen: root.confirmShown || root.newFolderShown

    // ------------------------------------------------------------ the look
    // The palette of the theme the user chose, as lib/Theme.qml writes
    // it. "system" follows the colour scheme of the desktop, which
    // the platform knows first and the helper otherwise.
    readonly property bool dark: {
        if (uiTheme === "dark")
            return true;
        if (uiTheme !== "system")
            return false;
        try {
            var scheme = Qt.styleHints.colorScheme;
            if (scheme === Qt.ColorScheme.Dark)
                return true;
            if (scheme === Qt.ColorScheme.Light)
                return false;
        } catch (e) {
        }
        return detectedScheme !== "light";
    }
    readonly property color bg: dark ? "#161a21" : "#f7f9fc"
    readonly property color surface: dark ? "#1b2029" : "#ffffff"
    readonly property color surfaceHover: dark ? "#29303d" : "#e6ebf3"
    readonly property color text: dark ? "#e7edf5" : "#1c2128"
    readonly property color textDim: dark ? "#97a3b6" : "#57606c"
    readonly property color border: dark ? "#2a313d" : "#d5dbe5"
    readonly property color danger: dark ? "#f4685f" : "#cf222e"
    readonly property color crimson: "#dc143c"

    // The accent of the user. A name that is not one of the accents
    // (the name comes from a file) falls back to blue; "system" takes
    // the accent of the desktop when the helper found one.
    readonly property var accentMap: ({
        "blue": "#4c8dff", "teal": "#2fb8a6", "green": "#3fb950",
        "amber": "#e3b341", "orange": "#f0883e", "red": "#f4685f",
        "pink": "#e07ad6", "purple": "#a371f7", "grey": "#8b98a9"
    })
    readonly property color accent: {
        if (uiAccentName === "system" && detectedAccent.length > 0)
            return detectedAccent;
        return Object.prototype.hasOwnProperty.call(accentMap, uiAccentName)
            ? accentMap[uiAccentName] : accentMap["blue"];
    }
    // The colour of the text that is drawn on the accent.
    readonly property color accentText: {
        var luminance = 0.2126 * accent.r + 0.7152 * accent.g + 0.0722 * accent.b;
        return luminance > 0.55 ? "#101418" : "#ffffff";
    }

    // Font sizes. The main window's fontSize (16 by default) stands
    // three over the dialog's own, so the values the dialog has always
    // used stay when nothing was chosen.
    readonly property int fontBase: {
        var wanted = Number(uiSettings.fontSize);
        if (!(wanted > 0))
            wanted = 16;
        return Math.max(9, Math.min(30, wanted - 3));
    }
    readonly property int fontSmall: Math.max(8, fontBase - 2)
    readonly property int fontMid: Math.max(8, fontBase - 1)
    readonly property int fontLarge: fontBase + 3

    // Corner radii: the dialog's own eight (and twelve for the big
    // cards), grown by the radius of the settings.
    readonly property int uiRadius: 8 + Math.max(0, Math.min(24,
        Number(uiSettings.radius) > 0 ? Number(uiSettings.radius) : 0))
    readonly property int uiRadiusSmall: Math.max(2, Math.round(uiRadius * 0.6))
    readonly property int uiRadiusLarge: uiRadius + 4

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
        // backend can remember it for the next dialog — with the view
        // and the sort, as they stand now. Every way out (accept,
        // cancel, closing the window) comes through here.
        console.log("CHOOSERRESULT "
            + (root.resultToken.length > 0 ? root.resultToken + " " : "")
            + JSON.stringify(
            { "response": response, "uris": uris,
              "view": root.viewMode, "sortKey": root.sortKey,
              "sortDesc": root.sortDesc,
              "folder": (root.mode === "directory" && root.selectedPaths.length > 0
                  && root.parentOf(root.selectedPaths[0]) === root.folder)
                  ? root.selectedPaths[0] : root.folder }));
        Qt.quit();
    }

    // Bumped on every navigation: answers in flight for a folder
    // that is no longer on show become stale and are dropped.
    property int navGeneration: 0

    function navigate(path) {
        if (!path || path === folder)
            return;
        // A save check or typed-path stat still running belongs to
        // the folder being left; its answer must not finish anything.
        statProc.running = false;
        pathProc.running = false;
        mkdirProc.running = false;
        statToken += 1;
        pathToken += 1;
        mkdirToken += 1;
        newFolderShown = false;
        pendingTypedPath = "";
        heldTypedPath = "";
        clearPathSuggest();
        pathSuggestPicked = false;
        suggestTimer.stop();
        suggestGen += 1;
        typeBuffer = "";
        typeTimer.stop();
        navGeneration += 1;
        folder = path;
        pathInput.text = folder;
        // The old folder's entries must not stay clickable while its
        // replacement is on the way.
        entries = [];
        fileGrid.currentIndex = -1;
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
    // A corrected typed path arriving while a stat is in flight is
    // held here, newest first, and taken up when that stat lands.
    property string heldTypedPath: ""
    // The folder the listing in flight belongs to.
    property string listRunFolder: ""
    property int pendingTypedStage: 0
    property int pathRunGen: -1
    property var pathOut: []

    function normalizeTypedPath(raw) {
        var p = String(raw || "").trim();
        if (p.indexOf("file://") === 0) {
            var rest = p.substring(7);
            if (rest.indexOf("localhost/") === 0)
                rest = rest.substring(9);
            else if (rest.charAt(0) !== "/")
                // Another host is not a place on this machine.
                return folder;
            try { rest = decodeURIComponent(rest); } catch (e) { }
            p = rest;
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

    // --- completing a folder name in the path box ----------------------
    // The folder the typed part before the last slash names, with "~"
    // and the folder in hand for a relative path.
    function resolveDirPart(dirPart) {
        var p = String(dirPart || "");
        if (p === "~")
            p = home;
        else if (p.indexOf("~/") === 0)
            p = home + p.substring(1);
        if (p.length === 0)
            p = folder;
        else if (p.charAt(0) !== "/")
            p = (folder === "/" ? "" : folder) + "/" + p;
        var parts = [];
        var segs = p.split("/");
        for (var i = 0; i < segs.length; i++) {
            if (segs[i] === "" || segs[i] === ".")
                continue;
            if (segs[i] === "..")
                parts.pop();
            else
                parts.push(segs[i]);
        }
        return "/" + parts.join("/");
    }

    // The folder to look in and the part of the name still being typed.
    function pathSuggestSpec(raw) {
        var text = String(raw || "");
        var cut = text.lastIndexOf("/");
        var dirPart = cut >= 0 ? (cut === 0 ? "/" : text.substring(0, cut)) : "";
        var query = cut >= 0 ? text.substring(cut + 1) : text;
        if (cut < 0 && text.charAt(0) === "~") {
            dirPart = "~";
            query = text.substring(1);
        }
        return { "dir": resolveDirPart(dirPart), "query": query };
    }

    function clearPathSuggest() {
        pathSuggestions = [];
        pathSuggestIndex = 0;
        pathSuggestPicked = false;
    }

    function refreshPathSuggest() {
        if (pathSuggestQuiet)
            return;
        // Old suggestions never outlive the text they were for.
        clearPathSuggest();
        if (!pathInput.activeFocus
                || String(pathInput.text) === String(folder)) {
            suggestGen += 1;
            return;
        }
        var spec = pathSuggestSpec(pathInput.text);
        pendingSuggestDir = spec.dir;
        pendingSuggestQuery = spec.query;
        suggestGen += 1;
        suggestTimer.restart();
    }

    function startPathSuggest() {
        if (pathSuggestQuiet || suggestProc.running || !pathInput.activeFocus
                || String(pathInput.text) === String(folder))
            return;
        suggestRunDir = pendingSuggestDir;
        suggestRunQuery = pendingSuggestQuery;
        suggestRunGen = suggestGen;
        suggestOut = [];
        suggestProc.command = [helper, "list", suggestRunDir];
        suggestProc.running = true;
    }

    // A click or Tab on a suggestion puts the folder into the box. The
    // trailing slash leaves the box ready for a name below it. A stale
    // suggestion (the text moved on) is not taken.
    function acceptPathSuggestion(index) {
        if (pathSuggestions.length === 0)
            return "";
        var spec = pathSuggestSpec(pathInput.text);
        if (spec.dir !== pendingSuggestDir || spec.query !== pendingSuggestQuery) {
            clearPathSuggest();
            return "";
        }
        var at = index === undefined ? pathSuggestIndex : index;
        if (at < 0 || at >= pathSuggestions.length)
            at = 0;
        var picked = pathSuggestions[at];
        var parent = parentOf(picked.path);
        if (parent !== spec.dir
                || String(picked.name).toLowerCase().indexOf(spec.query.toLowerCase()) !== 0) {
            clearPathSuggest();
            return "";
        }
        pathSuggestQuiet = true;
        pathInput.text = picked.path + "/";
        pathSuggestQuiet = false;
        clearPathSuggest();
        return picked.path;
    }

    function goToTypedPath() {
        var target = normalizeTypedPath(pathInput.text);
        if (pathProc.running) {
            // Hold the newest path; it replaces the one in flight
            // when that answer lands, instead of being dropped.
            heldTypedPath = target;
            return;
        }
        startTypedStat(target, 0);
    }

    function startTypedStat(target, stage) {
        pendingTypedPath = target;
        pendingTypedStage = stage;
        pathRunGen = navGeneration;
        pathToken += 1;
        pathRunToken = pathToken;
        pathOut = [];
        pathProc.command = [helper, "stat", stage === 1 ? parentOf(target) : target];
        pathProc.running = true;
    }

    // --- creating a folder (save dialog) -------------------------------
    function startNewFolder() {
        if (mkdirProc.running)
            return;
        newFolderError = "";
        newFolderShown = true;
        newFolderInput.text = "";
        newFolderInput.forceActiveFocus();
    }

    function createNewFolder() {
        var name = newFolderInput.text.trim();
        if (name.length === 0) {
            newFolderError = "Please enter a name for the folder.";
            return;
        }
        // A slash would leave the folder in hand, and "." or ".."
        // name the folder or its parent, not a new one in it.
        if (name.indexOf("/") !== -1 || name === "." || name === "..") {
            newFolderError = "The name may not contain a slash.";
            return;
        }
        if (mkdirProc.running)
            return;
        mkdirFolder = folder;
        mkdirGen = navGeneration;
        mkdirToken += 1;
        mkdirRunToken = mkdirToken;
        mkdirPath = (folder === "/" ? "" : folder) + "/" + name;
        mkdirOut = [];
        mkdirProc.command = [helper, "mkdir", mkdirPath];
        mkdirProc.running = true;
    }

    function cancelNewFolder() {
        newFolderShown = false;
        newFolderError = "";
        mkdirToken += 1;
        mkdirProc.running = false;
        fileGrid.forceActiveFocus();
    }

    function cancelConfirm() {
        confirmShown = false;
        fileGrid.forceActiveFocus();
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
            // one, otherwise the folder being looked at. A path left
            // over from another folder is not taken.
            var chosen = folder;
            if (selectedPaths.length > 0) {
                var picked = selectedPaths[0];
                var pickedEntry = entryForPath(picked);
                if (parentOf(picked) === folder && pickedEntry && pickedEntry.dir)
                    chosen = picked;
            }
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
        pendingFolder = folder;
        pendingGen = navGeneration;
        statToken += 1;
        statRunToken = statToken;
        statOut = [];
        statProc.command = [helper, "stat", target];
        statProc.running = true;
    }

    function acceptOpen() {
        var uris = [];
        for (var i = 0; i < selectedPaths.length; i++) {
            var path = selectedPaths[i];
            var entry = entryForPath(path);
            // A folder is opened by Enter, never returned as a file;
            // a path that is gone or belongs to a folder left behind
            // is not returned either.
            if (!entry || entry.dir)
                continue;
            if (parentOf(path) !== folder)
                continue;
            uris.push(uriFor(path));
        }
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
    property var mkdirOut: []
    property var systemOut: []
    property var iconsOut: []
    // The icon theme an icons answer belongs to: one that lands after
    // the theme has moved on is dropped.
    property string iconsRunKey: ""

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
    // and "[...]" is a character class ("[!...]" negates it). The match
    // is a small table walk, not a RegExp: a hostile pattern cannot
    // throw ("[z-a]") or backtrack forever, and both sides are bounded.
    function globMatches(pattern, name) {
        var pat = String(pattern || "");
        var text = String(name || "");
        if (pat.length > 1024 || text.length > 4096)
            return false;
        var toks = [];
        var i = 0;
        while (i < pat.length) {
            var ch = pat.charAt(i);
            if (ch === "*") {
                if (toks.length === 0 || toks[toks.length - 1].t !== "*")
                    toks.push({ "t": "*" });
                i++;
            } else if (ch === "?") {
                toks.push({ "t": "?" });
                i++;
            } else if (ch === "[") {
                var neg = false;
                var k = i + 1;
                if (pat.charAt(k) === "!") {
                    neg = true;
                    k++;
                }
                var items = [];
                if (pat.charAt(k) === "]") {
                    items.push({ "lo": 93, "hi": 93 });
                    k++;
                }
                var closed = false;
                while (k < pat.length) {
                    if (pat.charAt(k) === "]") {
                        closed = true;
                        k++;
                        break;
                    }
                    var lo = pat.charCodeAt(k);
                    if (pat.charAt(k + 1) === "-"
                            && k + 2 < pat.length
                            && pat.charAt(k + 2) !== "]") {
                        items.push({ "lo": lo, "hi": pat.charCodeAt(k + 2) });
                        k += 3;
                    } else {
                        items.push({ "lo": lo, "hi": lo });
                        k++;
                    }
                }
                if (!closed) {
                    toks.push({ "t": "lit", "c": "[" });
                    i++;
                } else {
                    toks.push({ "t": "class", "neg": neg, "items": items });
                    i = k;
                }
            } else {
                toks.push({ "t": "lit", "c": ch });
                i++;
            }
        }
        var n = text.length;
        var prev = [];
        var next = [];
        for (var j = 0; j <= n; j++)
            prev[j] = false;
        prev[0] = true;
        for (var t = 0; t < toks.length; t++) {
            var tok = toks[t];
            for (var m = 0; m <= n; m++)
                next[m] = false;
            if (tok.t === "*") {
                next[0] = prev[0];
                for (var s = 1; s <= n; s++)
                    next[s] = prev[s] || next[s - 1];
            } else {
                for (var q = 1; q <= n; q++) {
                    if (!prev[q - 1])
                        continue;
                    var code = text.charCodeAt(q - 1);
                    if (tok.t === "?") {
                        next[q] = true;
                    } else if (tok.t === "lit") {
                        next[q] = code === tok.c.charCodeAt(0);
                    } else {
                        var inClass = false;
                        for (var r = 0; r < tok.items.length; r++) {
                            var item = tok.items[r];
                            if (item.lo <= item.hi && code >= item.lo && code <= item.hi) {
                                inClass = true;
                                break;
                            }
                        }
                        next[q] = tok.neg ? !inClass : inClass;
                    }
                }
            }
            prev = next;
            next = [];
        }
        return prev[n] === true;
    }

    function entryShown(entry) {
        if (!entry || (entry.hidden && !showHiddenUi))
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

    // The icon theme of the settings: "batik" (the marks of Batik),
    // "system" (the theme of the desktop) or a theme by name. The
    // lookup tables are the ones of lib/System.qml, for the marks
    // this dialog shows; what the theme has none of falls back to
    // the marks of Batik, as in the main window.
    readonly property var portalUiNames: ({
        "up": ["go-up", "go-top", "view-top"],
        "home": ["go-home", "user-home", "system-home"],
        "foldernew": ["folder-new", "document-new"],
        "details": ["view-list-details", "view-list", "format-justify-fill"],
        "list": ["view-list-text", "view-list-details", "view-list"],
        "grid": ["view-grid", "grid-rectangular", "view-multi-column"],
        "close": ["window-close", "dialog-cancel", "close"],
        "trash": ["user-trash", "trash", "edit-delete"],
        "download": ["folder-download", "edit-download", "go-down"],
        "file": ["text-x-generic", "text-plain", "file"],
        "image": ["image-x-generic", "image", "multimedia-photo-viewer"],
        "drive": ["drive-harddisk", "drive-removable-media", "harddrive"],
        "monitor": ["video-display", "preferences-desktop-display", "computer"],
        "volume": ["audio-volume-high", "audio-volume-medium"],
        "chevdown": ["pan-down-symbolic", "go-down", "arrow-down"],
        "exclamation": ["dialog-warning", "emblem-warning", "dialog-information"],
        "save": ["document-save", "document-save-as", "document-new"],
        "folderopen": ["folder-open", "inode-directory"]
    })
    readonly property var portalTypeNames: ({
        "folder": ["folder", "inode-directory"],
        "folderopen": ["folder-open", "inode-directory"],
        "link": ["emblem-symbolic-link", "emblem-link", "text-x-generic"],
        "image": ["image-x-generic", "image", "multimedia-photo-viewer"],
        "video": ["video-x-generic", "video", "multimedia-video-player"],
        "audio": ["audio-x-generic", "audio", "multimedia-audio-player"],
        "document": ["text-x-generic", "text-plain", "document-text"],
        "pdf": ["application-pdf", "x-office-pdf", "text-x-generic"],
        "spreadsheet": ["application-vnd.oasis.opendocument.spreadsheet", "office-calc"],
        "presentation": ["application-vnd.oasis.opendocument.presentation", "office-impress"],
        "archive": ["package-x-generic", "application-x-archive", "folder-archive"],
        "code": ["text-x-generic", "text-x-source", "application-x-executable"],
        "config": ["preferences-system", "system-settings", "configure"],
        "font": ["font-x-generic", "application-x-font-ttf"],
        "app": ["application-x-executable", "system-run"],
        "disk": ["drive-optical", "drive-harddisk", "drive-removable-media"],
        "hidden": ["dialog-warning", "view-hidden", "dialog-information"],
        "file": ["text-x-generic", "text-plain", "file"]
    })
    readonly property string lookupTheme: {
        if (uiIconTheme === "batik" || uiIconTheme.length === 0)
            return "";
        return uiIconTheme === "system" ? detectedIconTheme : uiIconTheme;
    }
    readonly property bool exactTheme: uiIconTheme !== "batik"
        && uiIconTheme !== "system" && uiIconTheme.length > 0
    readonly property bool iconsEnabled: uiIconTheme !== "batik"
        && uiIconTheme.length > 0

    // The path of the first icon of the candidates that the theme
    // has, empty when it has none of them.
    function systemPath(candidates) {
        var revision = iconRevision;
        if (!candidates)
            return "";
        for (var i = 0; i < candidates.length; i++) {
            if (!Object.prototype.hasOwnProperty.call(iconPaths, candidates[i]))
                continue;
            var path = iconPaths[candidates[i]];
            if (path && path.length > 0)
                return path.charAt(0) === "/" ? uriFor(path) : path;
        }
        return "";
    }

    function uiIcon(name) {
        if (iconsEnabled) {
            var themed = systemPath(portalUiNames[name]);
            if (themed.length > 0)
                return themed;
        }
        return uriFor(repoPath + "/icons/ui/" + name + ".svg");
    }

    function typeIcon(name) {
        if (iconsEnabled) {
            var themed = systemPath(portalTypeNames[name]);
            if (themed.length > 0)
                return themed;
        }
        return uriFor(repoPath + "/icons/type/" + name + ".svg");
    }

    // The scheme is part of the icon lookup: the icons of a theme are
    // drawn for one colour scheme.
    function iconsKey() {
        return lookupTheme + ":" + (dark ? "dark" : "light");
    }

    onDarkChanged: if (iconsEnabled) loadIcons()

    // Ask the helper for the icons of the chosen desktop theme, for
    // every name this dialog uses. The batik marks stay the fallback
    // for a name the theme does not have (uiIcon/typeIcon above).
    function loadIcons() {
        if (!iconsEnabled || lookupTheme.length === 0 || iconsProc.running)
            return;
        var names = [];
        var tables = [portalUiNames, portalTypeNames];
        for (var t = 0; t < tables.length; t++) {
            for (var key in tables[t]) {
                var list = tables[t][key];
                for (var i = 0; i < list.length; i++) {
                    if (names.indexOf(list[i]) === -1)
                        names.push(list[i]);
                }
            }
        }
        var args = [helper, "icons", dark ? "dark" : "light",
                    "--theme=" + lookupTheme];
        if (exactTheme)
            args.push("--exact");
        iconsRunKey = iconsKey();
        iconsOut = [];
        iconsProc.command = args.concat(names);
        iconsProc.running = true;
    }

    function placeIcon(icon) {
        var map = {
            "home": "home", "desktop": "monitor", "document": "file",
            "download": "download", "audio": "volume", "image": "image",
            "video": "videoframe", "trash": "trash"
        };
        return uiIcon(map[icon] || "folder");
    }

    function deviceIcon() {
        return uiIcon("drive");
    }

    // The mark of a folder or a file, from the same coloured type
    // icons the file manager itself uses.
    function entryIcon(entry) {
        if (!entry)
            return typeIcon("file");
        if (entry.dir)
            return typeIcon(entry.link ? "folderopen" : "folder");
        if (entry.link)
            return typeIcon("link");
        var byCategory = {
            "image": "image", "video": "video", "audio": "audio",
            "pdf": "pdf", "document": "document", "ebook": "document",
            "spreadsheet": "spreadsheet", "presentation": "presentation",
            "archive": "archive", "code": "code", "config": "config",
            "font": "font", "app": "app", "disk": "disk",
            "hidden": "hidden", "file": "file"
        };
        return typeIcon(byCategory[entry.cat] || "file");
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
    // first (when the settings want them there), then by that column
    // (backwards when sortDesc), with the name as the tiebreak so
    // equal rows keep a steady place.
    function sortedEntries(list) {
        var by = sortKey;
        var dir = sortDesc ? -1 : 1;
        var foldersFirst = foldersFirstUi;
        var arr = (list || []).slice();
        arr.sort(function (a, b) {
            if (foldersFirst && a.dir !== b.dir)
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

    function entryForPath(path) {
        for (var i = 0; i < entries.length; i++) {
            if (entries[i].path === path)
                return entries[i];
        }
        return null;
    }

    // Typing over the files picks out the entry whose name starts with
    // what was typed (or, failing that, holds it). The entry is only
    // marked, so more letters can follow; Enter goes into a folder or
    // takes a file, whichever stand marked. A folder picked out by
    // typing opens on Enter instead of on the first letter, so a name
    // that begins like a folder can still be typed whole.
    function typeAheadGo() {
        var needle = typeBuffer.toLowerCase();
        if (needle.length === 0)
            return;
        var found = -1;
        for (var pass = 0; pass < 2 && found < 0; pass++) {
            for (var i = 0; i < entries.length; i++) {
                var entry = entries[i];
                if ((mode === "directory" || mode === "savefiles") && !entry.dir)
                    continue;
                var name = String(entry.name || "").toLowerCase();
                var hit = pass === 0 ? name.indexOf(needle) === 0
                    : name.indexOf(needle) >= 0;
                if (hit) {
                    found = i;
                    break;
                }
            }
        }
        if (found < 0)
            return;
        var matched = entries[found];
        selectedPaths = [matched.path];
        fileGrid.currentIndex = found;
        fileGrid.positionViewAtIndex(found, GridView.Contain);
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

    Timer {
        id: suggestTimer
        interval: 120
        repeat: false
        onTriggered: root.startPathSuggest()
    }

    // The folders that complete the typed path. A listing that lands
    // after more letters were typed asks again for the newer text.
    Process {
        id: suggestProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.suggestOut.push(data)
        }
        onExited: (exitCode) => {
            var current = root.pathSuggestSpec(pathInput.text);
            if (root.suggestRunGen !== root.suggestGen
                    || root.suggestRunDir !== root.pendingSuggestDir
                    || root.suggestRunQuery !== root.pendingSuggestQuery
                    || current.dir !== root.suggestRunDir
                    || current.query !== root.suggestRunQuery
                    || !pathInput.activeFocus
                    || root.pathSuggestQuiet) {
                // Ask again only while the box is still being typed in
                // and its text still wants a suggestion.
                if (pathInput.activeFocus && !root.pathSuggestQuiet
                        && String(pathInput.text) !== String(root.folder)) {
                    var spec = root.pathSuggestSpec(pathInput.text);
                    root.pendingSuggestDir = spec.dir;
                    root.pendingSuggestQuery = spec.query;
                    root.startPathSuggest();
                } else {
                    root.clearPathSuggest();
                }
                return;
            }
            var res = root.parseOut(root.suggestOut);
            var all = res && res.entries ? res.entries : [];
            var needle = root.pendingSuggestQuery.toLowerCase();
            var shown = [];
            for (var i = 0; i < all.length; i++) {
                var entry = all[i];
                if (!entry || !entry.dir)
                    continue;
                if (entry.hidden && !root.showHiddenUi
                        && needle.charAt(0) !== ".")
                    continue;
                var name = String(entry.name || "");
                if (needle.length > 0
                        && name.toLowerCase().indexOf(needle) !== 0)
                    continue;
                var base = root.suggestRunDir === "/" ? ""
                    : root.suggestRunDir;
                shown.push({ "name": name, "path": base + "/" + name });
            }
            shown.sort(function (a, b) {
                var x = a.name.toLowerCase();
                var y = b.name.toLowerCase();
                return x < y ? -1 : x > y ? 1 : 0;
            });
            if (shown.length > 12)
                shown = shown.slice(0, 12);
            root.pathSuggestions = shown;
            root.pathSuggestIndex = 0;
            root.pathSuggestPicked = false;
        }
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

    // What the desktop itself says: its colour scheme, its accent and
    // the name of its icon theme. Once that is known the icons of the
    // theme the user picked can be asked for.
    Process {
        id: systemProc
        command: [root.helper, "system"]
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.systemOut.push(data)
        }
        onExited: (exitCode) => {
            var res = root.parseOut(root.systemOut);
            if (res && res.ok) {
                root.detectedScheme = res.colorScheme || "";
                root.detectedAccent = res.accent || "";
                root.detectedIconTheme = res.iconTheme || "";
            }
            root.loadIcons();
        }
    }

    Process {
        id: iconsProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.iconsOut.push(data)
        }
        onExited: (exitCode) => {
            // The theme or the colour scheme moved on while the lookup
            // ran: ask again for the one that stands now.
            if (root.iconsRunKey !== root.iconsKey()) {
                Qt.callLater(function () { root.loadIcons(); });
                return;
            }
            var res = root.parseOut(root.iconsOut);
            root.iconPaths = res && res.ok && res.icons ? res.icons : {};
            root.iconRevision++;
        }
    }

    Process {
        id: mkdirProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.mkdirOut.push(data)
        }
        onExited: (exitCode) => {
            // Moved on, or the prompt was put away, while the folder
            // was being made: the answer belongs to that old ask.
            if (root.mkdirRunToken !== root.mkdirToken
                    || root.mkdirGen !== root.navGeneration
                    || root.mkdirFolder !== root.folder
                    || !root.newFolderShown)
                return;
            var res = root.parseOut(root.mkdirOut);
            if (res && res.ok) {
                root.newFolderShown = false;
                // The dialog goes into the folder just made, ready
                // for the file to be saved there.
                root.navigate(res.path || root.mkdirPath);
            } else {
                root.newFolderError = (res && res.error)
                    ? String(res.error) : "The folder could not be created.";
            }
        }
    }

    Process {
        id: statProc
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: (data) => root.statOut.push(data)
        }
        onExited: (exitCode) => {
            // The user navigated away or asked again while the check
            // ran: the answer belongs to the earlier ask.
            if (root.statRunToken !== root.statToken
                    || root.pendingGen !== root.navGeneration
                    || root.pendingFolder !== root.folder)
                return;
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
            // An answer of a stopped or older stat is dropped.
            if (root.pathRunToken !== root.pathToken)
                return;
            // A newer typed path was held while this one ran: it
            // wins, and this answer is never acted on.
            if (root.heldTypedPath.length > 0) {
                var held = root.heldTypedPath;
                root.heldTypedPath = "";
                root.startTypedStat(held, 0);
                return;
            }
            // The user navigated (by sidebar, double-click or Up)
            // while the stat ran: the typed path is stale.
            if (root.pathRunGen !== root.navGeneration) {
                root.pathInput.text = root.folder;
                return;
            }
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
                    root.startTypedStat(target, 1);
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
        readonly property bool isClose: icon === "close"
        signal clicked
        implicitWidth: 36
        implicitHeight: 36
        radius: isClose ? width / 2 : root.uiRadius
        color: !enabledButton ? root.surface
            : isClose ? (buttonMouse.containsMouse
                ? Qt.lighter(root.crimson, 1.15) : root.crimson)
            : primary ? root.accent
            : buttonMouse.containsMouse ? root.surfaceHover : root.surface
        border.width: 1
        border.color: primary || isClose ? (isClose ? root.crimson : root.accent) : root.border
        opacity: enabledButton ? 1 : 0.45

        Image {
            anchors.centerIn: parent
            width: 20
            height: 20
            // The white marks stay batik's own on the accent button;
            // the others follow the icon theme of the user.
            source: ((buttonRoot.primary || buttonRoot.isClose) && buttonRoot.enabledButton)
                ? root.uriFor(root.repoPath + "/icons/uiw/"
                    + buttonRoot.icon + ".svg")
                : root.uiIcon(buttonRoot.icon)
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
            radius: root.uiRadiusSmall
            color: root.surfaceHover
            border.width: 1
            border.color: root.border
            z: 20

            Text {
                textFormat: Text.PlainText
                id: tipText
                anchors.centerIn: parent
                text: buttonRoot.toolTip
                color: root.text
                font.pixelSize: root.fontSmall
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
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: parent.parent.label
                color: parent.parent.active ? root.accent
                    : headerMouse.containsMouse ? root.text : root.textDim
                font.pixelSize: root.fontSmall
                font.bold: true
            }

            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: 11
                height: 11
                visible: parent.parent.active
                rotation: root.sortDesc ? 0 : 180
                source: root.uiIcon('chevdown')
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

    // The column headings of the list and details views, standing
    // over the columns the rows below carry. Both columnar views
    // show Name, Size, Type and Modified.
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
                        textFormat: Text.PlainText
                        text: "PLACES"
                        color: root.textDim
                        font.pixelSize: root.fontSmall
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
                            radius: root.uiRadius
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
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 40
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                text: modelData.label
                                color: root.text
                                font.pixelSize: root.fontBase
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
                        textFormat: Text.PlainText
                        topPadding: 18
                        bottomPadding: 6
                        text: "DEVICES"
                        color: root.textDim
                        font.pixelSize: root.fontSmall
                        font.bold: true
                        font.letterSpacing: 1.2
                    }

                    Repeater {
                        model: root.devices
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 34
                            radius: root.uiRadius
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
                                    textFormat: Text.PlainText
                                    width: parent.width
                                    text: modelData.label
                                    color: root.text
                                    font.pixelSize: root.fontBase
                                    elide: Text.ElideRight
                                }

                                Text {
                                    textFormat: Text.PlainText
                                    width: parent.width
                                    text: modelData.path
                                    color: root.textDim
                                    font.pixelSize: root.fontSmall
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
                        enabledButton: root.folder !== "/" && !root.modalOpen
                        onClicked: root.goUp()
                    }

                    // Save dialog only: make a new folder here and
                    // go into it.
                    ChooserButton {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: "New folder"
                        icon: "foldernew"
                        enabledButton: !root.modalOpen
                        onClicked: root.startNewFolder()
                    }

                    // The place being looked at, editable: type a
                    // folder or file path and press Enter to go
                    // there (Ctrl+L jumps into this box).
                    Rectangle {
                        id: pathBox
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - (root.mode === "save" ? 138
                            : root.mode === "directory" ? 184 : 92)
                        height: 36
                        radius: root.uiRadius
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
                            font.pixelSize: root.fontBase
                            verticalAlignment: TextInput.AlignVCenter
                            selectByMouse: true
                            enabled: !root.modalOpen
                            onTextChanged: root.refreshPathSuggest()
                            onAccepted: {
                                // A folder picked out with the arrows
                                // is taken; otherwise the path goes
                                // exactly where it says (a save name
                                // like /tmp/report must not turn into
                                // /tmp/reports just because that exists).
                                if (root.pathSuggestPicked
                                        && root.pathSuggestions.length > 0)
                                    root.acceptPathSuggestion();
                                root.pathSuggestPicked = false;
                                root.goToTypedPath();
                            }
                            onActiveFocusChanged: {
                                if (!activeFocus) {
                                    root.clearPathSuggest();
                                    suggestTimer.stop();
                                    root.suggestGen += 1;
                                    text = root.folder;
                                }
                            }
                            Keys.onPressed: (event) => {
                                if (event.key === Qt.Key_Down
                                        && root.pathSuggestions.length > 0) {
                                    root.pathSuggestIndex = Math.min(
                                        root.pathSuggestions.length - 1,
                                        root.pathSuggestIndex + 1);
                                    root.pathSuggestPicked = true;
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Up
                                        && root.pathSuggestions.length > 0) {
                                    root.pathSuggestIndex = Math.max(0,
                                        root.pathSuggestIndex - 1);
                                    root.pathSuggestPicked = true;
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Tab
                                        && root.pathSuggestions.length > 0) {
                                    root.acceptPathSuggestion();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Escape) {
                                    root.clearPathSuggest();
                                    suggestTimer.stop();
                                    root.suggestGen += 1;
                                    pathInput.text = root.folder;
                                    fileGrid.forceActiveFocus();
                                    event.accepted = true;
                                }
                            }
                        }

                        // The folders that complete the typed path, as
                        // a list under the box.
                        Rectangle {
                            visible: root.pathSuggestions.length > 0
                                && pathInput.activeFocus
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.bottom
                            anchors.topMargin: 4
                            height: visible ? suggestColumn.implicitHeight + 8 : 0
                            radius: root.uiRadius
                            color: root.surface
                            border.width: 1
                            border.color: root.border
                            z: 60
                            clip: true

                            Column {
                                id: suggestColumn
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 4
                                spacing: 0

                                Repeater {
                                    model: root.pathSuggestions
                                    delegate: Rectangle {
                                        required property var modelData
                                        required property int index
                                        width: parent.width
                                        height: 32
                                        radius: root.uiRadiusSmall
                                        color: index === root.pathSuggestIndex
                                            ? root.surfaceHover : "transparent"

                                        Image {
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.left: parent.left
                                            anchors.leftMargin: 8
                                            width: 18
                                            height: 18
                                            source: root.typeIcon("folder")
                                            smooth: true
                                        }

                                        Text {
                                            textFormat: Text.PlainText
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.left: parent.left
                                            anchors.leftMargin: 34
                                            anchors.right: parent.right
                                            anchors.rightMargin: 10
                                            text: modelData.name
                                            color: root.text
                                            font.pixelSize: root.fontBase
                                            elide: Text.ElideRight
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onEntered: root.pathSuggestIndex = index
                                            onClicked: {
                                                var picked = root.acceptPathSuggestion(index);
                                                if (picked.length > 0)
                                                    root.navigate(picked);
                                                fileGrid.forceActiveFocus();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Shortcut {
                        sequence: "Ctrl+L"
                        enabled: !root.modalOpen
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
                        enabledButton: !root.modalOpen
                        onClicked: root.viewMode = root.viewMode === "list"
                            ? "grid" : root.viewMode === "grid"
                            ? "details" : "list"
                    }

                    // Folder picker only: Choose and Cancel stand
                    // here, beside the view choice, instead of in
                    // the (hidden) name row below.
                    ChooserButton {
                        visible: root.mode === "directory"
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: "Choose"
                        icon: "folderopen"
                        primary: true
                        enabledButton: !root.modalOpen
                        onClicked: root.accept()
                    }

                    ChooserButton {
                        visible: root.mode === "directory"
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: "Cancel"
                        icon: "close"
                        enabledButton: !root.modalOpen
                        onClicked: root.finish(1, [])
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: root.border
                }

                // The name of the file to save, in its own two boxes,
                // with Save (or Open) and Cancel beside them.
                // Outside the save dialog the boxes are hidden and only
                // the buttons stand in this row. In the folder picker
                // the buttons stand up in the header instead, so the
                // whole row is away there.
                Row {
                    visible: root.mode !== "directory"
                    width: parent.width
                    height: 40
                    spacing: 10

                    Text {
                        textFormat: Text.PlainText
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Name:"
                        color: root.textDim
                        font.pixelSize: root.fontMid
                    }

                    Rectangle {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 340
                        height: 36
                        radius: root.uiRadius
                        color: root.surface
                        border.width: 1
                        border.color: nameInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: nameInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            color: root.text
                            font.pixelSize: root.fontBase
                            verticalAlignment: TextInput.AlignVCenter
                            enabled: !root.modalOpen
                            onAccepted: root.accept()
                        }
                    }

                    Text {
                        textFormat: Text.PlainText
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Extension:"
                        color: root.textDim
                        font.pixelSize: root.fontMid
                    }

                    Rectangle {
                        visible: root.mode === "save"
                        anchors.verticalCenter: parent.verticalCenter
                        width: 120
                        height: 36
                        radius: root.uiRadius
                        color: root.surface
                        border.width: 1
                        border.color: extInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: extInput
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            color: root.text
                            font.pixelSize: root.fontBase
                            verticalAlignment: TextInput.AlignVCenter
                            enabled: !root.modalOpen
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
                        enabledButton: !root.modalOpen
                        onClicked: root.accept()
                    }

                    ChooserButton {
                        anchors.verticalCenter: parent.verticalCenter
                        toolTip: "Cancel"
                        icon: "close"
                        enabledButton: !root.modalOpen
                        onClicked: root.finish(1, [])
                    }
                }

                Text {
                    textFormat: Text.PlainText
                    visible: root.message.length > 0
                    width: parent.width
                    height: root.message.length > 0 ? 24 : 0
                    leftPadding: 2
                    text: root.message
                    color: root.danger
                    font.pixelSize: root.fontMid
                    elide: Text.ElideRight
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: root.border
                }

                // The column headings of the list and details views.
                DetailsHeader {
                    visible: root.viewMode !== "grid"
                    width: parent.width
                }

                // The files of the folder, as a list, a grid or details.
                GridView {
                    id: fileGrid
                    width: parent.width
                    height: parent.height - 40 - 1
                        - (root.mode === "directory" ? 0 : 40) - 1
                        - (root.message.length > 0 ? 24 : 0)
                        - (root.viewMode !== "grid" ? 28 : 0)
                        - 12 * ((root.mode === "directory" ? 3 : 4)
                               + (root.message.length > 0 ? 1 : 0)
                               + (root.viewMode !== "grid" ? 1 : 0))
                    clip: true
                    enabled: !root.modalOpen
                    cellWidth: root.viewMode === "grid" ? 120 : width
                    cellHeight: root.viewMode === "grid" ? 104 : root.rowHeightUi
                    model: root.entries

                    // Typing over the files goes to the matching entry;
                    // "/" jumps into the path box. The fields keep
                    // their own typing: the keys only come here while
                    // the list holds the focus.
                    focus: true
                    activeFocusOnTab: false
                    Keys.onPressed: (event) => {
                        if (event.key === Qt.Key_Slash) {
                            pathInput.forceActiveFocus();
                            pathInput.selectAll();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return
                                || event.key === Qt.Key_Enter) {
                            // Enter acts on what is marked, whether it
                            // was typed to or clicked, and even after
                            // the typing has rested.
                            var picked = root.selectedPaths.length > 0
                                ? root.selectedPaths[0] : "";
                            if (picked.length === 0
                                    && fileGrid.currentIndex >= 0
                                    && fileGrid.currentIndex < root.entries.length)
                                picked = root.entries[fileGrid.currentIndex].path;
                            if (picked.length > 0) {
                                var chosen = root.entryForPath(picked);
                                if (chosen && chosen.dir) {
                                    // Enter goes into a folder; in the
                                    // folder picker the folder is
                                    // already the choice.
                                    if (root.mode !== "directory")
                                        root.navigate(chosen.path);
                                } else if (root.mode === "save") {
                                    root.fillNameBoxes(root.baseOf(picked));
                                } else if (root.mode === "open"
                                         && !root.multiple) {
                                    root.finish(0, [root.uriFor(picked)]);
                                }
                                root.typeBuffer = "";
                                typeTimer.stop();
                                event.accepted = true;
                            }
                            return;
                        }
                        if (event.key === Qt.Key_Backspace
                                && root.typeBuffer.length > 0) {
                            root.typeBuffer = root.typeBuffer.slice(0, -1);
                            if (root.typeBuffer.length > 0)
                                root.typeAheadGo();
                            typeTimer.restart();
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Escape
                                && root.typeBuffer.length > 0) {
                            root.typeBuffer = "";
                            typeTimer.stop();
                            event.accepted = true;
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
                        radius: root.uiRadius
                        readonly property bool chosen:
                            root.selectedPaths.indexOf(modelData.path) >= 0
                        color: chosen ? root.border
                            : rowMouse.containsMouse ? root.surfaceHover : "transparent"

                        // List and details layout: one line per file,
                        // with its name, size, kind and change moment
                        // in fixed columns.
                        Row {
                            visible: root.viewMode !== "grid"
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
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 410
                                text: modelData.name
                                color: root.text
                                font.pixelSize: root.fontBase
                                elide: Text.ElideRight
                            }

                            Text {
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                width: 90
                                horizontalAlignment: Text.AlignRight
                                text: modelData.dir ? "" : root.sizeText(modelData.size)
                                color: root.textDim
                                font.pixelSize: root.fontMid
                            }

                            Text {
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                width: 110
                                text: root.typeText(modelData)
                                color: root.textDim
                                font.pixelSize: root.fontMid
                                elide: Text.ElideRight
                            }

                            Text {
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                width: 140
                                text: root.dateText(modelData.mtime)
                                color: root.textDim
                                font.pixelSize: root.fontMid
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
                                textFormat: Text.PlainText
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData.name
                                color: root.text
                                font.pixelSize: root.fontMid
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
                                root.typeBuffer = "";
                                typeTimer.stop();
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

        // The new-folder prompt of the save dialog: a name for the
        // folder to make in the folder in hand. Escape, or a click
        // away from the card, keeps things as they were.
        Shortcut {
            sequence: "Escape"
            enabled: root.newFolderShown
            onActivated: root.cancelNewFolder()
        }

        Shortcut {
            sequence: "Escape"
            enabled: root.confirmShown
            onActivated: root.cancelConfirm()
        }

        Rectangle {
            visible: root.newFolderShown
            anchors.fill: parent
            color: "#000000"
            opacity: 0.35
            z: 11

            MouseArea {
                anchors.fill: parent
                onClicked: root.cancelNewFolder()
            }
        }

        Rectangle {
            visible: root.newFolderShown
            anchors.centerIn: parent
            width: 410
            height: 216
            radius: root.uiRadiusLarge
            color: root.surface
            border.width: 1
            border.color: root.border
            z: 12

            // A click on the card does not close the prompt.
            MouseArea { anchors.fill: parent }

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
                        source: root.uiIcon('foldernew')
                        smooth: true
                    }

                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 32
                        text: "New folder"
                        color: root.text
                        font.pixelSize: root.fontLarge
                        font.bold: true
                    }
                }

                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: "in \"" + root.folder + "\""
                    color: root.textDim
                    font.pixelSize: root.fontBase
                    elide: Text.ElideMiddle
                }

                Rectangle {
                    width: parent.width
                    height: 36
                    radius: root.uiRadius
                    color: root.bg
                    border.width: 1
                    border.color: newFolderInput.activeFocus ? root.accent : root.border

                    TextInput {
                        id: newFolderInput
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        color: root.text
                        font.pixelSize: root.fontBase
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        onAccepted: root.createNewFolder()
                    }
                }

                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    height: root.newFolderError.length > 0 ? 18 : 0
                    text: root.newFolderError
                    color: root.danger
                    font.pixelSize: root.fontMid
                    elide: Text.ElideRight
                }

                Row {
                    spacing: 10

                    ChooserButton {
                        toolTip: "Create folder"
                        icon: "foldernew"
                        primary: true
                        onClicked: root.createNewFolder()
                    }

                    ChooserButton {
                        toolTip: "Cancel"
                        icon: "close"
                        onClicked: root.cancelNewFolder()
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
            radius: root.uiRadiusLarge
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
                        source: root.uiIcon('exclamation')
                        smooth: true
                    }

                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 32
                        text: "Replace the existing file?"
                        color: root.text
                        font.pixelSize: root.fontLarge
                        font.bold: true
                    }
                }

                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: "\"" + root.pendingFilename + "\" already exists in this folder. Saving will replace it, and the file that is there now will be gone."
                    color: root.text
                    font.pixelSize: root.fontBase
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
                        // (The name cannot have changed under the
                        // question: the fields are disabled meanwhile.)
                    }

                    ChooserButton {
                        toolTip: "Cancel"
                        icon: "close"
                        onClicked: root.cancelConfirm()
                    }
                }
            }
        }

        Component.onCompleted: {
            var suggested = Quickshell.env("BATIK_CHOOSER_NAME") || "";
            var parts = root.splitNameExt(suggested);
            nameInput.text = parts.name;
            extInput.text = parts.ext;
            systemOut = [];
            systemProc.running = true;
            // A theme chosen by name is known at once; the theme of
            // the desktop is asked for above and followed up there.
            root.loadIcons();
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
