import QtQuick

pragma Singleton

// Icon lookup. Qt.resolvedUrl() is used so the returned path is absolute and
// therefore independent of the file that consumes it. When the icon theme of
// the desktop is used the icons of that theme are taken, the icons of batik
// are the fallback.
QtObject {
    id: icons

    // Mirror cross-singleton values as local properties so QML's binding
    // dependency tracking is reliable when reading them inside file()/type().
    property string _iconTheme: Config.iconTheme
    property int _iconReloadCount: Config.iconReloadCount

    function file(name) {
        var _ = _iconReloadCount;
        if (_iconTheme !== "batik" && _iconTheme.length > 0) {
            var path = System.pathFor(System.uiNames[name]);
            if (path.length > 0)
                return path;
        }
        return Qt.resolvedUrl("../icons/ui/" + name + ".svg");
    }

    // Does the icon theme of the system have a file type icon of its own?
    // A theme that has none falls back to the marks of batik, which are drawn
    // differently and may need another place than the icons of a theme.
    function usesSystemType(name) {
        var _ = _iconReloadCount;
        if (_iconTheme === "batik" || _iconTheme.length === 0)
            return false;
        return System.pathFor(System.typeNames[name]).length > 0;
    }

    // The white icons are drawn on the accent colour, they stay the ones of
    // batik.
    function white(name) {
        return Qt.resolvedUrl("../icons/uiw/" + name + ".svg");
    }

    function type(name) {
        var _ = _iconReloadCount;
        if (_iconTheme !== "batik" && _iconTheme.length > 0) {
            var path = System.pathFor(System.typeNames[name]);
            if (path.length > 0)
                return path;
        }
        return Qt.resolvedUrl("../icons/type/" + name + ".svg");
    }

    readonly property var byCategory: ({
        "folder": "folder",
        "image": "image",
        "video": "video",
        "audio": "audio",
        "pdf": "pdf",
        "document": "document",
        "ebook": "document",
        "spreadsheet": "spreadsheet",
        "presentation": "presentation",
        "archive": "archive",
        "code": "code",
        "config": "config",
        "font": "font",
        "app": "app",
        "disk": "disk",
        "hidden": "hidden",
        "file": "file"
    })

    function forEntry(entry) {
        if (!entry)
            return type("file");
        if (entry.dir)
            return type(entry.link ? "folderopen" : "folder");
        if (entry.link)
            return type("link");
        // A user defined category with matching extensions wins over the
        // built in classification.
        var category = Config.categoryOf(entry);
        if (category && category.icon)
            return type(category.icon);
        var mapped = byCategory[entry.cat];
        return type(mapped !== undefined ? mapped : "file");
    }


    // Image formats the Qt image plugins can decode for inline previews.
    readonly property var previewExtensions: [
        "jpg", "jpeg", "png", "gif", "bmp", "webp", "svg", "tif", "tiff", "ico", "avif"
    ]

    function previewable(entry) {
        if (!entry || entry.dir || entry.link)
            return false;
        return previewExtensions.indexOf(entry.ext) !== -1;
    }
}
