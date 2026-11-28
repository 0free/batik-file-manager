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

    // The marks of the languages of the program. The name of the mark is
    // the name of the file of the icon, the ending of the file is the key.
    readonly property var languageIcons: ({
        "js": "js", "mjs": "js", "cjs": "js", "jsx": "js",
        "ts": "ts", "tsx": "ts",
        "py": "py", "pyw": "py", "pyi": "py",
        "rb": "rb",
        "rs": "rs",
        "go": "go",
        "java": "java", "class": "java",
        "c": "c", "h": "c",
        "cpp": "cpp", "cc": "cpp", "cxx": "cpp", "hpp": "cpp", "hh": "cpp",
        "hxx": "cpp", "ipp": "cpp",
        "cs": "cs",
        "php": "php", "php3": "php", "php4": "php", "php5": "php",
        "phtml": "php",
        "pl": "pl", "pm": "pl",
        "lua": "lua",
        "kt": "kt", "kts": "kt",
        "swift": "swift",
        "scala": "scala", "sc": "scala",
        "dart": "dart",
        "hs": "hs", "lhs": "hs",
        "ex": "ex", "exs": "ex",
        "erl": "erl", "hrl": "erl", "escript": "erl",
        "clj": "clj", "cljs": "clj", "cljc": "clj",
        "vue": "vue",
        "svelte": "svelte",
        "sh": "sh", "bash": "sh", "zsh": "sh", "fish": "sh", "ksh": "sh",
        "ps1": "ps1", "psm1": "ps1", "psd1": "ps1",
        "bat": "bat", "cmd": "bat",
        "asm": "asm", "s": "asm",
        "m": "m", "mm": "m",
        "html": "html", "htm": "html", "xhtml": "html",
        "css": "css",
        "scss": "scss", "sass": "scss", "less": "scss",
        "json": "json", "jsonc": "json",
        "xml": "xml", "xsd": "xml", "xsl": "xml",
        "yaml": "yaml", "yml": "yaml",
        "toml": "toml",
        "ini": "ini", "cfg": "ini", "conf": "ini", "properties": "ini",
        "sql": "sql",
        "make": "make", "mk": "make",
        "cmake": "cmake",
        "gradle": "gradle",
        "env": "env",
        "proto": "proto", "pb": "proto",
        "tex": "tex", "sty": "tex", "cls": "tex",
        "diff": "diff", "patch": "diff",
        // The files that hold a program the machine can run.
        "exe": "exe", "dll": "dll", "msi": "msi", "so": "so",
        "appimage": "appimage", "app": "macapp",
        "bin": "bin", "run": "run", "dylib": "dylib",
        "o": "o", "a": "a", "lib": "lib",
        "elf": "elf", "wasm": "wasm", "pyc": "pyc", "ko": "ko",
        "com": "com", "sys": "sys",
        // The programs of a kind that has no name of its own keep the
        // pattern of ones and zeros.
        "pyd": "binary", "vb": "binary", "pif": "binary",
        "node": "binary", "gadget": "binary", "scpt": "binary",
        // The pictures: every kind of picture has a mark of its own.
        "jpg": "jpg", "jpeg": "jpg", "jpe": "jpg",
        "png": "png", "apng": "png",
        "gif": "gif",
        "bmp": "bmp", "dib": "bmp",
        "webp": "webp",
        "svg": "svg",
        "tif": "tif", "tiff": "tif",
        "avif": "avif",
        "heic": "heic", "heif": "heic",
        "ico": "ico",
        "jxl": "jxl",
        "psd": "psd",
        "xcf": "xcf",
        // The pictures that come straight out of a camera.
        "raw": "raw", "cr2": "cr2", "cr3": "cr3", "nef": "nef",
        "arw": "arw", "dng": "dng", "orf": "orf", "rw2": "rw2"
    })

    // The files that are named after the thing they are: a Makefile, a
    // Dockerfile, a Cargo.toml.
    readonly property var languageIconsByName: ({
        "makefile": "make", "gnumakefile": "make", "bsdmakefile": "make",
        "justfile": "make", "meson.build": "make",
        "dockerfile": "docker", "containerfile": "docker",
        "docker-compose.yml": "docker",
        "rakefile": "rb", "gemfile": "rb",
        "cargo.toml": "rs", "cargo.lock": "rs",
        "requirements.txt": "py", "pipfile": "py", "setup.py": "py",
        "tsconfig.json": "ts", "jsconfig.json": "js",
        "cmakelists.txt": "cmake"
    })

    // The mark of the language of a file, told by the ending of the file.
    function languageMark(ext) {
        var key = String(ext || "").toLowerCase();
        if (key.length === 0)
            return "";
        // The map is a plain object, a name that is a word of javascript
        // would give a function instead of the name of a mark.
        if (!Object.prototype.hasOwnProperty.call(languageIcons, key))
            return "";
        return languageIcons[key];
    }

    // The mark of the language of a file, told by the name of the file.
    function markForName(name) {
        var key = String(name || "").toLowerCase();
        if (key.length === 0)
            return "";
        if (!Object.prototype.hasOwnProperty.call(languageIconsByName, key))
            return "";
        return languageIconsByName[key];
    }

    function forEntry(entry) {
        if (!entry)
            return type("file");
        if (entry.dir)
            return type(entry.link ? "folderopen" : "folder");
        if (entry.link)
            return type("link");
        // A user defined category with matching extensions wins over the
        // built in classification. A built in category is only a name for a
        // kind of file, the language of the file has a mark of its own.
        var category = Config.categoryOf(entry);
        var builtIn = typeof Config.isDefaultCategory === "function"
            && Config.isDefaultCategory(category);
        if (category && category.icon && !builtIn)
            return type(category.icon);
        // The mark of the language of the file.
        var mark = markForName(entry.name);
        if (mark.length === 0)
            mark = languageMark(entry.ext);
        if (mark.length > 0)
            return type(mark);
        var mapped = "";
        if (Object.prototype.hasOwnProperty.call(byCategory, entry.cat))
            mapped = byCategory[entry.cat];
        return type(mapped.length > 0 ? mapped : "file");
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
