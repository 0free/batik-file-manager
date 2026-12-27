import QtQuick

pragma Singleton

// User preferences. Everything lives here, is persisted as a single JSON blob
// in ~/.config/batik/settings.json through the helper binary.
QtObject {
    id: cfg

    // ---------------------------------------------------------- appearance
    // These are the values a setting has before the user has chosen one.
    // A value that is in the settings file always wins over the default;
    // the defaults are never written over a value the user has chosen.
    property int fontSize: 16
    property int compactFontSize: 16
    property int gridFontSize: 16
    property int listFontSize: 16
    property int detailsFontSize: 16
    property int editorFontSize: 16
    // The long lines of the editor are broken at the edge of the window. A
    // line that is not broken can be read by moving the view to the side.
    property bool editorWordWrap: true
    property int iconSize: 28
    property int toolbarIconSize: 32
    // The size of the marks of the files in the list and in the compact
    // view, and of the marks of the viewers.
    property int listIconSize: 24
    property int compactIconSize: 18
    property int videoIconSize: 32
    property int photoIconSize: 32
    property int archiveIconSize: 28
    // The viewer that was chosen for the archives with "Always". An empty
    // value follows the default of the desktop; when the desktop names none,
    // the viewer of batik shows the archives.
    property string archiveDefaultApp: ""
    // Thumbnail size in pixels for video/PDF previews.
    property int thumbnailSize: 256

    // ---------------------------------------------------------- spacing
    // Base spacing used by Theme.spacing for general layout gaps.
    property int spacing: 2
    // Spacing between items inside each view.
    property int detailsSpacing: 2
    property int gridSpacing: 8
    property int listSpacing: 2
    property int compactSpacing: 2
    // Spacing inside panels and chrome.
    property int tabsSpacing: 2
    property int tilesSpacing: 2
    property int treeSpacing: 2
    property int sidebarSpacing: 2
    property int toolbarSpacing: 2
    property int dialogSpacing: 2
    property int statusBarSpacing: 2
    property int toolbarSize: 42
    property int rowHeight: 32
    // How many rows or columns one notch of the mouse wheel moves the
    // content. The views know how tall a row is and how wide a column is,
    // they turn the number of lines into the distance of one notch.
    property int scrollRows: 3
    property int radius: 0
    property int statusBarHeight: 32
    property int statusBarFontSize: 16
    property string theme: "dark"
    property string accentName: "blue"
    // The icons of the interface, "batik" uses the icons of batik, "system"
    // the icon theme of the desktop.
    property string iconTheme: "batik"

    // Incremented when system icon paths (re)load, so QML icon bindings
    // calling Icons.file()/Icons.type() re-evaluate and pick up system icons.
    property int iconReloadCount: 0

    // ---------------------------------------------------------------- view
    // The defaults are global, the effective values below can be overridden
    // per folder. The overrides of every folder are in one file of their
    // own, nothing is written into the folders themselves.
    property string defaultViewMode: "compact"
    property string defaultSortKey: "type"
    property string defaultSortOrder: "asc"
    // The size of the thumbnails that a folder uses when it has no size of
    // its own. Every folder may keep a size of its own, like its view mode.
    property int defaultThumbnailSize: 256

    property string viewMode: "list"
    property string sortKey: "type"
    property string sortOrder: "asc"
    property bool foldersFirst: true
    property bool showHidden: false
    // True once the first-run "make Batik the default" question was
    // answered (or dismissed with "do not show again").
    property bool defaultAppsAsked: false
    property bool hiddenFirst: false
    property bool showExtensions: true
    property bool showMainPanel: true
    // The tree of the folders. It belongs to the tab that is shown and is
    // only changed with its button of the toolbar.
    property bool showTree: true
    property bool showStatusBar: true
    property bool showSettings: false
    property bool previewImages: true
    property bool showThumbnails: true
    property bool showDevices: true
    property bool flowColumns: true
    // What the search field looks for: folders, files, a regular expression
    // and the folders below the one that is shown.
    property bool searchFolders: true
    property bool searchFiles: true
    property bool searchRegex: false
    property bool searchSubfolders: true
    // The file types that are shown, an empty list shows every file.
    property var filters: []

    // The photo viewer: "off", "panel" beside the files, "view" over the
    // whole view or "window" in a window of its own.
    property string photoViewerMode: "off"
    // The width of the panel of the photo viewer.
    property int photoPanelWidth: 380
    // The height of the strip of photos that stands under the picture. The
    // picture gets the room that the strip does not use.
    property int photoStripHeight: 88

    // The video player: the way the frame of the video is shown, "actual"
    // (a pixel of the video is a pixel of the screen), "double" (twice as
    // big) or "fit" (the whole frame is seen inside the window). The player
    // shows the video the way the last one was shown.
    property string videoFrameMode: "actual"
    // The size of the window of the video player. Zero means that the
    // window has no size of its own yet and takes the size of the video.
    property int videoWindowWidth: 0
    property int videoWindowHeight: 0

    // View settings that differ from the default are remembered per folder.
    // They are all in one file of their own, nothing is written into the
    // folders themselves.
    property var folderSettings: ({})
    // The view settings of the folders of a settings file of an older
    // version. They are moved into the file of the folders and dropped.
    property var legacyFolderSettings: ({})
    property string currentFolder: ""

    property var openTabs: []
    property int activeTabIndex: 0
    // The number of tabs a window holds.
    readonly property int maxTabs: 20
    property var startupTabs: []
    property string startupTabsMode: "restore"
    property bool startupTabsPending: false

    // The files that were picked out in every tab. They are kept while the
    // program runs, so that a tab shows the same files picked out when it
    // is shown again. They are not written into the settings file, a tab
    // that is opened after the program starts begins with nothing picked
    // out.
    property var tabSelections: ({})

    // Where the view of every tab was scrolled to. It is kept while the
    // program runs, so that a tab comes back to the place it was left at.
    // It is not written into the settings file.
    property var tabPositions: ({})

    // The way back and forward of every tab. It is kept while the program
    // runs, so that every tab goes back in its own folders. It is not
    // written into the settings file.
    property var tabHistories: ({})

    // The file a tab looks for similar files of, while it runs. It is
    // kept while the program runs, so that the tab comes back to its
    // similar files when it is shown again. It is not written into the
    // settings file.
    property var tabSimilar: ({})

    // The number that keeps the names of new tabs apart. Two tabs that are
    // made in the same moment would otherwise have the same name.
    property int tabCounter: 0

    // The name of a new tab.
    function newTabId() {
        tabCounter++;
        return "tab-" + Date.now() + "-" + tabCounter;
    }

    // The files that were picked out in a tab and the file a range of files
    // would begin from.
    function tabSelection(id) {
        var empty = { "paths": [], "anchor": "" };
        if (!id || !Object.prototype.hasOwnProperty.call(tabSelections, id))
            return empty;
        var entry = tabSelections[id];
        if (!entry)
            return empty;
        return {
            "paths": entry.paths ? entry.paths.slice() : [],
            "anchor": entry.anchor ? String(entry.anchor) : ""
        };
    }

    // Remember the files that are picked out in a tab.
    function setTabSelection(id, paths, anchor) {
        if (!id)
            return;
        var map = {};
        for (var key in tabSelections)
            map[key] = tabSelections[key];
        map[id] = {
            "paths": paths ? paths.slice() : [],
            "anchor": anchor ? String(anchor) : ""
        };
        tabSelections = map;
    }

    // Where the view of a tab was scrolled to. A tab that has not been
    // shown yet begins at the top.
    function tabPosition(id) {
        var empty = { "x": 0, "y": 0 };
        if (!id || !Object.prototype.hasOwnProperty.call(tabPositions, id))
            return empty;
        var entry = tabPositions[id];
        if (!entry)
            return empty;
        return {
            "x": isFinite(Number(entry.x)) ? Number(entry.x) : 0,
            "y": isFinite(Number(entry.y)) ? Number(entry.y) : 0
        };
    }

    // Remember where the view of a tab is scrolled to.
    function setTabPosition(id, position) {
        if (!id)
            return;
        var map = {};
        for (var key in tabPositions)
            map[key] = tabPositions[key];
        map[id] = {
            "x": position && isFinite(Number(position.x)) ? Number(position.x) : 0,
            "y": position && isFinite(Number(position.y)) ? Number(position.y) : 0
        };
        tabPositions = map;
    }

    // A tab that is closed takes the place its view was scrolled to with it.
    function forgetTabPosition(id) {
        if (!id || !Object.prototype.hasOwnProperty.call(tabPositions, id))
            return;
        var map = {};
        for (var key in tabPositions)
            map[key] = tabPositions[key];
        delete map[id];
        tabPositions = map;
    }

    // A tab that is closed takes the files that were picked out in it with
    // it.
    function forgetTabSelection(id) {
        if (!id || !Object.prototype.hasOwnProperty.call(tabSelections, id))
            return;
        var map = {};
        for (var key in tabSelections)
            map[key] = tabSelections[key];
        delete map[id];
        tabSelections = map;
    }

    // The way back and forward of a tab. A tab that has not been shown
    // yet has no way.
    function tabHistory(id) {
        var empty = { "paths": [], "index": -1 };
        if (!id || !Object.prototype.hasOwnProperty.call(tabHistories, id))
            return empty;
        var entry = tabHistories[id];
        if (!entry)
            return empty;
        return {
            "paths": entry.paths ? entry.paths.slice() : [],
            "index": entry.index !== undefined ? Number(entry.index) : -1
        };
    }

    // Remember the way back and forward of a tab.
    function setTabHistory(id, paths, index) {
        if (!id)
            return;
        var map = {};
        for (var key in tabHistories)
            map[key] = tabHistories[key];
        map[id] = {
            "paths": paths ? paths.slice() : [],
            "index": index !== undefined ? Number(index) : -1
        };
        tabHistories = map;
    }

    // A tab that is closed takes its way back and forward with it.
    function forgetTabHistory(id) {
        if (!id || !Object.prototype.hasOwnProperty.call(tabHistories, id))
            return;
        var map = {};
        for (var key in tabHistories)
            map[key] = tabHistories[key];
        delete map[id];
        tabHistories = map;
    }

    // The entry a tab looks for similar files of, or null when the tab
    // does not run such a search.
    function tabSimilarEntry(id) {
        if (!id || !Object.prototype.hasOwnProperty.call(tabSimilar, id))
            return null;
        return tabSimilar[id] || null;
    }

    // Remember the file a tab looks for similar files of. A null entry
    // means the tab runs no such search any more.
    function setTabSimilar(id, reference) {
        if (!id)
            return;
        var map = {};
        for (var key in tabSimilar)
            map[key] = tabSimilar[key];
        if (reference)
            map[id] = reference;
        else
            delete map[id];
        tabSimilar = map;
    }

    // A tab that is closed takes its similar search with it.
    function forgetTabSimilar(id) {
        setTabSimilar(id, null);
    }

    // ------------------------------------------------------ file categories
    // The filters in the sidebar. Every category owns a list of file
    // extensions; the category marked as fallback catches everything else.
    readonly property var defaultCategories: [
        {
            "id": "photos", "label": "Photos", "icon": "image",
            "extensions": ["jpg", "jpeg", "png", "gif", "bmp", "webp", "svg", "tif", "tiff",
                "avif", "heic", "heif", "ico", "jxl", "raw", "cr2", "cr3", "nef", "arw",
                "dng", "orf", "rw2", "psd", "xcf"]
        },
        {
            "id": "videos", "label": "Videos", "icon": "video",
            "extensions": ["mp4", "mkv", "avi", "mov", "wmv", "flv", "webm", "m4v", "mpg",
                "mpeg", "3gp", "ogv", "m2ts", "mts", "vob", "rm", "rmvb", "divx", "asf",
                "mxf"]
        },
        {
            "id": "audio", "label": "Audio", "icon": "audio",
            "extensions": ["mp3", "flac", "wav", "ogg", "oga", "m4a", "aac", "opus", "wma",
                "aiff", "aif", "ape", "mka", "mid", "midi", "amr", "alac"]
        },
        {
            "id": "documents", "label": "Documents", "icon": "document",
            "extensions": ["pdf", "doc", "docx", "docm", "odt", "rtf", "txt", "md",
                "markdown", "tex", "pages", "wpd", "abw", "log", "me", "1st", "xls",
                "xlsx", "xlsm", "ods", "csv", "tsv", "numbers", "ppt", "pptx", "pptm",
                "odp", "key", "epub", "mobi", "azw", "azw3", "djvu", "fb2", "cbz", "cbr"]
        },
        {
            "id": "archives", "label": "Archives", "icon": "archive",
            "extensions": ["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst",
                "lz4", "cab", "deb", "rpm", "apk", "pkg", "jar", "war", "dmg", "img",
                "squashfs"]
        },
        {
            "id": "code", "label": "Code", "icon": "code",
            "extensions": ["js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "rb", "rs", "go",
                "java", "c", "h", "cpp", "hpp", "cc", "cs", "php", "pl", "lua", "kt",
                "kts", "swift", "m", "mm", "scala", "clj", "ex", "exs", "erl", "hs",
                "dart", "vue", "svelte", "sh", "bash", "zsh", "fish", "ps1", "bat",
                "cmd", "asm", "s", "html", "htm", "xhtml", "css", "scss", "sass", "less",
                "json", "yaml", "yml", "toml", "ini", "cfg", "conf", "xml", "sql", "env",
                "properties", "po", "proto", "gradle", "make", "mk", "cmake"]
        },
        {
            "id": "other", "label": "Other", "icon": "file", "fallback": true,
            "extensions": ["ttf", "otf", "woff", "woff2", "eot", "fon", "pfb", "exe",
                "msi", "appimage", "app", "bin", "run", "iso"]
        }
    ]

    property var categories: defaultCategories

    // ------------------------------------------------------ detail columns
    // Columns of the details view, the name column is always shown.
    readonly property var detailColumnCatalog: [
        { "key": "size", "label": "column.size", "width": 90 },
        { "key": "location", "label": "column.location", "width": 220 },
        { "key": "type", "label": "column.type", "width": 100 },
        { "key": "dimensions", "label": "column.dimensions", "width": 116 },
        { "key": "width", "label": "column.width", "width": 72 },
        { "key": "height", "label": "column.height", "width": 72 },
        { "key": "bitrate", "label": "column.bitrate", "width": 100 },
        { "key": "duration", "label": "column.duration", "width": 84 },
        { "key": "modified", "label": "column.modified", "width": 136 },
        { "key": "created", "label": "column.created", "width": 136 },
        { "key": "perms", "label": "column.permissions", "width": 84 }
    ]

    property var detailColumns: ["size", "type", "modified", "created", "perms"]
    property var detailColumnsByType: ({})

    // The columns the details view shows for a file type. The columns of the
    // user are used when every file is shown.
    readonly property var typeColumns: {
        "photos": ["size", "type", "dimensions", "created", "modified"],
        "videos": ["size", "type", "dimensions", "bitrate", "duration", "created", "modified"],
        "audio": ["size", "type", "bitrate", "duration", "created", "modified"],
        "documents": ["size", "type", "created", "modified"],
        "archives": ["size", "type", "created", "modified"],
        "code": ["size", "type", "created", "modified"],
        "other": ["size", "type", "created", "modified"]
    }

    // -------------------------------------------------------- date periods
    // Periods the user defined. A period looks at the date a file was
    // created, at the date it was modified, or at both. Every side of a
    // period carries a preset or the bounds of a custom range, from and to
    // are unix seconds, 0 means no bound.
    property var dateFiltersByType: ({ "all": [] })
    property var activeDateFilters: ({})
    property string dateFilterScope: "all"
    property var customDateFilters: ({})

    // ------------------------------------------------------------- toolbar
    // Every icon that can live in the title bar strip. The order of this
    // list is the order in which hidden items are offered again.
    readonly property var toolbarCatalog: [
        { "id": "back", "label": "Back", "icon": "back", "key": "nav.back" },
        { "id": "forward", "label": "Forward", "icon": "forward", "key": "nav.forward" },
        { "id": "up", "label": "Parent folder", "icon": "up", "key": "nav.up" },
        { "id": "home", "label": "Home", "icon": "home", "key": "nav.home" },
        { "id": "refresh", "label": "Refresh", "icon": "refresh", "key": "nav.refresh" },
        { "id": "newfolder", "label": "New folder", "icon": "foldernew", "key": "nav.newFolder" },
        { "id": "viewlist", "label": "List view", "icon": "list", "key": "nav.viewList" },
        { "id": "viewdetails", "label": "Details view", "icon": "details", "key": "nav.viewDetails" },
        { "id": "viewgrid", "label": "Grid view", "icon": "grid", "key": "nav.viewGrid" },
        { "id": "viewcompact", "label": "Compact view", "icon": "compact", "key": "nav.viewCompact" },
        { "id": "sort", "label": "Sort by", "icon": "sort", "key": "nav.sort" },
        { "id": "imagePreview", "label": "Image previews", "icon": "image", "key": "nav.imagePreview" },
        { "id": "showThumbnails", "label": "Thumbnails", "icon": "thumbnails", "key": "nav.showThumbnails" },
        { "id": "showDevices", "label": "Devices", "icon": "drive", "key": "nav.showDevices" },
        { "id": "scrollDirection", "label": "Scroll direction", "icon": "chevdown", "key": "nav.scrollDirection" },
        { "id": "showExtensions", "label": "Show extensions", "icon": "tag", "key": "nav.showExtensions" },
        { "id": "showHidden", "label": "Show hidden", "icon": "file", "key": "nav.showHidden" },
        { "id": "hiddenFirst", "label": "Hidden first", "icon": "up", "key": "nav.hiddenFirst" },
        { "id": "foldersFirst", "label": "Folders first", "icon": "foldernew", "key": "nav.foldersFirst" },
        { "id": "statusBar", "label": "Status bar", "icon": "monitor", "key": "nav.statusBar" },
        { "id": "keyboardShortcuts", "label": "Keyboard shortcuts", "icon": "dots", "key": "nav.keyboardShortcuts" },
        { "id": "settings", "label": "Settings", "icon": "settings", "key": "nav.settings" }
    ]

    property var toolbarOrder: [
        "back", "forward", "up", "home", "refresh",
        "newfolder", "viewlist", "viewdetails", "viewgrid", "viewcompact", "sort",
        "imagePreview", "showThumbnails", "showDevices", "scrollDirection", "showExtensions", "showHidden", "hiddenFirst", "foldersFirst", "statusBar", "keyboardShortcuts",
        "settings"
    ]
    property var toolbarHidden: []
    // Where the buttons of the strip live: "aboveLocationBar" puts them on a
    // new toolbar above the location bar, "sidebar" a vertical line beside
    // the places, "rightView" a vertical line beside the view,
    // "aboveStatusBar" above the status bar, "box" gathers them under one button.
    property string toolbarPosition: "box"
    // The buttons of the strip hide themselves when the window is not used
    // any more.
    property bool toolbarAutoHide: true
    // The strip is away now, the window has lost the focus.
    property bool toolbarAway: false

    // The keys of the actions, the user can change them in the settings.
    property var shortcuts: ({})
    // A key is waited for, the other shortcuts are off while it is.
    property bool capturingShortcut: false
    property string capturingId: ""

    // The actions that have a key. The list is shown in the settings.
    // The labels are translation keys, they are translated by the consumer
    // so that the rows follow a language switch immediately.
    readonly property var shortcutCatalog: [
        { "id": "copy", "label": "shortcut.copy", "sequence": "Ctrl+C" },
        { "id": "cut", "label": "shortcut.cut", "sequence": "Ctrl+X" },
        { "id": "paste", "label": "shortcut.paste", "sequence": "Ctrl+V" },
        { "id": "copyTo", "label": "menu.copyTo", "sequence": "Ctrl+Shift+C" },
        { "id": "moveTo", "label": "menu.moveTo", "sequence": "Ctrl+Shift+X" },
        { "id": "selectAll", "label": "shortcut.selectAll", "sequence": "Ctrl+A" },
        { "id": "delete", "label": "shortcut.delete", "sequence": "Shift+Delete" },
        { "id": "trash", "label": "shortcut.trash", "sequence": "Delete" },
        { "id": "rename", "label": "shortcut.rename", "sequence": "F2" },
        { "id": "newFolder", "label": "shortcut.newFolder", "sequence": "Ctrl+N" },
        { "id": "refresh", "label": "shortcut.refresh", "sequence": "F5" },
        { "id": "search", "label": "shortcut.search", "sequence": "Ctrl+F" },
        { "id": "showHidden", "label": "shortcut.showHidden", "sequence": "Ctrl+Shift+H" },
        { "id": "back", "label": "shortcut.back", "sequence": "Alt+Left" },
        { "id": "forward", "label": "shortcut.forward", "sequence": "Alt+Right" },
        { "id": "up", "label": "shortcut.up", "sequence": "Alt+Up" },
        { "id": "home", "label": "shortcut.home", "sequence": "Alt+Home" },
        { "id": "viewList", "label": "shortcut.viewList", "sequence": "Ctrl+1" },
        { "id": "viewDetails", "label": "shortcut.viewDetails", "sequence": "Ctrl+2" },
        { "id": "viewGrid", "label": "shortcut.viewGrid", "sequence": "Ctrl+3" },
        { "id": "viewCompact", "label": "shortcut.viewCompact", "sequence": "Ctrl+4" },
        { "id": "newTab", "label": "shortcut.newTab", "sequence": "Ctrl+T" },
        { "id": "closeTab", "label": "shortcut.closeTab", "sequence": "Ctrl+W" },
        { "id": "restoreTab", "label": "shortcut.restoreTab", "sequence": "Ctrl+Shift+T" },
        { "id": "tab1", "label": "shortcut.tab!1", "sequence": "Alt+1" },
        { "id": "tab2", "label": "shortcut.tab!2", "sequence": "Alt+2" },
        { "id": "tab3", "label": "shortcut.tab!3", "sequence": "Alt+3" },
        { "id": "tab4", "label": "shortcut.tab!4", "sequence": "Alt+4" },
        { "id": "tab5", "label": "shortcut.tab!5", "sequence": "Alt+5" },
        { "id": "tab6", "label": "shortcut.tab!6", "sequence": "Alt+6" },
        { "id": "tab7", "label": "shortcut.tab!7", "sequence": "Alt+7" },
        { "id": "tab8", "label": "shortcut.tab!8", "sequence": "Alt+8" },
        { "id": "tab9", "label": "shortcut.tab!9", "sequence": "Alt+9" },
        { "id": "tab10", "label": "shortcut.tab!10", "sequence": "Alt+0" },
        { "id": "settings", "label": "shortcut.settings", "sequence": "Ctrl+," },
        { "id": "escape", "label": "shortcut.escape", "sequence": "Escape" },
        { "id": "quit", "label": "shortcut.quit", "sequence": "Ctrl+Q" }
    ]

    // The translated label of a catalog entry, "!" separates a number
    // suffix that must stay outside the translation.
    function shortcutLabel(entry) {
        var parts = entry.label.split("!");
        return I18n.t(parts[0]) + (parts.length > 1 ? " " + parts[1] : "");
    }

    // The key of an action, the one the user has chosen. An empty entry
    // stands for an action that was given up, so that its key could go to
    // another action.
    function shortcutSequence(id) {
        if (shortcuts && shortcuts[id] !== undefined)
            return shortcuts[id];
        for (var i = 0; i < shortcutCatalog.length; i++) {
            if (shortcutCatalog[i].id === id)
                return shortcutCatalog[i].sequence;
        }
        return "";
    }

    // Remember the key of an action.
    function setShortcut(id, sequence) {
        // Validate: F1–F12 and Escape may stand alone, everything else needs
        // at least one modifier key (Ctrl / Alt / Shift / Super).
        var parts = sequence.split("+");
        var keyName = parts[parts.length - 1];
        var isModifierless =
            keyName === "Escape" ||
            (keyName.length === 2 && keyName[0] === "F" && keyName[1] >= "1" && keyName[1] <= "9") ||
            keyName === "F10" || keyName === "F11" || keyName === "F12";
        var hasModifier = parts.length > 1;
        if (!isModifierless && !hasModifier)
            return;
        var map = {};
        for (var key in shortcuts)
            map[key] = shortcuts[key];
        // If another action already uses this key, give it up so the same
        // combination is not bound twice. An action that has the key in
        // the catalogue counts as well, so it is given up explicitly.
        if (sequence.length > 0) {
            for (var c = 0; c < shortcutCatalog.length; c++) {
                var otherId = shortcutCatalog[c].id;
                if (otherId === id)
                    continue;
                var effective = map[otherId] !== undefined
                    ? map[otherId] : shortcutCatalog[c].sequence;
                if (effective === sequence)
                    map[otherId] = "";
            }
            for (var other in map) {
                if (other !== id && map[other] === sequence)
                    map[other] = "";
            }
        }
        map[id] = sequence;
        shortcuts = map;
        touch();
    }

    // Give every action its key back.
    function resetShortcuts() {
        shortcuts = {};
        touch();
    }

    // The name of a key for the sequence of a shortcut.
    readonly property var keyNames: ({
        [Qt.Key_Escape]: "Escape",
        [Qt.Key_Tab]: "Tab",
        [Qt.Key_Backspace]: "Backspace",
        [Qt.Key_Return]: "Return",
        [Qt.Key_Enter]: "Enter",
        [Qt.Key_Insert]: "Insert",
        [Qt.Key_Delete]: "Delete",
        [Qt.Key_Home]: "Home",
        [Qt.Key_End]: "End",
        [Qt.Key_Left]: "Left",
        [Qt.Key_Up]: "Up",
        [Qt.Key_Right]: "Right",
        [Qt.Key_Down]: "Down",
        [Qt.Key_PageUp]: "PageUp",
        [Qt.Key_PageDown]: "PageDown",
        [Qt.Key_F1]: "F1",
        [Qt.Key_F2]: "F2",
        [Qt.Key_F3]: "F3",
        [Qt.Key_F4]: "F4",
        [Qt.Key_F5]: "F5",
        [Qt.Key_F6]: "F6",
        [Qt.Key_F7]: "F7",
        [Qt.Key_F8]: "F8",
        [Qt.Key_F9]: "F9",
        [Qt.Key_F10]: "F10",
        [Qt.Key_F11]: "F11",
        [Qt.Key_F12]: "F12",
        [Qt.Key_Meta]: "Super"
    })

    // The sequence of a key press, empty when the key cannot be used.
    function sequenceFromEvent(event) {
        var name = keyNames[event.key];
        if (!name) {
            if (event.key >= 32 && event.key < 127)
                name = String.fromCharCode(event.key).toUpperCase();
            else
                return "";
        }
        var parts = [];
        if (event.modifiers & Qt.ControlModifier)
            parts.push("Ctrl");
        if (event.modifiers & Qt.AltModifier)
            parts.push("Alt");
        if (event.modifiers & Qt.ShiftModifier)
            parts.push("Shift");
        if (event.modifiers & Qt.MetaModifier)
            parts.push("Meta");
        parts.push(name);
        return parts.join("+");
    }

    // ------------------------------------------------------------- session
    property string lastPath: ""
    property string language: "en"
    // How dates and times are displayed. "24h" / "12h" for the clock and
    // "iso", "dmy", "mdy", "locale" for the calendar date.
    property string timeFormat: "24h"
    property string dateFormat: "iso"
    Component.onCompleted: {
        // The language of the desktop is used when no language was picked
        // yet. Qt.locale().name gives the locale, for example "ar_EG".
        try {
            var code = String(Qt.locale().name).split("_")[0].toLowerCase();
            if (["ar", "he", "fa", "ur"].indexOf(code) !== -1)
                language = code;
        } catch (e) {
            // The locale of the desktop is not known, keep "en".
        }
    }

    // Zoom of the file views, changed with ctrl + mouse wheel.
    property real viewScale: 1.0

    // Width of the left side panel.
    property real mainPanelWidth: 250
    // Width of the tree view panel inside ViewArea.
    property real treeViewWidth: 300
    // Width of the settings panel that slides in from the edge. Its inner
    // edge is dragged to change it, and the width is kept.
    property real settingsPanelWidth: 340
    // The sizes of the thumbnails that the settings offer. They stand in a
    // table together with the width of the tile that holds them.
    readonly property var thumbnailSizes: [32, 64, 128, 256, 512, 1024, 2048]
    // The width of the tile that belongs to a size of a thumbnail, as it is
    // set at the first start.
    readonly property var defaultTileWidths: ({
        "32": 200,
        "64": 250,
        "128": 300,
        "256": 300,
        "512": 350,
        "1024": 400,
        "2048": 500
    })
    // The widest a tile may become. A tile of a big thumbnail needs room
    // for the picture and for the name beside it.
    readonly property int maxTileWidth: 2400
    // The width of the tile that belongs to every size of a thumbnail. Every
    // size has a width of its own, the settings let it be moved.
    property var thumbnailTileWidths: Object.assign({}, defaultTileWidths)
    // The width of a tile of the grid view, in pixels. It belongs to the size
    // of the thumbnail and is not a limit: the tile is as wide as this.
    property int gridTileWidth: 400
    // The version of the settings. It is raised when the meaning of a
    // setting changes, so that the old value can be moved to the new one.
    property int settingsVersion: 3
    // Text and icon size of each folder row in the tree.
    property int treeTextSize: 16
    property int treeIconSize: 18
    property int treeArrowSize: 18
    property int treeIndentSize: 8

    // How the list, grid, compact and details views are arranged: the columns
    // stand next to each other (horizontal) or one below the other (vertical).
    // The views scroll down by default.
    property string listScrollDirection: "vertical"
    property string gridScrollDirection: "vertical"
    property string compactScrollDirection: "vertical"
    property string detailsScrollDirection: "vertical"

    // Where the name and the size of a tile of the grid view stand: beside
    // the thumbnail ("right") or below it ("below"). This is the place that
    // the sizes of the thumbnails follow that have no place of their own.
    property string gridTextPosition: "right"
    // The place of the name for the sizes of the thumbnails that have a
    // place of their own. A size that is not in here follows the place
    // above.
    property var thumbnailTextPositions: ({})
    // The place of the name for the sizes of the thumbnails that come with a
    // place of their own. A size that is not in the map of the settings
    // follows this place, a size that is in it follows its own.
    readonly property var defaultThumbnailTextPositions: ({
        "256": "below",
        "512": "below",
        "1024": "below",
        "2048": "below"
    })

    // ------------------------------------------------------------ internal
    property bool loaded: false
    property bool applyingFolderSettings: false
    signal settingsLoaded()

    property Timer saveTimer: Timer {
        interval: 350
        onTriggered: cfg.flush()
    }

    // The view settings of the folders have a file of their own, they are
    // written with a delay of their own.
    property Timer foldersTimer: Timer {
        interval: 350
        onTriggered: cfg.saveFolderSettings()
    }
    // True when the file of the folders has been read. Until then the file
    // must not be written, an empty file would drop the settings of the
    // folders.
    property bool foldersLoaded: false
    property int folderLoadAttempts: 0
    property Timer folderLoadTimer: Timer {
        interval: 400
        onTriggered: cfg.loadFolderSettings()
    }

    onFontSizeChanged: touch()
    onCompactFontSizeChanged: touch()
    onGridFontSizeChanged: touch()
    onListFontSizeChanged: touch()
    onEditorFontSizeChanged: touch()
    onEditorWordWrapChanged: touch()
    onIconSizeChanged: touch()
    onToolbarIconSizeChanged: touch()
    onListIconSizeChanged: touch()
    onCompactIconSizeChanged: touch()
    onVideoIconSizeChanged: touch()
    onPhotoIconSizeChanged: touch()
    onArchiveIconSizeChanged: touch()
    onArchiveDefaultAppChanged: touch()
    // A thumbnail size always comes with the width of its tile, so that a
    // bigger thumbnail is shown in a bigger tile.
    onThumbnailSizeChanged: {
        gridTileWidth = tileWidthForThumbnail(thumbnailSize);
        // The size belongs to the folder that is shown, like its view mode.
        // While the settings are read there is no folder to remember it in.
        if (loaded && !applyingFolderSettings)
            viewChanged();
    }
    onSpacingChanged: touch()
    // The room between the things of every view is a setting of its own.
    onCompactSpacingChanged: touch()
    onDetailsSpacingChanged: touch()
    onDialogSpacingChanged: touch()
    onGridSpacingChanged: touch()
    onListSpacingChanged: touch()
    onSidebarSpacingChanged: touch()
    onStatusBarSpacingChanged: touch()
    onTabsSpacingChanged: touch()
    onTilesSpacingChanged: touch()
    onTreeSpacingChanged: touch()
    onToolbarSpacingChanged: touch()
    onToolbarSizeChanged: touch()
    onRowHeightChanged: touch()
    onRadiusChanged: touch()
    onMainPanelWidthChanged: touch()
    onTreeViewWidthChanged: touch()
    onSettingsPanelWidthChanged: touch()
    onTreeTextSizeChanged: touch()
    onTreeIconSizeChanged: touch()
    onTreeArrowSizeChanged: touch()
    onTreeIndentSizeChanged: touch()
    onStatusBarHeightChanged: touch()
    onStatusBarFontSizeChanged: touch()
    onThemeChanged: touch()
    onAccentNameChanged: touch()
    onIconThemeChanged: touch()
    onToolbarPositionChanged: touch()
    onToolbarAutoHideChanged: touch()
    onViewModeChanged: viewChanged()
    onShowTreeChanged: {
        touch();
        saveTabView();
    }
    onSortKeyChanged: {
        viewChanged();
        if (loaded)
            Fs.applyFilter();
    }
    onSortOrderChanged: {
        viewChanged();
        if (loaded)
            Fs.applyFilter();
    }
    onDefaultViewModeChanged: defaultChanged()
    onDefaultSortKeyChanged: defaultChanged()
    onDefaultSortOrderChanged: defaultChanged()
    onDefaultThumbnailSizeChanged: {
        if (loaded && !applyingFolderSettings)
            defaultChanged();
    }
    onFoldersFirstChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onShowHiddenChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onDefaultAppsAskedChanged: touch()
    onHiddenFirstChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onShowExtensionsChanged: touch()
    onShowMainPanelChanged: {
        touch();
        saveTabView();
    }
    onShowStatusBarChanged: touch()
    onPhotoViewerModeChanged: touch()
    onPhotoPanelWidthChanged: touch()
    onPhotoStripHeightChanged: touch()
    onVideoFrameModeChanged: touch()
    onVideoWindowWidthChanged: touch()
    onVideoWindowHeightChanged: touch()
    onPreviewImagesChanged: touch()
    onShowThumbnailsChanged: touch()
    onShowDevicesChanged: touch()
    onFlowColumnsChanged: touch()
    onSearchFoldersChanged: {
        touch();
        if (loaded)
            Fs.refresh();
    }
    onSearchFilesChanged: {
        touch();
        if (loaded)
            Fs.refresh();
    }
    onSearchRegexChanged: {
        touch();
        if (loaded)
            Fs.refresh();
    }
    onSearchSubfoldersChanged: {
        touch();
        if (loaded)
            Fs.refresh();
    }
    onFiltersChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
        // Persist the active filter to the current tab so each tab keeps its own.
        if (loaded && activeTabIndex >= 0 && activeTabIndex < openTabs.length) {
            var tabs = openTabs.slice();
            var tab = tabs[activeTabIndex] || {};
            tab.filters = filters ? filters.slice() : [];
            tabs[activeTabIndex] = tab;
            openTabs = tabs;
        }
    }

    onActiveTabIndexChanged: {
        touch();
        // When switching tabs, load that tab's saved filters.
        if (loaded && activeTabIndex >= 0 && activeTabIndex < openTabs.length) {
            var tab = openTabs[activeTabIndex] || {};
            filters = tab.filters ? tab.filters.slice() : [];
            Fs.applyFilter();
            applyTabView(tab);
        }
    }
    onToolbarOrderChanged: touch()
    onToolbarHiddenChanged: touch()
    onCategoriesChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onDetailColumnsChanged: touch()
    onDetailColumnsByTypeChanged: touch()
    onDateFiltersByTypeChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onActiveDateFiltersChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onCustomDateFiltersChanged: {
        touch();
        if (loaded)
            Fs.applyFilter();
    }
    onDateFilterScopeChanged: touch()
    onFolderSettingsChanged: touch()
    onOpenTabsChanged: touch()
    onStartupTabsChanged: touch()
    onStartupTabsModeChanged: touch()
    onStartupTabsPendingChanged: touch()
    onLastPathChanged: touch()
    onDetailsFontSizeChanged: touch()
    onViewScaleChanged: touch()
    onGridTileWidthChanged: touch()
    onListScrollDirectionChanged: touch()
    onGridScrollDirectionChanged: touch()
    onScrollRowsChanged: touch()
    onGridTextPositionChanged: touch()
    onCompactScrollDirectionChanged: touch()
    onDetailsScrollDirectionChanged: touch()
    onLanguageChanged: {
        I18n.language = language;
        touch();
    }
    onTimeFormatChanged: touch()
    onDateFormatChanged: touch()

    function touch() {
        if (!loaded)
            return;
        saveTimer.restart();
    }

    // Toggle the scroll direction (horizontal <-> vertical) for the current
    // view mode.
    function toggleScrollDirection() {
        if (viewMode === "list")
            listScrollDirection = listScrollDirection === "horizontal" ? "vertical" : "horizontal";
        else if (viewMode === "grid")
            gridScrollDirection = gridScrollDirection === "horizontal" ? "vertical" : "horizontal";
        else if (viewMode === "compact")
            compactScrollDirection = compactScrollDirection === "horizontal" ? "vertical" : "horizontal";
        else if (viewMode === "details")
            detailsScrollDirection = detailsScrollDirection === "horizontal" ? "vertical" : "horizontal";
        touch();
    }

    // A view setting changed: remember it for the current folder when it
    // differs from the default.
    function viewChanged() {
        if (applyingFolderSettings)
            return;
        rememberFolderSetting("viewMode", viewMode);
        rememberFolderSetting("sortKey", sortKey);
        rememberFolderSetting("sortOrder", sortOrder);
        rememberFolderSetting("thumbnailSize", thumbnailSize);
        touch();
    }

    // A default changed: the current folder follows unless it has its own
    // settings, and stale overrides are dropped.
    function defaultChanged() {
        if (applyingFolderSettings)
            return;
        pruneFolderSettings();
        applyFolderSettings(currentFolder);
        touch();
    }

    function defaultFor(key) {
        switch (key) {
        case "viewMode":
            return defaultViewMode;
        case "sortKey":
            return defaultSortKey;
        case "sortOrder":
            return defaultSortOrder;
        case "thumbnailSize":
            return defaultThumbnailSize;
        }
        return undefined;
    }

    // Store a per folder override, but only when it differs from the
    // default. Folders without any difference are not remembered at all.
    function rememberFolderSetting(key, value) {
        // Before the file of the folders was read, remember nothing:
        // an entry built from the defaults cannot be told apart from a
        // real change, and it would clobber the stored overrides.
        if (!currentFolder || !foldersLoaded)
            return;
        var entry = {};
        var existing = folderSettings[currentFolder];
        if (existing) {
            for (var k in existing)
                entry[k] = existing[k];
        }
        if (value === defaultFor(key))
            delete entry[key];
        else
            entry[key] = value;
        var map = {};
        for (var p in folderSettings)
            map[p] = folderSettings[p];
        if (Object.keys(entry).length === 0)
            delete map[currentFolder];
        else
            map[currentFolder] = entry;
        folderSettings = map;
        if (foldersLoaded)
            foldersTimer.restart();
    }

    // Write the view settings of the folders into their own file. Every
    // folder with a setting of its own is in that one file, the folders
    // themselves stay untouched.
    function saveFolderSettings(done) {
        if (!loaded || !foldersLoaded) {
            if (done)
                done();
            return;
        }
        Helper.exec(["folders", "set", JSON.stringify(folderSettings)], function (res) {
            var ok = !!(res && res.ok);
            if (!ok)
                console.log("Batik: the view settings of the folders could not be saved");
            if (done)
                done(ok);
        });
    }

    // Apply the stored settings of a folder, falling back to the defaults.
    function applyFolderSettings(path) {
        var overrides = path && folderSettings[path] ? folderSettings[path] : {};
        applyingFolderSettings = true;
        viewMode = overrides.viewMode !== undefined ? overrides.viewMode : defaultViewMode;
        sortKey = overrides.sortKey !== undefined ? overrides.sortKey : defaultSortKey;
        sortOrder = overrides.sortOrder !== undefined ? overrides.sortOrder : defaultSortOrder;
        // A folder that has no size of its own follows the default. A size
        // that is outside the range of the thumbnails is not used.
        var size = Number(overrides.thumbnailSize);
        thumbnailSize = isFinite(size) && size >= 32 && size <= 2048
            ? size : defaultThumbnailSize;
        applyingFolderSettings = false;
    }

    // The tree and the side panel belong to the tab that is shown. A tab
    // keeps the state it had when it was left, a new tab begins with the
    // state that is shown now.
    property bool applyingTabView: false

    function applyTabView(tab) {
        if (!tab)
            return;
        applyingTabView = true;
        if (tab.showTree !== undefined)
            showTree = !!tab.showTree;
        if (tab.showMainPanel !== undefined)
            showMainPanel = !!tab.showMainPanel;
        applyingTabView = false;
    }

    function saveTabView() {
        if (!loaded || applyingTabView)
            return;
        if (activeTabIndex < 0 || activeTabIndex >= openTabs.length)
            return;
        var tabs = openTabs.slice();
        var tab = tabs[activeTabIndex] || {};
        if (tab.showTree === showTree && tab.showMainPanel === showMainPanel)
            return;
        tab.showTree = showTree;
        tab.showMainPanel = showMainPanel;
        tabs[activeTabIndex] = tab;
        openTabs = tabs;
    }

    // Drop overrides that match the defaults again.
    function pruneFolderSettings() {
        var map = {};
        for (var path in folderSettings) {
            var entry = folderSettings[path];
            var clean = {};
            var has = false;
            for (var key in entry) {
                if (entry[key] === defaultFor(key))
                    continue;
                clean[key] = entry[key];
                has = true;
            }
            if (has)
                map[path] = clean;
        }
        folderSettings = map;
        if (foldersLoaded)
            foldersTimer.restart();
    }

    function snapshot() {
        return {
            "fontSize": fontSize,
            "compactFontSize": compactFontSize,
            "gridFontSize": gridFontSize,
            "listFontSize": listFontSize,
            "editorFontSize": editorFontSize,
            "editorWordWrap": editorWordWrap,
            "detailsFontSize": detailsFontSize,
            "iconSize": iconSize,
            "toolbarIconSize": toolbarIconSize,
            "listIconSize": listIconSize,
            "compactIconSize": compactIconSize,
            "videoIconSize": videoIconSize,
            "photoIconSize": photoIconSize,
            "archiveIconSize": archiveIconSize,
            "archiveDefaultApp": archiveDefaultApp,
            // The old key keeps the value that folders follow by default.
            "thumbnailSize": defaultThumbnailSize,
            "thumbnailTileWidths": thumbnailTileWidths,
            "detailsSpacing": detailsSpacing,
            "gridSpacing": gridSpacing,
            "listSpacing": listSpacing,
            "compactSpacing": compactSpacing,
            "tabsSpacing": tabsSpacing,
            "tilesSpacing": tilesSpacing,
            "treeSpacing": treeSpacing,
            "sidebarSpacing": sidebarSpacing,
            "toolbarSpacing": toolbarSpacing,
            "dialogSpacing": dialogSpacing,
            "statusBarSpacing": statusBarSpacing,
            "spacing": spacing,
            "toolbarSize": toolbarSize,
            "rowHeight": rowHeight,
            "scrollRows": scrollRows,
            "radius": radius,
            "statusBarHeight": statusBarHeight,
            "statusBarFontSize": statusBarFontSize,
            "theme": theme,
            "accentName": accentName,
            "iconTheme": iconTheme,
            "defaultViewMode": defaultViewMode,
            "defaultSortKey": defaultSortKey,
            "defaultSortOrder": defaultSortOrder,
            "defaultThumbnailSize": defaultThumbnailSize,
            "openTabs": openTabs,
            "shortcuts": shortcuts,
            "activeTabIndex": activeTabIndex,
            "startupTabs": startupTabs,
            "startupTabsMode": startupTabsMode,
            "startupTabsPending": startupTabsPending,
            "foldersFirst": foldersFirst,
            "showHidden": showHidden,
            "defaultAppsAsked": defaultAppsAsked,
            "hiddenFirst": hiddenFirst,
            "showExtensions": showExtensions,
            "showMainPanel": showMainPanel,
            "mainPanelWidth": mainPanelWidth,
            "photoViewerMode": photoViewerMode,
            "photoPanelWidth": photoPanelWidth,
            "photoStripHeight": photoStripHeight,
            "videoFrameMode": videoFrameMode,
            "videoWindowWidth": videoWindowWidth,
            "videoWindowHeight": videoWindowHeight,
            "treeViewWidth": treeViewWidth,
            "settingsPanelWidth": settingsPanelWidth,
            "treeTextSize": treeTextSize,
            "treeIconSize": treeIconSize,
            "treeArrowSize": treeArrowSize,
            "treeIndentSize": treeIndentSize,
            "gridTileWidth": gridTileWidth,
            "settingsVersion": settingsVersion,
            "showStatusBar": showStatusBar,
            "previewImages": previewImages,
            "showThumbnails": showThumbnails,
            "showDevices": showDevices,
            "flowColumns": flowColumns,
            "searchFolders": searchFolders,
            "searchFiles": searchFiles,
            "searchRegex": searchRegex,
            "searchSubfolders": searchSubfolders,
            "filter": filters,
            "filters": filters,
            "categories": categories,
            "detailColumns": detailColumns,
            "detailColumnsByType": detailColumnsByType,
            "dateFiltersByType": dateFiltersByType,
            "activeDateFilters": activeDateFilters,
            "customDateFilters": customDateFilters,
            "dateFilterScope": dateFilterScope,
            "toolbarOrder": toolbarOrder,
            "toolbarHidden": toolbarHidden,
            "toolbarPosition": toolbarPosition,
            "toolbarAutoHide": toolbarAutoHide,
            "lastPath": lastPath,
            "language": language,
            "timeFormat": timeFormat,
            "dateFormat": dateFormat,
            "viewScale": viewScale,
            "listScrollDirection": listScrollDirection,
            "gridScrollDirection": gridScrollDirection,
            "gridTextPosition": gridTextPosition,
            "thumbnailTextPositions": thumbnailTextPositions,
            "compactScrollDirection": compactScrollDirection,
            "detailsScrollDirection": detailsScrollDirection
        };
    }

    function flush(done) {
        // The settings are only written when they could be read. A program
        // that starts without them would write the defaults over the values
        // of the user.
        if (!loaded || !settingsReadable) {
            if (done)
                done();
            return;
        }
        Helper.exec(["config", "set", "settings", JSON.stringify(snapshot())], function (res) {
            if (!res || !res.ok)
                console.log("Batik: the settings could not be saved");
            if (done)
                done(!!(res && res.ok));
        });
    }

    // The width of a tile that belongs to a thumbnail size.
    function tileWidthForThumbnail(size) {
        var key = String(size);
        if (thumbnailTileWidths && thumbnailTileWidths[key] !== undefined)
            return thumbnailTileWidths[key];
        if (defaultTileWidths[key] !== undefined)
            return defaultTileWidths[key];
        return gridTileWidth;
    }

    // The width of the tile of a size of a thumbnail is moved. The width of
    // the size that is shown now is the width of the grid as well, so that
    // the view follows the bar that is moved.
    function setTileWidthForThumbnail(size, width) {
        var key = String(size);
        var widths = Object.assign({}, thumbnailTileWidths);
        widths[key] = Math.max(100, Math.min(maxTileWidth, Math.round(width)));
        thumbnailTileWidths = widths;
        if (thumbnailSize === size)
            gridTileWidth = widths[key];
        touch();
    }

    // The widths of the tiles are put back to the widths that belong to the
    // sizes of the thumbnails. Every size has a tile that is wide enough
    // for its picture again.
    function resetTileWidths() {
        thumbnailTileWidths = Object.assign({}, defaultTileWidths);
        gridTileWidth = tileWidthForThumbnail(thumbnailSize);
        touch();
    }

    // The place of the name in a tile for a size of a thumbnail. A size that
    // has no place of its own follows the place of all the sizes.
    function textPositionForThumbnail(size) {
        var key = String(size);
        var own = thumbnailTextPositions[key];
        if (own === "right" || own === "below")
            return own;
        var fallback = defaultThumbnailTextPositions[key];
        if (fallback === "right" || fallback === "below")
            return fallback;
        return gridTextPosition;
    }

    // The place of the name is changed for a size of a thumbnail. Only this
    // size follows it, the other ones keep the place they have.
    function toggleTextPositionForThumbnail(size) {
        var key = String(size);
        var positions = Object.assign({}, thumbnailTextPositions);
        positions[key] = textPositionForThumbnail(size) === "below" ? "right" : "below";
        thumbnailTextPositions = positions;
        touch();
    }

    function apply(data) {
        if (!data)
            return;
        // The metrics have a lower bound, older settings are lifted to it.
        fontSize = Math.max(10, data["fontSize"] !== undefined ? data["fontSize"] : fontSize);
        compactFontSize = Math.max(10, data["compactFontSize"] !== undefined ? data["compactFontSize"] : compactFontSize);
        gridFontSize = Math.max(10, data["gridFontSize"] !== undefined ? data["gridFontSize"] : gridFontSize);
        listFontSize = Math.max(10, data["listFontSize"] !== undefined ? data["listFontSize"] : listFontSize);
        editorFontSize = Math.max(8, data["editorFontSize"] !== undefined ? data["editorFontSize"] : editorFontSize);
        editorWordWrap = data["editorWordWrap"] !== undefined ? data["editorWordWrap"] : editorWordWrap;
        detailsFontSize = Math.max(10, data["detailsFontSize"] !== undefined ? data["detailsFontSize"] : detailsFontSize);
        iconSize = Math.min(48, Math.max(28, data["iconSize"] !== undefined ? data["iconSize"] : iconSize));
        toolbarIconSize = Math.min(48, Math.max(32, data["toolbarIconSize"] !== undefined ? data["toolbarIconSize"] : toolbarIconSize));
        listIconSize = Math.min(48, Math.max(12,
            data["listIconSize"] !== undefined ? data["listIconSize"] : listIconSize));
        compactIconSize = Math.min(48, Math.max(12,
            data["compactIconSize"] !== undefined ? data["compactIconSize"] : compactIconSize));
        videoIconSize = Math.min(48, Math.max(16,
            data["videoIconSize"] !== undefined ? data["videoIconSize"] : videoIconSize));
        photoIconSize = Math.min(48, Math.max(16,
            data["photoIconSize"] !== undefined ? data["photoIconSize"] : photoIconSize));
        archiveIconSize = Math.min(48, Math.max(12,
            data["archiveIconSize"] !== undefined ? data["archiveIconSize"] : archiveIconSize));
        archiveDefaultApp = data["archiveDefaultApp"] !== undefined
            ? String(data["archiveDefaultApp"]) : archiveDefaultApp;
        // The size in the settings file is the size that folders follow
        // when they have no size of their own. Older files have only this
        // one size, so it becomes the default.
        var savedThumbnailSize = data["defaultThumbnailSize"] !== undefined
            ? data["defaultThumbnailSize"] : data["thumbnailSize"];
        defaultThumbnailSize = Math.min(2048, Math.max(32,
            savedThumbnailSize !== undefined ? savedThumbnailSize : defaultThumbnailSize));
        thumbnailSize = defaultThumbnailSize;
        detailsSpacing = Math.max(2, data["detailsSpacing"] !== undefined ? data["detailsSpacing"] : detailsSpacing);
        gridSpacing = Math.max(8, data["gridSpacing"] !== undefined ? data["gridSpacing"] : gridSpacing);
        listSpacing = Math.max(2, data["listSpacing"] !== undefined ? data["listSpacing"] : listSpacing);
        compactSpacing = Math.max(2, data["compactSpacing"] !== undefined ? data["compactSpacing"] : compactSpacing);
        tabsSpacing = Math.max(2, data["tabsSpacing"] !== undefined ? data["tabsSpacing"] : tabsSpacing);
        tilesSpacing = Math.max(2, data["tilesSpacing"] !== undefined ? data["tilesSpacing"] : tilesSpacing);
        treeSpacing = Math.max(2, data["treeSpacing"] !== undefined ? data["treeSpacing"] : treeSpacing);
        sidebarSpacing = Math.max(2, data["sidebarSpacing"] !== undefined ? data["sidebarSpacing"] : sidebarSpacing);
        toolbarSpacing = Math.max(2, data["toolbarSpacing"] !== undefined ? data["toolbarSpacing"] : toolbarSpacing);
        dialogSpacing = Math.max(2, data["dialogSpacing"] !== undefined ? data["dialogSpacing"] : dialogSpacing);
        statusBarSpacing = Math.max(2, data["statusBarSpacing"] !== undefined ? data["statusBarSpacing"] : statusBarSpacing);
        spacing = Math.max(2, data["spacing"] !== undefined ? data["spacing"] : spacing);
        toolbarSize = Math.max(32, data["toolbarSize"] !== undefined ? data["toolbarSize"] : toolbarSize);
        rowHeight = Math.max(30, data["rowHeight"] !== undefined ? data["rowHeight"] : rowHeight);
        // The scroll speed used to be the distance that one notch of the
        // wheel moved the content, in pixels. It is now the number of rows
        // or columns that one notch moves, the old value is moved with the
        // height of a row.
        var lines = data["scrollRows"] !== undefined ? data["scrollRows"] : scrollRows;
        if (data["scrollRows"] === undefined && data["scrollSpeed"] !== undefined)
            lines = Math.round(data["scrollSpeed"] / Math.max(20, rowHeight));
        scrollRows = Math.max(1, Math.min(15, lines));
        radius = Math.max(0, data["radius"] !== undefined ? data["radius"] : radius);
        statusBarHeight = Math.max(20, data["statusBarHeight"] !== undefined ? data["statusBarHeight"] : statusBarHeight);
        statusBarFontSize = Math.max(8, data["statusBarFontSize"] !== undefined ? data["statusBarFontSize"] : statusBarFontSize);
        theme = data["theme"] !== undefined ? data["theme"] : theme;
        accentName = data["accentName"] !== undefined ? data["accentName"] : accentName;
        iconTheme = data["iconTheme"] !== undefined ? data["iconTheme"] : iconTheme;
        // Older settings stored the view settings as a global default.
        defaultViewMode = data["defaultViewMode"] !== undefined ? data["defaultViewMode"]
            : (data["viewMode"] !== undefined ? data["viewMode"] : defaultViewMode);
        defaultSortKey = data["defaultSortKey"] !== undefined ? data["defaultSortKey"]
            : (data["sortKey"] !== undefined && data["sortKey"] !== "name" ? data["sortKey"] : defaultSortKey);
        defaultSortOrder = data["defaultSortOrder"] !== undefined ? data["defaultSortOrder"]
            : (data["sortOrder"] !== undefined ? data["sortOrder"] : defaultSortOrder);
        // The tree used to be one setting for every folder, it is now part
        // of the view of a folder and the tree is shown by default.
        // The view settings of the folders live in a file of their own now.
        // The ones of the settings file are only read to fill that file the
        // first time.
        legacyFolderSettings = data["folderSettings"] !== undefined ? (typeof data["folderSettings"] === "object" ? data["folderSettings"] : {}) : {};
        openTabs = data["openTabs"] !== undefined ? (Array.isArray(data["openTabs"]) ? data["openTabs"] : []) : [];
        shortcuts = data["shortcuts"] !== undefined ? (typeof data["shortcuts"] === "object" && data["shortcuts"] !== null ? data["shortcuts"] : {}) : {};
        activeTabIndex = data["activeTabIndex"] !== undefined ? data["activeTabIndex"] : 0;
        startupTabs = data["startupTabs"] !== undefined ? (Array.isArray(data["startupTabs"]) ? data["startupTabs"] : []) : [];
        startupTabsMode = data["startupTabsMode"] !== undefined ? data["startupTabsMode"] : "restore";
        startupTabsPending = data["startupTabsPending"] !== undefined ? data["startupTabsPending"] : false;
        foldersFirst = data["foldersFirst"] !== undefined ? data["foldersFirst"] : foldersFirst;
        showHidden = data["showHidden"] !== undefined ? data["showHidden"] : showHidden;
        defaultAppsAsked = data["defaultAppsAsked"] !== undefined ? data["defaultAppsAsked"] : defaultAppsAsked;
        hiddenFirst = data["hiddenFirst"] !== undefined ? data["hiddenFirst"] : hiddenFirst;
        showExtensions = data["showExtensions"] !== undefined ? data["showExtensions"] : showExtensions;
        showMainPanel = data["showMainPanel"] !== undefined ? data["showMainPanel"] : showMainPanel;
        mainPanelWidth = data["mainPanelWidth"] !== undefined ? data["mainPanelWidth"] : mainPanelWidth;
        photoViewerMode = data["photoViewerMode"] !== undefined ? data["photoViewerMode"] : photoViewerMode;
        photoPanelWidth = data["photoPanelWidth"] !== undefined ? data["photoPanelWidth"] : photoPanelWidth;
        photoStripHeight = Math.max(40, Math.min(400, data["photoStripHeight"] !== undefined ? data["photoStripHeight"] : photoStripHeight));
        // The way the video is shown and the size of its window.
        // The old way of showing the video is still read.
        var videoFrame = data["videoFrameMode"] !== undefined
            ? data["videoFrameMode"] : data["videoSizeMode"];
        if (videoFrame === "fill")
            videoFrame = "fit";
        if (videoFrame !== "fit" && videoFrame !== "double"
                && videoFrame !== "actual")
            videoFrame = "actual";
        videoFrameMode = videoFrame;
        videoWindowWidth = Math.max(0, Math.min(16384,
            data["videoWindowWidth"] !== undefined ? data["videoWindowWidth"] : videoWindowWidth));
        videoWindowHeight = Math.max(0, Math.min(16384,
            data["videoWindowHeight"] !== undefined ? data["videoWindowHeight"] : videoWindowHeight));
        treeViewWidth = data["treeViewWidth"] !== undefined ? data["treeViewWidth"] : treeViewWidth;
        settingsPanelWidth = Math.max(240, Math.min(1200,
            data["settingsPanelWidth"] !== undefined ? data["settingsPanelWidth"] : settingsPanelWidth));
        var legacyTreeSize = data["treeItemSize"] !== undefined ? data["treeItemSize"] : 12;
        treeTextSize = Math.max(10, Math.min(24,
            data["treeTextSize"] !== undefined ? data["treeTextSize"] : legacyTreeSize));
        treeIconSize = Math.max(12, Math.min(36,
            data["treeIconSize"] !== undefined ? data["treeIconSize"] : legacyTreeSize + 4));
        treeArrowSize = Math.max(16, Math.min(48,
            data["treeArrowSize"] !== undefined ? data["treeArrowSize"] : legacyTreeSize + 2));
        treeIndentSize = Math.max(4, Math.min(20,
            data["treeIndentSize"] !== undefined ? data["treeIndentSize"]
                : Math.max(8, Math.round(treeArrowSize * 0.8))));
        // The width of a grid tile belongs to the size of its thumbnail now.
        // Every size of a thumbnail has a width of its own, and the bar of
        // the settings can move it. A tile is as wide as the table of the
        // settings says instead of being limited to a maximum width.
        var tileWidths = Object.assign({}, defaultTileWidths);
        if (data["thumbnailTileWidths"] !== undefined) {
            var savedWidths = data["thumbnailTileWidths"];
            for (var tileKey in savedWidths) {
                var tileWidth = savedWidths[tileKey];
                if (typeof tileWidth === "number" && tileWidth >= 100 && tileWidth <= maxTileWidth)
                    tileWidths[tileKey] = Math.round(tileWidth);
            }
        }
        thumbnailTileWidths = tileWidths;
        gridTileWidth = tileWidthForThumbnail(thumbnailSize);
        showStatusBar = data["showStatusBar"] !== undefined ? data["showStatusBar"] : showStatusBar;
        previewImages = data["previewImages"] !== undefined ? data["previewImages"] : previewImages;
        showThumbnails = data["showThumbnails"] !== undefined ? data["showThumbnails"] : showThumbnails;
        showDevices = data["showDevices"] !== undefined ? data["showDevices"] : showDevices;
        flowColumns = data["flowColumns"] !== undefined ? data["flowColumns"] : flowColumns;
        searchFolders = data["searchFolders"] !== undefined ? data["searchFolders"] : searchFolders;
        searchFiles = data["searchFiles"] !== undefined ? data["searchFiles"] : searchFiles;
        searchRegex = data["searchRegex"] !== undefined ? data["searchRegex"] : searchRegex;
        searchSubfolders = data["searchSubfolders"] !== undefined ? data["searchSubfolders"] : searchSubfolders;
        // The file types that are shown used to be a single type.
        if (data["filters"] !== undefined)
            filters = data["filters"];
        else if (data["filter"] !== undefined && data["filter"] !== "all")
            filters = [data["filter"]];
        else
            filters = [];
        categories = data["categories"] !== undefined ? data["categories"] : defaultCategories;
        detailColumns = data["detailColumns"] !== undefined ? data["detailColumns"] : detailColumns;
        detailColumnsByType = data["detailColumnsByType"] !== undefined ? data["detailColumnsByType"] : {};
        if (data["dateFiltersByType"] !== undefined) {
            dateFiltersByType = data["dateFiltersByType"];
            activeDateFilters = data["activeDateFilters"] !== undefined ? data["activeDateFilters"] : {};
        } else {
            var oldPeriods = data["dateFilters"] !== undefined ? data["dateFilters"] : [];
            var oldActivePeriod = data["dateFilter"] !== undefined ? data["dateFilter"] : "";
            var scopedPeriods = { "all": oldPeriods };
            var scopedActive = { "all": oldActivePeriod };
            for (var t = 0; t < categories.length; t++) {
                scopedPeriods[categories[t].id] = JSON.parse(JSON.stringify(oldPeriods));
                scopedActive[categories[t].id] = oldActivePeriod;
            }
            dateFiltersByType = scopedPeriods;
            activeDateFilters = scopedActive;
        }
        dateFilterScope = data["dateFilterScope"] !== undefined ? data["dateFilterScope"] : "all";
        customDateFilters = data["customDateFilters"] !== undefined ? data["customDateFilters"] : {};
        migrateDateFiltersByType();
        // Drop columns that do not exist any more.
        var columns = [];
        for (var c = 0; c < detailColumns.length; c++) {
            if (detailColumn(detailColumns[c]))
                columns.push(detailColumns[c]);
        }
        detailColumns = columns;
        migrateFilter();
        toolbarOrder = (Array.isArray(data["toolbarOrder"]) ? data["toolbarOrder"] : toolbarOrder)
            .filter(function (id) { return id !== "datefilter" && id !== "periods" && id !== "viewmode" && id !== "sidebar" && id !== "viewtree" && id !== "photoViewer"; });
        toolbarHidden = (Array.isArray(data["toolbarHidden"]) ? data["toolbarHidden"] : toolbarHidden)
            .filter(function (id) { return id !== "datefilter" && id !== "periods" && id !== "viewmode" && id !== "sidebar" && id !== "viewtree" && id !== "photoViewer"; });
        toolbarPosition = data["toolbarPosition"] !== undefined ? data["toolbarPosition"] : toolbarPosition;
        // Migrate old "titlebar" value to "aboveLocationBar".
        if (toolbarPosition === "titlebar")
            toolbarPosition = "aboveLocationBar";
        toolbarAutoHide = data["toolbarAutoHide"] !== undefined ? !!data["toolbarAutoHide"] : toolbarAutoHide;
        lastPath = data["lastPath"] !== undefined ? data["lastPath"] : lastPath;
        language = data["language"] !== undefined ? data["language"] : language;
        timeFormat = data["timeFormat"] !== undefined ? data["timeFormat"] : timeFormat;
        dateFormat = data["dateFormat"] !== undefined ? data["dateFormat"] : dateFormat;
        viewScale = Math.max(0.5, Math.min(2.0,
            data["viewScale"] !== undefined ? data["viewScale"] : viewScale));
        listScrollDirection = data["listScrollDirection"] !== undefined ? data["listScrollDirection"] : listScrollDirection;
        gridScrollDirection = data["gridScrollDirection"] !== undefined ? data["gridScrollDirection"] : gridScrollDirection;
        gridTextPosition = data["gridTextPosition"] !== undefined ? data["gridTextPosition"] : gridTextPosition;
        // Only the two known positions are used, an unknown one falls back.
        if (gridTextPosition !== "right" && gridTextPosition !== "below")
            gridTextPosition = "right";
        // Every size of a thumbnail may have a place of its own for the name.
        var textPositions = {};
        if (data["thumbnailTextPositions"] !== undefined) {
            var savedPositions = data["thumbnailTextPositions"];
            for (var positionKey in savedPositions) {
                var position = savedPositions[positionKey];
                if (position === "right" || position === "below")
                    textPositions[positionKey] = position;
            }
        }
        thumbnailTextPositions = textPositions;
        compactScrollDirection = data["compactScrollDirection"] !== undefined ? data["compactScrollDirection"] : compactScrollDirection;
        detailsScrollDirection = data["detailsScrollDirection"] !== undefined ? data["detailsScrollDirection"] : detailsScrollDirection;
        I18n.language = language;
        // Start with the defaults; the folder overrides are applied as soon
        // as a folder is opened.
        applyFolderSettings("");
        // Icons that did not exist when the settings were written are
        // inserted at their catalogue position.
        var order = toolbarOrder.slice();
        for (var i = 0; i < toolbarCatalog.length; i++) {
            var id = toolbarCatalog[i].id;
            if (order.indexOf(id) !== -1)
                continue;
            var insertAt = order.length;
            for (var j = 0; j < order.length; j++) {
                var other = toolbarItem(order[j]);
                if (other && toolbarCatalog.indexOf(other) > i) {
                    insertAt = j;
                    break;
                }
            }
            order.splice(insertAt, 0, id);
        }
        toolbarOrder = order;
    }

    function load() {
        loadAttempts = loadAttempts + 1;
        Helper.exec(["config", "get", "settings"], function (res) {
            if (res && res.ok) {
                // The helper says whether the settings file is there and
                // whether it can be understood. A file that is not there at
                // all is not a fault: the defaults may be written. A file
                // that is there but cannot be read must not be written
                // over, for the values of the user may still be in it.
                // A helper that does not say it is judged by the value it
                // gives.
                var readable = res.readable !== undefined
                    ? res.readable === true
                    : !!res.value;
                if (readable) {
                    if (res.value)
                        apply(res.value);
                    settingsReadable = true;
                    loaded = true;
                    cfg.settingsLoaded();
                    loadFolderSettings();
                    return;
                }
            }
            // The settings could not be read yet, the helper may still be
            // starting. They are read again a few times; until they are
            // there, nothing is written, so that the values of the user are
            // not replaced by the defaults.
            if (loadAttempts < 6) {
                loadTimer.restart();
                return;
            }
            console.warn("batik: the settings could not be read, they are not written");
            loaded = true;
            // The window stands waiting for this signal, so it comes even
            // when the settings could not be read. Nothing is written.
            cfg.settingsLoaded();
            loadFolderSettings();
        });
    }

    // How many times the settings were read. The reading is done again
    // after a short while when it did not work.
    property int loadAttempts: 0
    // True when the settings could be read. They are only written when this
    // is true.
    property bool settingsReadable: false
    property Timer loadTimer: Timer {
        interval: 400
        onTriggered: cfg.load()
    }

    // Read the view settings of the folders from their own file. The ones
    // of a settings file of an older version are moved into it, so that
    // every folder with a setting of its own is in that one file.
    function loadFolderSettings() {
        Helper.exec(["folders", "get"], function (res) {
            // A file that could not be read is not treated as an empty one.
            // Writing the empty settings back would drop every setting of
            // the user, so the reading is tried again and writing stays
            // off until it works.
            var readable = res && res.ok === true && res.folders
                && typeof res.folders === "object" && !Array.isArray(res.folders);
            if (!readable) {
                if (folderLoadAttempts < 6) {
                    folderLoadAttempts++;
                    folderLoadTimer.restart();
                    return;
                }
                console.warn("batik: the view settings of the folders could not be read, they are not written");
                return;
            }
            folderLoadAttempts = 0;
            var stored = res.folders;
            var legacy = legacyFolderSettings && typeof legacyFolderSettings === "object"
                ? legacyFolderSettings : {};
            var count = Object.keys(stored).length;
            // Changes made before the file was read are kept over it, so
            // that they are not dropped by the reading.
            var pending = folderSettings && typeof folderSettings === "object"
                ? folderSettings : {};
            // The file of the folders is known now, it may be written.
            foldersLoaded = true;
            if (count === 0 && Object.keys(legacy).length > 0) {
                // The settings of an older version are moved into the file
                // of the folders and are dropped from the settings.
                stored = legacy;
            }
            var merged = {};
            for (var sp in stored) {
                var storedEntry = {};
                if (stored[sp])
                    for (var sk in stored[sp])
                        storedEntry[sk] = stored[sp][sk];
                merged[sp] = storedEntry;
            }
            var hasPending = false;
            for (var pp in pending) {
                if (!pending[pp] || Object.keys(pending[pp]).length === 0)
                    continue;
                // Merged key by key onto the stored entry: an entry
                // built from the defaults before the file was read
                // holds every key at its default and must not wipe
                // the overrides that are stored for the other keys.
                if (!merged[pp])
                    merged[pp] = {};
                for (var pk in pending[pp])
                    merged[pp][pk] = pending[pp][pk];
                if (Object.keys(merged[pp]).length > 0)
                    hasPending = true;
            }
            folderSettings = merged;
            if (count === 0 && Object.keys(legacy).length > 0)
                saveFolderSettings();
            else if (hasPending)
                foldersTimer.restart();
            legacyFolderSettings = {};
            // The folder that is shown follows its own settings again.
            if (currentFolder)
                applyFolderSettings(currentFolder);
        });
    }

    function tabLabel(tab) {
        if (!tab || !tab.path)
            return I18n.t("tabs.newTab");
        var path = String(tab.path).replace(/\/+$/, "");
        if (path.length === 0)
            return "/";
        var index = path.lastIndexOf("/");
        return index < 0 ? path : path.substring(index + 1) || "/";
    }

    function updateTab(index, path, search, filters) {
        if (index < 0 || index >= openTabs.length)
            return;
        var tabs = openTabs.slice();
        var current = tabs[index] || {};
        var tab = {};
        for (var key in current)
            tab[key] = current[key];
        tab.id = current.id || newTabId();
        tab.path = path !== undefined ? path : (current.path || "");
        tab.search = search !== undefined ? search : (current.search || "");
        tab.filters = filters !== undefined ? filters : (current.filters !== undefined ? current.filters : []);
        tabs[index] = tab;
        openTabs = tabs;
    }

    function moveTab(from, to) {
        if (from < 0 || from >= openTabs.length || to < 0 || to >= openTabs.length || from === to)
            return;
        var tabs = openTabs.slice();
        var item = tabs.splice(from, 1)[0];
        tabs.splice(to, 0, item);
        // Store the new order before touching activeTabIndex so its change
        // handler reads the tab that actually lives at the new index.
        openTabs = tabs;
        if (activeTabIndex === from)
            activeTabIndex = to;
        else if (from < activeTabIndex && to >= activeTabIndex)
            activeTabIndex--;
        else if (from > activeTabIndex && to <= activeTabIndex)
            activeTabIndex++;
    }

    function addStartupTab(path) {
        var value = String(path || "").trim();
        if (value.length === 0 || startupTabs.indexOf(value) !== -1)
            return;
        var tabs = startupTabs.slice();
        tabs.push(value);
        startupTabs = tabs;
        startupTabsPending = true;
    }

    function removeStartupTab(index) {
        if (index < 0 || index >= startupTabs.length)
            return;
        var tabs = startupTabs.slice();
        tabs.splice(index, 1);
        startupTabs = tabs;
        startupTabsPending = true;
    }

    function moveStartupTab(from, to) {
        if (from < 0 || from >= startupTabs.length || to < 0 || to >= startupTabs.length || from === to)
            return;
        var tabs = startupTabs.slice();
        var item = tabs.splice(from, 1)[0];
        tabs.splice(to, 0, item);
        startupTabs = tabs;
        startupTabsPending = true;
    }

    function useOpenTabsAtStartup() {
        var tabs = [];
        for (var i = 0; i < openTabs.length; i++) {
            var path = openTabs[i].path;
            if (path && tabs.indexOf(path) === -1)
                tabs.push(path);
        }
        startupTabs = tabs;
        startupTabsPending = true;
    }

    // Toolbar helpers -------------------------------------------------------
    function toolbarItems() {
        var hidden = toolbarHidden;
        var out = [];
        for (var i = 0; i < toolbarOrder.length; i++) {
            var id = toolbarOrder[i];
            if (hidden.indexOf(id) === -1)
                out.push(id);
        }
        return out;
    }

    function setToolbarVisible(id, visible) {
        if (visible)
            showToolbarItem(id);
        else
            hideToolbarItem(id);
    }

    function showToolbarItem(id) {
        var hidden = toolbarHidden.slice();
        var idx = hidden.indexOf(id);
        if (idx !== -1)
            hidden.splice(idx, 1);
        toolbarHidden = hidden;
        if (toolbarOrder.indexOf(id) === -1) {
            var order = toolbarOrder.slice();
            order.push(id);
            toolbarOrder = order;
        }
    }

    function hideToolbarItem(id) {
        if (toolbarHidden.indexOf(id) !== -1)
            return;
        var hidden = toolbarHidden.slice();
        hidden.push(id);
        toolbarHidden = hidden;
    }

    function isToolbarVisible(id) {
        return toolbarHidden.indexOf(id) === -1;
    }

    // Detail columns --------------------------------------------------------
    // The key the order of the files uses: the date columns are called
    // modified/created, the order uses mtime/ctime.
    function detailSortKey(key) {
        if (key === "modified")
            return "mtime";
        if (key === "created")
            return "ctime";
        return key;
    }

    function detailColumn(key) {
        for (var i = 0; i < detailColumnCatalog.length; i++) {
            if (detailColumnCatalog[i].key === key)
                return detailColumnCatalog[i];
        }
        return null;
    }

    // The date columns stand at the end of the details view, they are the
    // widest ones.
    function detailColumnRuleOrder(keys) {
        var out = [];
        for (var i = 0; i < keys.length; i++) {
            if (keys[i] !== "created" && keys[i] !== "modified")
                out.push(keys[i]);
        }
        for (var j = 0; j < keys.length; j++) {
            if (keys[j] === "created" || keys[j] === "modified")
                out.push(keys[j]);
        }
        return out;
    }

    function detailColumnsForScope(scope) {
        if (!scope || scope === "all")
            return detailColumns.slice();
        if (detailColumnsByType[scope] !== undefined)
            return detailColumnsByType[scope].slice();
        return typeColumns[scope] ? typeColumns[scope].slice() : ["size", "type", "modified", "created", "perms"];
    }

    function setDetailColumnVisibleForScope(scope, key, visible) {
        if (scope === "all" || !scope) {
            setDetailColumnVisible(key, visible);
            return;
        }
        var columns = detailColumnsForScope(scope);
        var index = columns.indexOf(key);
        if (visible && index === -1) {
            // Keep the catalogue order when a column is added again.
            columns.push(key);
            var ordered = [];
            for (var i = 0; i < detailColumnCatalog.length; i++) {
                if (columns.indexOf(detailColumnCatalog[i].key) !== -1)
                    ordered.push(detailColumnCatalog[i].key);
            }
            columns = ordered;
        } else if (!visible && index !== -1) {
            columns.splice(index, 1);
        }
        var byType = {};
        for (var type in detailColumnsByType)
            byType[type] = detailColumnsByType[type];
        byType[scope] = columns;
        detailColumnsByType = byType;
    }

    // A new column joins the columns that can be moved, the date columns
    // keep their place at the end. The order of the columns that are
    // already there is not touched.
    function addDetailColumnForScope(scope, key) {
        // The order the view shows, the date columns stand at the end.
        var columns = detailColumnRuleOrder(detailColumnsForScope(scope));
        if (columns.indexOf(key) !== -1)
            return;
        // The new column goes in front of the date columns.
        var at = columns.length;
        for (var i = 0; i < columns.length; i++) {
            if (columns[i] === "created" || columns[i] === "modified") {
                at = i;
                break;
            }
        }
        columns.splice(at, 0, key);
        if (!scope || scope === "all") {
            detailColumns = columns;
            return;
        }
        var byType = {};
        for (var type in detailColumnsByType)
            byType[type] = detailColumnsByType[type];
        byType[scope] = columns;
        detailColumnsByType = byType;
    }

    // The columns that can still be added to the details view: the ones
    // that are missing in a scope that the view shows.
    function addableDetailColumns() {
        var scopes = detailColumnScopes();
        var out = [];
        for (var i = 0; i < detailColumnCatalog.length; i++) {
            var entry = detailColumnCatalog[i];
            for (var s = 0; s < scopes.length; s++) {
                if (detailColumnsForScope(scopes[s]).indexOf(entry.key) === -1) {
                    out.push(entry);
                    break;
                }
            }
        }
        return out;
    }

    // The columns of a scope in the order the details view shows them.
    function detailColumnOrderForScope(scope) {
        return detailColumnRuleOrder(detailColumnsForScope(scope));
    }

    // The order of the columns of a scope.
    function setDetailColumnOrderForScope(scope, keys) {
        if (!scope || scope === "all") {
            detailColumns = keys.slice();
            return;
        }
        var byType = {};
        for (var type in detailColumnsByType)
            byType[type] = detailColumnsByType[type];
        byType[scope] = keys.slice();
        detailColumnsByType = byType;
    }

    // The scopes whose columns the details view shows: the filters that
    // are on, or all the files.
    function detailColumnScopes() {
        return filters && filters.length > 0 ? filters.slice() : ["all"];
    }

    function detailColumnScopeOptions() {
        var options = [{ "value": "all", "label": I18n.t("sidebar.allFiles") }];
        for (var i = 0; i < categories.length; i++) {
            options.push({ "value": categories[i].id, "label": categoryLabel(categories[i]) });
        }
        return options;
    }

    // The columns the details view shows. The file types bring their own
    // saved columns, several types bring the union of their visible columns.
    function columnsForFilter() {
        var keys = [];
        if (filters && filters.length > 0) {
            for (var i = 0; i < filters.length; i++) {
                var list = detailColumnsForScope(filters[i]);
                for (var j = 0; j < list.length; j++) {
                    if (keys.indexOf(list[j]) === -1)
                        keys.push(list[j]);
                }
            }
        } else {
            keys = detailColumns;
        }
        keys = detailColumnRuleOrder(keys);
        var out = [];
        for (var k = 0; k < keys.length; k++) {
            var column = detailColumn(keys[k]);
            if (column)
                out.push(column);
        }
        return out;
    }

    function detailColumnVisible(key, scope) {
        return detailColumnsForScope(scope || "all").indexOf(key) !== -1;
    }

    function setDetailColumnVisible(key, visible) {
        var columns = detailColumns.slice();
        var index = columns.indexOf(key);
        if (visible && index === -1) {
            // Keep the catalogue order when a column is added again.
            columns.push(key);
            var ordered = [];
            for (var i = 0; i < detailColumnCatalog.length; i++) {
                var entry = detailColumnCatalog[i];
                if (columns.indexOf(entry.key) !== -1)
                    ordered.push(entry.key);
            }
            columns = ordered;
        } else if (!visible && index !== -1) {
            columns.splice(index, 1);
        }
        detailColumns = columns;
    }

    function moveDetailColumn(key, delta) {
        var columns = detailColumns.slice();
        var index = columns.indexOf(key);
        if (index === -1)
            return;
        var target = index + delta;
        if (target < 0 || target >= columns.length)
            return;
        columns.splice(index, 1);
        columns.splice(target, 0, key);
        detailColumns = columns;
    }

    // Moving a column of a file type keeps the order of the columns.
    function moveDetailColumnForScope(scope, key, delta) {
        if (!scope || scope === "all") {
            moveDetailColumn(key, delta);
            return;
        }
        var columns = detailColumnsForScope(scope);
        var index = columns.indexOf(key);
        if (index === -1)
            return;
        var target = index + delta;
        if (target < 0 || target >= columns.length)
            return;
        columns.splice(index, 1);
        columns.splice(target, 0, key);
        var byType = {};
        for (var type in detailColumnsByType)
            byType[type] = detailColumnsByType[type];
        byType[scope] = columns;
        detailColumnsByType = byType;
    }

    // Date periods ----------------------------------------------------------
    function dateScopeOptions() {
        var options = [{ "value": "all", "label": I18n.t("sidebar.allFiles") }];
        for (var i = 0; i < categories.length; i++) {
            options.push({ "value": categories[i].id, "label": categoryLabel(categories[i]) });
        }
        return options;
    }

    function dateScopesForView() {
        return filters && filters.length > 0 ? filters.slice() : ["all"];
    }

    function periodScopeForSelection() {
        return filters && filters.length === 1 ? filters[0] : "all";
    }

    function dateScopeLabel(scope) {
        if (scope === "all")
            return I18n.t("sidebar.allFiles");
        for (var i = 0; i < categories.length; i++) {
            if (categories[i].id === scope)
                return categoryLabel(categories[i]);
        }
        return scope;
    }

    function dateFiltersFor(scope) {
        var list = dateFiltersByType[scope];
        return list ? list : [];
    }

    function activeDateFilterFor(scope) {
        return activeDateFilters[scope] ? activeDateFilters[scope] : "";
    }

    function dateFilterById(id, scope) {
        var list = dateFiltersFor(scope !== undefined ? scope : periodScopeForSelection());
        for (var i = 0; i < list.length; i++) {
            if (list[i].id === id)
                return list[i];
        }
        return null;
    }

    function hasDateFilterForView() {
        var scopes = dateScopesForView();
        for (var i = 0; i < scopes.length; i++) {
            if (activeDateFilterFor(scopes[i]).length > 0)
                return true;
        }
        return false;
    }

    function dateFilterStatus() {
        var scopes = dateScopesForView();
        var parts = [];
        for (var i = 0; i < scopes.length; i++) {
            var scope = scopes[i];
            var id = activeDateFilterFor(scope);
            var period = dateFilterById(id, scope);
            if (period)
                parts.push((scopes.length > 1 ? dateScopeLabel(scopes[i]) + ": " : "")
                    + period.name + (periodSummary(period).length > 0 ? " · " + periodSummary(period) : ""));
        }
        return parts.join(" | ");
    }

    // A short description of a period, used in the sidebar and the status
    // bar.
    function periodSummary(period) {
        if (!period)
            return "";
        var parts = [];
        if (period.created && period.created.enabled)
            parts.push(I18n.t("periods.byCreated") + ": " + periodSideLabel(period.created));
        if (period.modified && period.modified.enabled)
            parts.push(I18n.t("periods.byModified") + ": " + periodSideLabel(period.modified));
        return parts.join(" · ");
    }

    // The label of one side of a period, the preset or the custom range.
    function periodSideLabel(side) {
        if (!side)
            return "";
        if (side.preset && side.preset !== "custom")
            return datePresetLabel(side.preset, side.hours);
        var range = side.range ? side.range : "between";
        var from = side.from ? formatDate(side.from) : "";
        var to = side.to ? formatDate(side.to) : "";
        if (range === "after")
            return from.length > 0 ? I18n.t("periods.rangeAfter") + " "
                + formatDateTime(side.from, side.fromHasTime) : dateRangeLabel(range);
        if (range === "before")
            return to.length > 0 ? I18n.t("periods.rangeBefore") + " "
                + formatDateTime(side.to, side.toHasTime) : dateRangeLabel(range);
        if (from.length > 0 && to.length > 0)
            return formatDateTime(side.from, side.fromHasTime) + " → "
                + formatDateTime(side.to, side.toHasTime);
        if (from.length > 0)
            return formatDateTime(side.from, side.fromHasTime) + " →";
        if (to.length > 0)
            return "→ " + formatDateTime(side.to, side.toHasTime);
        return I18n.t("periods.presetCustom");
    }

    // The presets a period can use.
    readonly property var datePresetKeys: [
        "hour1", "hour3", "hour12", "hour24", "lastHours",
        "today", "thisWeek", "yesterday", "last7", "last30", "last90",
        "thisMonth", "lastMonth", "thisYear", "lastYear", "custom"
    ]

    function datePresetLabel(value, hours) {
        switch (value) {
        case "hour1":
            return I18n.t("periods.presetHour1");
        case "hour3":
            return I18n.t("periods.presetHour3");
        case "hour12":
            return I18n.t("periods.presetHour12");
        case "hour24":
            return I18n.t("periods.presetHour24");
        case "lastHours":
            return I18n.t("periods.presetLastHours", hours ? hours : "N");
        case "today":
            return I18n.t("periods.presetToday");
        case "thisWeek":
            return I18n.t("periods.presetThisWeek");
        case "yesterday":
            return I18n.t("periods.presetYesterday");
        case "last7":
            return I18n.t("periods.presetLast7");
        case "last30":
            return I18n.t("periods.presetLast30");
        case "last90":
            return I18n.t("periods.presetLast90");
        case "thisMonth":
            return I18n.t("periods.presetThisMonth");
        case "lastMonth":
            return I18n.t("periods.presetLastMonth");
        case "thisYear":
            return I18n.t("periods.presetThisYear");
        case "lastYear":
            return I18n.t("periods.presetLastYear");
        case "custom":
            return I18n.t("periods.presetCustom");
        }
        return value;
    }

    // The ways a custom range can be read.
    readonly property var dateRangeKeys: ["between", "after", "before"]

    function dateRangeLabel(value) {
        switch (value) {
        case "after":
            return I18n.t("periods.rangeAfter");
        case "before":
            return I18n.t("periods.rangeBefore");
        }
        return I18n.t("periods.rangeBetween");
    }

    // The presets as options for a dropdown.
    function datePresetOptions(includeCustom) {
        if (includeCustom === undefined)
            includeCustom = true;
        var out = [];
        for (var i = 0; i < datePresetKeys.length; i++) {
            if (!includeCustom && datePresetKeys[i] === "custom")
                continue;
            out.push({
                "value": datePresetKeys[i],
                "label": datePresetLabel(datePresetKeys[i])
            });
        }
        return out;
    }

    // The first second of a day.
    function dayStart(date) {
        var start = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 0, 0, 0, 0);
        return Math.floor(start.getTime() / 1000);
    }

    // The last second of a day.
    function dayEnd(date) {
        var next = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1, 0, 0, 0, 0);
        return Math.floor(next.getTime() / 1000) - 1;
    }

    // The bounds of one side of a period in unix seconds. A preset counts
    // from today, a custom range uses the dates the user typed in. A bound
    // of 0 leaves that end of the range open.
    function periodRange(side) {
        if (!side)
            return { "from": 0, "to": 0 };
        var preset = side.preset ? side.preset : "custom";
        if (preset === "custom") {
            var from = side.from ? side.from : 0;
            var to = side.to ? side.to : 0;
            var range = side.range ? side.range : "between";
            if (range === "after")
                to = 0;
            else if (range === "before")
                from = 0;
            return {
                "from": from,
                "to": to ? (side.toHasTime === true ? to : dayEnd(new Date(Number(to) * 1000))) : 0
            };
        }
        var now = new Date();
        var stamp = Math.floor(now.getTime() / 1000);
        var year = now.getFullYear();
        var month = now.getMonth();
        var day = now.getDate();
        var start = 0;
        var end = dayEnd(now);
        switch (preset) {
        case "hour1":
            return { "from": stamp - 3600, "to": stamp };
        case "hour3":
            return { "from": stamp - 3 * 3600, "to": stamp };
        case "hour12":
            return { "from": stamp - 12 * 3600, "to": stamp };
        case "hour24":
            return { "from": stamp - 24 * 3600, "to": stamp };
        case "lastHours": {
            var hours = Math.max(1, Math.floor(Number(side.hours) || 1));
            return { "from": stamp - hours * 3600, "to": stamp };
        }
        case "today":
            start = dayStart(now);
            break;
        case "thisWeek": {
            var weekStart = new Date(year, month, day);
            var weekday = weekStart.getDay();
            weekStart.setDate(weekStart.getDate() - ((weekday + 6) % 7));
            start = dayStart(weekStart);
            break;
        }
        case "yesterday": {
            var yesterday = new Date(year, month, day - 1);
            start = dayStart(yesterday);
            end = dayEnd(yesterday);
            break;
        }
        case "last7":
            start = dayStart(new Date(year, month, day - 6));
            break;
        case "last30":
            start = dayStart(new Date(year, month, day - 29));
            break;
        case "last90":
            start = dayStart(new Date(year, month, day - 89));
            break;
        case "thisMonth":
            start = dayStart(new Date(year, month, 1));
            break;
        case "lastMonth":
            start = dayStart(new Date(year, month - 1, 1));
            end = dayEnd(new Date(year, month, 0));
            break;
        case "thisYear":
            start = dayStart(new Date(year, 0, 1));
            break;
        case "lastYear":
            start = dayStart(new Date(year - 1, 0, 1));
            end = dayEnd(new Date(year, 0, 0));
            break;
        }
        return { "from": start, "to": end };
    }

    function setActiveDateFilter(scope, id) {
        var active = {};
        for (var key in activeDateFilters)
            active[key] = activeDateFilters[key];
        active[scope] = id;
        activeDateFilters = active;
    }

    function customDateFilterFor(scope) {
        return customDateFilters[scope] || null;
    }

    function setCustomDateFilter(scope, period) {
        var filters = {};
        for (var key in customDateFilters)
            filters[key] = customDateFilters[key];
        if (period)
            filters[scope] = period;
        else
            delete filters[scope];
        customDateFilters = filters;
    }

    function clearCustomDateFiltersForView() {
        var scopes = dateScopesForView();
        var filters = {};
        for (var key in customDateFilters)
            filters[key] = customDateFilters[key];
        for (var i = 0; i < scopes.length; i++)
            delete filters[scopes[i]];
        customDateFilters = filters;
    }

    function customDateFilterStatus() {
        var scopes = dateScopesForView();
        var parts = [];
        for (var i = 0; i < scopes.length; i++) {
            var filter = customDateFilterFor(scopes[i]);
            if (filter)
                parts.push((scopes.length > 1 ? dateScopeLabel(scopes[i]) + ": " : "")
                    + periodSummary(filter));
        }
        return parts.join(" | ");
    }

    function clearCustomDateFilter(scope) {
        setCustomDateFilter(scope, null);
    }

    function setDateFilters(scope, list) {
        var byType = {};
        for (var key in dateFiltersByType)
            byType[key] = dateFiltersByType[key];
        byType[scope] = list;
        dateFiltersByType = byType;
        var active = activeDateFilterFor(scope);
        if (active.length > 0 && dateFilterById(active, scope) === null)
            setActiveDateFilter(scope, "");
    }

    function addDateFilter(scope, period) {
        var list = dateFiltersFor(scope).slice();
        list.push(period);
        setDateFilters(scope, list);
    }

    function removeDateFilter(scope, id) {
        var list = [];
        var current = dateFiltersFor(scope);
        for (var i = 0; i < current.length; i++) {
            if (current[i].id !== id)
                list.push(current[i]);
        }
        setDateFilters(scope, list);
        if (activeDateFilterFor(scope) === id)
            setActiveDateFilter(scope, "");
    }

    function updateDateFilter(scope, id, values) {
        var list = [];
        var current = dateFiltersFor(scope);
        for (var i = 0; i < current.length; i++) {
            if (current[i].id === id) {
                var updated = {};
                for (var k in current[i])
                    updated[k] = current[i][k];
                for (var v in values)
                    updated[v] = values[v];
                list.push(updated);
            } else {
                list.push(current[i]);
            }
        }
        setDateFilters(scope, list);
    }

    // Older versions kept one range for the whole period. They are turned
    // into a period with a created and a modified side.
    function migrateDateFiltersByType() {
        var migrated = {};
        for (var scope in dateFiltersByType) {
            var source = dateFiltersByType[scope] || [];
            var list = [];
            for (var i = 0; i < source.length; i++) {
                var p = source[i];
                if (!p)
                    continue;
                if (p.created || p.modified) {
                    list.push(p);
                    continue;
                }
                var from = p.from ? p.from : 0;
                var to = p.to ? p.to : 0;
                var range = "between";
                if (from > 0 && to === 0)
                    range = "after";
                else if (from === 0 && to > 0)
                    range = "before";
                var created = { "enabled": false, "preset": "custom", "range": range, "from": 0, "to": 0 };
                var modified = { "enabled": false, "preset": "custom", "range": range, "from": 0, "to": 0 };
                if (p.mode === "created" || p.mode === "both") {
                    created.enabled = true;
                    created.from = from;
                    created.to = to;
                }
                if (p.mode === "modified" || p.mode === "both") {
                    modified.enabled = true;
                    modified.from = from;
                    modified.to = to;
                }
                list.push({
                    "id": p.id,
                    "name": p.name,
                    "created": created,
                    "modified": modified
                });
            }
            migrated[scope] = list;
        }
        if (!migrated.all)
            migrated.all = [];
        dateFiltersByType = migrated;
    }

    // Unix seconds of YYYY-MM-DD or YYYY-MM-DD HH:mm input.
    function parseDate(text) {
        if (!text)
            return 0;
        var match = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{2}))?$/.exec(String(text).trim());
        if (!match)
            return 0;
        var hour = match[4] ? Number(match[4]) : 0;
        var minute = match[5] ? Number(match[5]) : 0;
        if (hour > 23 || minute > 59)
            return 0;
        var date = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]), hour, minute, 0, 0);
        if (isNaN(date.getTime()) || date.getFullYear() !== Number(match[1])
                || date.getMonth() !== Number(match[2]) - 1 || date.getDate() !== Number(match[3]))
            return 0;
        return Math.floor(date.getTime() / 1000);
    }

    function dateHasTime(text) {
        return /[ T]\d{1,2}:\d{2}/.test(String(text || "").trim());
    }

    function formatDateTime(epoch, includeTime) {
        if (!epoch)
            return "";
        var date = new Date(Number(epoch) * 1000);
        var value = formatDate(epoch);
        if (!includeTime)
            return value;
        var hour = date.getHours();
        var minute = date.getMinutes();
        return value + " " + (hour < 10 ? "0" + hour : hour)
            + ":" + (minute < 10 ? "0" + minute : minute);
    }

    function formatDate(epoch) {
        if (!epoch)
            return "";
        var date = new Date(Number(epoch) * 1000);
        var month = date.getMonth() + 1;
        var day = date.getDate();
        return date.getFullYear() + "-" + (month < 10 ? "0" + month : month)
            + "-" + (day < 10 ? "0" + day : day);
    }

    function toolbarItem(id) {
        for (var i = 0; i < toolbarCatalog.length; i++) {
            if (toolbarCatalog[i].id === id)
                return toolbarCatalog[i];
        }
        return null;
    }

    // Label of a toolbar button, translated when it is a built in one.
    function toolbarLabel(id) {
        var item = toolbarItem(id);
        if (!item)
            return "";
        if (item.key)
            return I18n.t(item.key);
        return item.label;
    }

    // Catalogue entries that are not currently part of the strip.
    function toolbarHiddenItems() {
        var shown = toolbarItems();
        var out = [];
        for (var i = 0; i < toolbarCatalog.length; i++) {
            if (shown.indexOf(toolbarCatalog[i].id) === -1)
                out.push(toolbarCatalog[i]);
        }
        return out;
    }

    function moveToolbarItem(from, to) {
        var order = toolbarOrder.slice();
        if (from < 0 || from >= order.length)
            return;
        var item = order.splice(from, 1)[0];
        var target = Math.max(0, Math.min(order.length, to));
        order.splice(target, 0, item);
        toolbarOrder = order;
    }

    function resetToolbar() {
        toolbarOrder = [
            "back", "forward", "up", "home", "refresh",
            "newfolder", "viewlist", "viewdetails", "viewgrid", "viewcompact", "sort",
            "imagePreview", "showThumbnails", "showDevices", "scrollDirection",
            "showExtensions", "showHidden", "hiddenFirst", "foldersFirst", "statusBar",
            "keyboardShortcuts", "settings"
        ];
        toolbarHidden = [];
    }

    // ------------------------------------------------------- file categories
    // The category an entry belongs to, or null when no category claims its
    // extension explicitly.
    function categoryOf(entry) {
        if (!entry || entry.dir)
            return null;
        var ext = entry.ext ? entry.ext.toLowerCase() : "";
        for (var i = 0; i < categories.length; i++) {
            var c = categories[i];
            if (c.fallback === true)
                continue;
            if (ext.length > 0 && c.extensions && c.extensions.indexOf(ext) !== -1)
                return c;
        }
        for (var j = 0; j < categories.length; j++) {
            if (categories[j].fallback === true)
                return categories[j];
        }
        return null;
    }

    // Does an entry belong to one of the file types that are shown?
    function matchesFilter(entry, filters) {
        if (!entry)
            return false;
        if (!filters || filters.length === 0)
            return true;
        // File type filters apply to files only. Hiding every folder when a
        // file type is selected makes the folder view unusable.
        if (entry.dir)
            return true;
        var match = categoryOf(entry);
        if (match)
            return filters.indexOf(match.id) !== -1;
        for (var i = 0; i < categories.length; i++) {
            if (categories[i].fallback === true)
                return filters.indexOf(categories[i].id) !== -1;
        }
        return false;
    }

    // Turn a file type on or off in the filter.
    function toggleFilter(id) {
        var list = filters ? filters.slice() : [];
        var index = list.indexOf(id);
        if (index === -1)
            list.push(id);
        else
            list.splice(index, 1);
        filters = list;
    }

    // Show only the given file types.
    function setFilters(list) {
        filters = list ? list.slice() : [];
    }

    // Show every file, the file types are all off.
    function clearFilters() {
        filters = [];
    }

    // Is a file type shown?
    function filterActive(id) {
        return filters && filters.indexOf(id) !== -1;
    }

    function categoryIndex(id) {
        for (var i = 0; i < categories.length; i++) {
            if (categories[i].id === id)
                return i;
        }
        return -1;
    }

    // Label of the file types that are shown.
    function filterLabel() {
        if (!filters || filters.length === 0)
            return I18n.t("sidebar.allFiles");
        var out = [];
        for (var i = 0; i < filters.length; i++) {
            for (var j = 0; j < categories.length; j++) {
                if (categories[j].id === filters[i]) {
                    out.push(categoryLabel(categories[j]));
                    break;
                }
            }
        }
        if (out.length === 0)
            return I18n.t("sidebar.allFiles");
        return out.join(", ");
    }

    // Built in categories follow the interface language, categories the user
    // created keep their own name. A built in category that the user gave a
    // name of their own keeps it as well.
    function categoryLabel(category) {
        if (!category)
            return "";
        var label = category.label ? String(category.label) : "";
        if (label.length > 0 && label !== defaultLabelFor(category.id))
            return label;
        var translated = I18n.t("type." + category.id);
        if (translated !== "type." + category.id)
            return translated;
        return label.length > 0 ? label : category.id;
    }

    // The name a built in category has in English.
    function defaultLabelFor(id) {
        for (var i = 0; i < defaultCategories.length; i++) {
            if (defaultCategories[i].id === id)
                return defaultCategories[i].label;
        }
        return "";
    }

    // Is the category one of the built in ones? A built in category is only
    // a name for a kind of file, the file itself can have a mark of its
    // own, the language it is written in. A category the user made keeps
    // the mark the user gave it.
    function isDefaultCategory(category) {
        if (!category || !category.id)
            return false;
        for (var i = 0; i < defaultCategories.length; i++) {
            if (defaultCategories[i].id === category.id)
                return true;
        }
        return false;
    }

    // Filters of older versions used the built in category ids.
    function migrateFilter() {
        var legacy = {
            "image": "photos",
            "video": "videos",
            "audio": "audio",
            "document": "documents",
            "archive": "archives",
            "code": "code",
            "other": "other"
        };
        var list = [];
        for (var i = 0; i < filters.length; i++) {
            var id = legacy[filters[i]] !== undefined ? legacy[filters[i]] : filters[i];
            if (id === "all")
                continue;
            if (categoryIndex(id) === -1)
                continue;
            if (list.indexOf(id) === -1)
                list.push(id);
        }
        filters = list;
    }

    // Normalise a list of extensions: lower case, without dots, no blanks.
    function parseExtensions(text) {
        var out = [];
        var parts = String(text).split(",");
        for (var i = 0; i < parts.length; i++) {
            var ext = parts[i].trim().toLowerCase();
            while (ext.startsWith("."))
                ext = ext.substring(1);
            if (ext.length === 0 || out.indexOf(ext) !== -1)
                continue;
            out.push(ext);
        }
        return out;
    }

    function formatExtensions(list) {
        return list ? list.join(", ") : "";
    }

    // Replace the category list and make sure the file types that are shown
    // still exist.
    function setCategories(list) {
        categories = list;
        var kept = [];
        for (var i = 0; i < filters.length; i++) {
            if (categoryIndex(filters[i]) !== -1 && kept.indexOf(filters[i]) === -1)
                kept.push(filters[i]);
        }
        filters = kept;
    }
}
