import QtQuick

pragma Singleton

// The theme of the desktop: the colour scheme, the accent colour and the
// icon theme. The helper reads the configuration files of the desktop and
// looks the icons up, the platform knows the colour scheme as well and is
// asked first.
QtObject {
    id: system

    // What the helper found.
    property string detectedScheme: ""
    property string detectedAccent: ""
    property string detectedIconTheme: ""

    // The icons of the icon theme of the desktop, the name of the icon is
    // the key, the path of the file the value.
    property var iconPaths: ({})

    property bool loaded: false

    // Bumped whenever the icon paths of the desktop theme are (re)loaded, so
    // that QML bindings calling Icons.file() or Icons.type() re-evaluate.
    property int iconRevision: 0

    // The colour scheme of the desktop, "dark" or "light". The platform
    // knows it when the portal of the desktop answers, the helper reads
    // the configuration files of the desktop otherwise.
    readonly property string colorScheme: {
        try {
            var scheme = Qt.styleHints.colorScheme;
            if (scheme === Qt.ColorScheme.Dark)
                return "dark";
            if (scheme === Qt.ColorScheme.Light)
                return "light";
        } catch (e) {
        }
        return detectedScheme;
    }

    // The accent colour of the desktop as "#rrggbb", empty when the desktop
    // does not name one.
    readonly property string accent: detectedAccent

    // The name of the icon theme of the desktop.
    readonly property string iconTheme: detectedIconTheme

    // The icon themes that are installed on the system.
    property var iconThemes: []

    // The theme that was chosen: "batik" for the marks of batik, "system"
    // for the theme of the desktop, otherwise the name of an installed
    // theme.
    readonly property string requestedTheme: String(Config.iconTheme)

    // The theme whose icons are looked up, empty when the marks of batik
    // are used.
    readonly property string lookupTheme: {
        if (requestedTheme === "batik" || requestedTheme.length === 0)
            return "";
        if (requestedTheme === "system")
            return detectedIconTheme;
        return requestedTheme;
    }

    // Are the icons of the system used?
    readonly property bool iconsEnabled: requestedTheme !== "batik"
        && requestedTheme.length > 0

    // Was the theme chosen by name? A theme that is chosen is used as it is:
    // the dark look of a theme is a theme of its own, and a user who picks
    // "breeze" wants the icons of breeze and not the ones of the dark look
    // of it. The theme of the desktop follows the colour scheme instead.
    readonly property bool exactTheme: requestedTheme !== "batik"
        && requestedTheme !== "system"
        && requestedTheme.length > 0

    onIconsEnabledChanged: {
        if (iconsEnabled)
            Qt.callLater(loadIcons);
    }

    // Another theme was chosen: its icons are looked up again. The lookup
    // waits for the event loop, so that the theme that was chosen is the
    // one that is read: inside the handler the other properties that are
    // built on it can still hold the old theme.
    onRequestedThemeChanged: {
        Qt.callLater(loadIcons);
        loadApplicationIcons();
    }

    // The icons of the desktop follow the colour scheme of the interface.
    property bool appDark: Theme.dark

    onAppDarkChanged: {
        if (iconsEnabled)
            loadIcons();
    }

    // The desktop is asked again now and then, the colour scheme of a
    // desktop can change while batik is running.
    property Timer pollTimer: Timer {
        interval: 5000
        repeat: true
        running: system.watched
        onTriggered: system.refresh()
    }

    readonly property bool watched: Config.theme === "system"
        || Config.accentName === "system"
        || Config.iconTheme !== "batik"

    function start() {
        refresh();
        loadThemes();
        loadApplications();
    }

    // Ask the helper for the icon themes that are installed.
    function loadThemes() {
        Helper.execIcons(["icon-themes"], function (res) {
            if (!res || !res.ok)
                return;
            iconThemes = res.themes || [];
        });
    }

    // Ask the desktop for its theme.
    function refresh() {
        Helper.exec(["system"], function (res) {
            if (!res || !res.ok)
                return;
            detectedScheme = res.colorScheme || "";
            detectedAccent = res.accent || "";
            var theme = res.iconTheme || "";
            if (theme !== detectedIconTheme) {
                detectedIconTheme = theme;
                loadIcons();
            }
        }, true);
    }

    // Look up the icons of the icon theme of the desktop. The icons of a
    // theme are drawn for one colour scheme, the scheme of the interface
    // decides which of the two themes of the desktop is used.
    function loadIcons() {
        var theme = lookupTheme;
        if (theme.length === 0)
            return;
        var names = iconNames();
        if (names.length === 0)
            return;
        var args = ["icons", Theme.dark ? "dark" : "light", "--theme=" + theme];
        if (exactTheme)
            args.push("--exact");
        Helper.execIcons(args.concat(names), function (res) {
            if (!res || !res.ok)
                return;
            // Another theme was chosen while the icons were looked up, the
            // answer of the older one is of no use.
            if (theme !== lookupTheme)
                return;
            iconPaths = res.icons || {};
            iconRevision++;
            if (iconsEnabled)
                Config.iconReloadCount++;
        });
    }

    // The path of the first icon of the candidates that the icon theme of
    // the desktop has, empty when it has none of them.
    function pathFor(candidates) {
        if (!candidates || candidates.length === 0)
            return "";
        for (var i = 0; i < candidates.length; i++) {
            // The map of the icons is a plain object, a name that is a word
            // of javascript would give a function instead of a path.
            if (!Object.prototype.hasOwnProperty.call(iconPaths, candidates[i]))
                continue;
            var path = iconPaths[candidates[i]];
            if (path && path.length > 0)
                return path;
        }
        return "";
    }

    // The names of the icons of the interface, the name of the freedesktop
    // icon theme specification is used.
    readonly property var uiNames: ({
        "back": ["go-previous", "go-left", "view-left"],
        "forward": ["go-next", "go-right", "view-right"],
        "up": ["go-up", "go-top", "view-top"],
        "home": ["go-home", "user-home", "system-home"],
        "refresh": ["view-refresh", "reload", "view-refresh"],
        "foldernew": ["folder-new", "document-new"],
        "details": ["view-list-details", "view-list", "format-justify-fill"],
        "sort": ["view-sort-ascending", "view-sort", "sort-name"],
        "filter": ["view-filter", "view-hidden", "edit-find"],
        "search": ["edit-find", "system-search", "view-search"],
        "sidebar": ["sidebar-collapse", "sidebar-expand", "view-list"],
        "settings": ["configure", "preferences-system", "preferences-other"],
        "tree": ["view-list-tree", "view-tree", "view-sidetree"],
        "list": ["view-list-text", "view-list-details", "view-list"],
        "grid": ["view-grid", "grid-rectangular", "view-multi-column"],
        "compact": ["view-list-text", "view-list-details", "view-list"],
        "check": ["object-select", "dialog-ok", "checkmark"],
        "close": ["window-close", "dialog-cancel", "close"],
        "minus": ["window-minimize", "list-remove", "remove"],
        "plus": ["list-add", "add", "list-add"],
        "pencil": ["edit-pencil", "document-edit", "edit-entry"],
        "copy": ["edit-copy", "edit-copy-path", "document-duplicate"],
        "cut": ["edit-cut", "edit-cut-symbolic", "edit-cut"],
        "paste": ["edit-paste", "edit-paste-symbolic", "edit-paste"],
        "move": ["edit-move", "document-swap", "go-next"],
        "trash": ["user-trash", "trash", "edit-delete"],
        "download": ["folder-download", "edit-download", "go-down"],
        "upload": ["folder-publish", "go-up", "send"],
        "external": ["document-open", "system-run", "go-jump"],
        "fileplus": ["document-new", "folder-new", "list-add"],
        "file": ["text-x-generic", "text-plain", "file"],
        "image": ["image-x-generic", "image", "multimedia-photo-viewer"],
        "drive": ["drive-harddisk", "drive-removable-media", "harddrive"],
        "monitor": ["video-display", "preferences-desktop-display", "computer"],
        "lock": ["system-lock-screen", "dialog-password", "changes-prevent"],
        "warning": ["dialog-warning", "emblem-warning", "dialog-information"],
        "info": ["dialog-information", "help-about", "dialog-warning"],
        "clock": ["preferences-system-time", "clock", "chronometer"],
        "dots": ["view-more", "application-menu", "view-more-symbolic"],
        "star": ["rating", "starred", "bookmark-new"],
        "tag": ["tag", "edit-tags", "label"],
        "sun": ["weather-clear", "sun", "preferences-desktop"],
        "moon": ["weather-clear-night", "moon", "preferences-desktop"],
        "chevdown": ["pan-down-symbolic", "go-down", "arrow-down"],
        "chevright": ["pan-end-symbolic", "go-next", "arrow-right"],
        "down": ["go-down", "arrow-down", "pan-down-symbolic"],
        "window": ["window-maximize", "view-fullscreen", "preferences-desktop-display"],
        "play": ["media-playback-start", "media-playback-start-symbolic"],
        "pause": ["media-playback-pause", "media-playback-pause-symbolic"],
        "volume": ["audio-volume-high", "audio-volume-medium"],
        "muted": ["audio-volume-muted", "audio-volume-muted-symbolic"],
        "thumbnails": ["view-preview", "view-grid", "image-x-generic"],
        "exclamation": ["dialog-warning", "emblem-important", "dialog-information"],
        "compress": ["archive-insert", "package-x-generic", "document-save"],
        "extract": ["archive-extract", "package-x-generic", "folder-download"],
        "openwith": ["application-x-executable", "system-run", "document-open"],
        "format": ["format-indent-more", "format-justify-fill", "text-x-generic"],
        "save": ["document-save", "document-save-as", "document-new"],
        "undo": ["edit-undo", "edit-undo-symbolic", "go-previous"],
        "redo": ["edit-redo", "edit-redo-symbolic", "go-next"],
        "rotate": ["object-rotate-right", "object-rotate-left", "view-refresh"],
        "rotateleft": ["object-rotate-left", "object-rotate-right", "view-refresh"],
        "fliph": ["object-flip-horizontal", "flip-horizontal", "transform-flip-h"],
        "flipv": ["object-flip-vertical", "flip-vertical", "transform-flip-v"],
        "crop": ["transform-crop", "crop", "edit-crop"],
        "fitsize": ["zoom-fit-best-fit", "zoom-fit", "object-fit"],
        "hdr": ["video-display", "preferences-desktop-display", "display-brightness"],
        "fullscreen": ["view-fullscreen", "fullscreen", "window-fullscreen"]
    })

    // The names of the icons of the file types.
    readonly property var typeNames: ({
        "folder": ["folder", "inode-directory"],
        "folderopen": ["folder-open", "inode-directory"],
        "link": ["emblem-symbolic-link", "emblem-link", "text-x-generic"],
        "image": ["image-x-generic", "image", "multimedia-photo-viewer"],
        "video": ["video-x-generic", "video", "multimedia-video-player"],
        "audio": ["audio-x-generic", "audio", "multimedia-audio-player"],
        "document": ["text-x-generic", "text-plain", "document-text"],
        "pdf": ["application-pdf", "x-office-pdf", "text-x-generic"],
        "spreadsheet": ["application-vnd.oasis.opendocument.spreadsheet", "office-calc",
            "x-office-calc", "text-x-generic"],
        "presentation": ["application-vnd.oasis.opendocument.presentation", "office-impress",
            "x-office-impress", "text-x-generic"],
        "archive": ["package-x-generic", "application-x-archive", "folder-archive",
            "text-x-generic"],
        "code": ["text-x-generic", "text-x-source", "application-x-executable"],
        "config": ["preferences-system", "system-settings", "configure", "text-x-generic"],
        "font": ["font-x-generic", "application-x-font-ttf", "text-x-generic"],
        "app": ["application-x-executable", "system-run", "application-x-executable"],
        "disk": ["drive-optical", "drive-harddisk", "drive-removable-media"],
        "network": ["folder-remote", "network-server", "network-workgroup"],
        "usb": ["drive-removable-media-usb", "drive-removable-media", "media-removable"],
        "nvme": ["drive-harddisk-nvme", "drive-harddisk-ssd", "drive-harddisk"],
        "ssd": ["drive-harddisk-ssd", "drive-harddisk-solidstate", "drive-harddisk"],
        "hdd": ["drive-harddisk", "drive-harddisk-scsi"],
        "sata": ["drive-harddisk-sata", "drive-harddisk"],
        "hidden": ["dialog-warning", "view-hidden", "dialog-information"],
        "file": ["text-x-generic", "text-plain", "file"]
    })

    // The applications of the desktop, loaded for the "open with" chooser.
    property var applications: []
    // The kind of file of the last application list, "application/pdf" and
    // the like. It is empty when the file has no known kind.
    property string applicationMime: ""
    // The application that opens this kind of file by default, its id is the
    // name of the file of the desktop entry, "chromium.desktop".
    property string defaultApplication: ""

    function archiveViewer() {
        return {
            "id": Archive.viewerId,
            "name": I18n.t("openWith.archiveViewer"),
            "exec": "",
            "icon": "archive",
            "iconPath": Icons.type("archive"),
            "match": true,
            "internal": true
        };
    }

    // The answer that is wanted now. A slow answer for a file that was
    // opened before does not overwrite the choice of the file in hand.
    property int appsRequestToken: 0
    property int iconRequestToken: 0

    function loadApplications(path) {
        var wanted = ++appsRequestToken;
        Helper.exec(path ? ["apps", path] : ["apps"], function (res) {
            if (wanted !== appsRequestToken)
                return;
            var archivePath = !!path && Archive.canOpenPath(path);
            if (!res || !res.ok) {
                applicationMime = "";
                defaultApplication = archivePath ? Archive.viewerId : "";
                applications = archivePath ? [archiveViewer()] : [];
                return;
            }
            // The kind of the file and the application that opens it are set
            // before the list, so that the list already knows them. Otherwise
            // the list would still carry the default of the file of before.
            applicationMime = res.mime || "";
            var list = res.apps || [];
            var chosen = res.default || "";
            if (archivePath) {
                // The viewer of batik stands at the top of the list of the
                // archives. It is a choice of batik, not a desktop entry.
                var withoutViewer = [];
                for (var i = 0; i < list.length; i++) {
                    if (list[i] && list[i].id !== Archive.viewerId)
                        withoutViewer.push(list[i]);
                }
                list = [archiveViewer()].concat(withoutViewer);
                if (Config.archiveDefaultApp === Archive.viewerId || !chosen)
                    chosen = Archive.viewerId;
            }
            defaultApplication = chosen;
            applications = list;
            loadApplicationIcons();
        });
    }

    // The icons of the applications are looked up in the icon theme of the
    // desktop, they are fetched once for the whole list.
    function loadApplicationIcons() {
        var wanted = appsRequestToken;
        var iconWanted = ++iconRequestToken;
        var names = [];
        for (var i = 0; i < applications.length; i++) {
            var icon = applications[i] ? applications[i].icon : "";
            if (!icon || icon.charAt(0) === "/" || names.indexOf(icon) !== -1)
                continue;
            names.push(icon);
        }
        if (names.length === 0) {
            applications = withIconPaths(applications, {});
            return;
        }
        var args = ["icons"];
        if (iconsEnabled && lookupTheme.length > 0) {
            args.push("--theme=" + lookupTheme);
            if (exactTheme)
                args.push("--exact");
        }
        Helper.execIcons(args.concat(names), function (res) {
            if (wanted !== appsRequestToken || iconWanted !== iconRequestToken)
                return;
            var map = {};
            if (res && res.ok && res.icons)
                map = res.icons;
            applications = withIconPaths(applications, map);
        });
    }

    // Give every application the path of its icon, the name of the icon is
    // kept for the entries that have no icon at all.
    function withIconPaths(list, map) {
        var result = [];
        for (var i = 0; i < list.length; i++) {
            var app = list[i];
            if (!app)
                continue;
            var path = app.iconPath && app.iconPath.length > 0 ? app.iconPath
                : (app.icon && app.icon.charAt(0) === "/" ? app.icon
                : (Object.prototype.hasOwnProperty.call(map, app.icon) ? map[app.icon] : ""));
            result.push({
                "id": app.id,
                "name": app.name,
                "exec": app.exec,
                "icon": app.icon,
                "iconPath": path,
                "match": app.match,
                "internal": app.internal === true
            });
        }
        return result;
    }

    // Every name of the freedesktop icon theme specification that is looked
    // up in the icon theme of the desktop.
    function iconNames() {
        var names = [];
        var tables = [uiNames, typeNames];
        for (var t = 0; t < tables.length; t++) {
            for (var key in tables[t]) {
                var list = tables[t][key];
                for (var i = 0; i < list.length; i++) {
                    if (names.indexOf(list[i]) === -1)
                        names.push(list[i]);
                }
            }
        }
        return names;
    }
}
