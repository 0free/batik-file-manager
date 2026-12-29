import QtQuick

pragma Singleton

// Visual language of batik. Config is the single source of truth for user
// preferences, Theme derives the palette and metrics from it.
QtObject {
    id: theme

    // The theme of the user, "dark", "light" or "system". With "system" the
    // colour scheme of the desktop is used.
    readonly property bool dark: Config.theme === "dark"
        || (Config.theme === "system" && System.colorScheme !== "light")

    // ------------------------------------------------------------- palette
    readonly property color bg: dark ? "#111419" : "#eef1f6"
    readonly property color bgAlt: dark ? "#161a21" : "#f7f9fc"
    readonly property color surface: dark ? "#1b2029" : "#ffffff"
    readonly property color surfaceAlt: dark ? "#232935" : "#f0f3f8"
    readonly property color surfaceHover: dark ? "#29303d" : "#e6ebf3"
    readonly property color border: dark ? "#2a313d" : "#d5dbe5"
    readonly property color borderSoft: dark ? "#222833" : "#e4e9f1"

    readonly property color text: dark ? "#e7edf5" : "#1c2128"
    readonly property color textDim: dark ? "#97a3b6" : "#57606c"
    readonly property color textFaint: dark ? "#6b7688" : "#8b949e"

    readonly property color selection: dark ? "#1e3a5f" : "#d8e8ff"
    readonly property color selectionText: dark ? "#f2f8ff" : "#0d2a4d"

    readonly property color danger: dark ? "#f4685f" : "#cf222e"
    readonly property color crimson: "#dc143c"
    readonly property color success: dark ? "#4cc45f" : "#1a7f37"
    readonly property color warning: dark ? "#e3b341" : "#9a6700"

    // -------------------------------------------------------------- accent
    readonly property var accents: ({
        "blue":   "#4c8dff",
        "teal":   "#2fb8a6",
        "green":  "#3fb950",
        "amber":  "#e3b341",
        "orange": "#f0883e",
        "red":    "#f4685f",
        "pink":   "#e07ad6",
        "purple": "#a371f7",
        "grey":   "#8b98a9"
    })

    // The accent of the desktop, used when the accent of the system is
    // picked. The colour of the desktop can be any, the text on it is
    // black or white, whichever can be read.
    readonly property color systemAccent: System.accent.length > 0
        ? System.accent : accents["blue"]

    // The name of the accent comes from the settings of the user, so it can
    // be any word at all. Only a name that is really one of the accents is
    // taken; any other name falls back to the blue one. The test uses
    // hasOwnProperty, because a plain object also carries the names of the
    // object itself ("toString" is one of them).
    readonly property color accent: Config.accentName === "system"
        ? systemAccent
        : (Object.prototype.hasOwnProperty.call(accents, Config.accentName)
            ? accents[Config.accentName] : accents["blue"])
    readonly property color accentSoft: Qt.rgba(accent.r, accent.g, accent.b, dark ? 0.18 : 0.14)
    readonly property color accentText: readableTextOn(accent)

    // The colours of the pieces of a program. The name of a piece is the one
    // that the helper gives to it: plain, keyword, type, number, string,
    // comment, function, operator, punctuation, tag, attribute, heading,
    // emphasis, code, link, key, constant.
    readonly property var syntax: ({
        "plain": text,
        "keyword": dark ? "#b083f0" : "#7c3aed",
        "type": dark ? "#4ecdc4" : "#0f766e",
        "number": dark ? "#f0883e" : "#b45309",
        "string": dark ? "#7ee787" : "#1a7f37",
        "comment": dark ? "#8b98a9" : "#6e7781",
        "function": dark ? "#79c0ff" : "#0969da",
        "operator": dark ? "#c9d1d9" : "#57606c",
        "punctuation": dark ? "#6b7688" : "#8b949e",
        "tag": dark ? "#79c0ff" : "#0969da",
        "attribute": dark ? "#e3b341" : "#9a6700",
        "heading": dark ? "#e07ad6" : "#bf3989",
        "emphasis": dark ? "#c9d1d9" : "#57606c",
        "code": dark ? "#ffa657" : "#953800",
        "link": dark ? "#79c0ff" : "#0969da",
        "key": dark ? "#4ecdc4" : "#0f766e",
        "constant": dark ? "#b083f0" : "#7c3aed"
    })

    // -------------------------------------------------------------- metrics
    readonly property int radius: Config.radius
    readonly property int radiusSmall: Math.max(0, Math.round(Config.radius * 0.6))
    readonly property int radiusLarge: Math.max(0, Math.round(Config.radius * 1.2))

    readonly property int fontSize: Config.fontSize
    readonly property int fontSizeSmall: Math.max(8, Config.fontSize - 2)
    readonly property int fontSizeLarge: Config.fontSize + 3
    readonly property int iconSize: Config.iconSize
    // The icons of the files in the views have a size of their own. The
    // setting of the icon size of the interface does not change them, the
    // zoom of the views does.
    readonly property int fileIconSize: 28
    readonly property int toolbarIconSize: Config.toolbarIconSize
    readonly property int spacing: Config.spacing
    readonly property int spacingDetails: Config.detailsSpacing
    readonly property int spacingGrid: Config.gridSpacing
    readonly property int spacingList: Config.listSpacing
    readonly property int spacingCompact: Config.compactSpacing
    readonly property int spacingTabs: Config.tabsSpacing
    readonly property int spacingTiles: Config.tilesSpacing
    readonly property int spacingTree: Config.treeSpacing
    readonly property int spacingSidebar: Config.sidebarSpacing
    readonly property int spacingToolbar: Config.toolbarSpacing
    readonly property int spacingDialog: Config.dialogSpacing
    readonly property int spacingStatusBar: Config.statusBarSpacing
    readonly property int spacingSmall: Math.max(2, Math.round(Config.spacing * 0.5))
    readonly property int spacingLarge: Math.round(Config.spacing * 1.5)
    readonly property int rowHeight: Config.rowHeight
    readonly property int toolbarSize: Config.toolbarSize

    readonly property string monoFamily: "Noto Sans Mono, monospace"

    // The colour of the text that is drawn on a colour. A bright colour
    // gets a dark text, a dark colour a light one.
    function readableTextOn(color) {
        var luminance = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b;
        return luminance > 0.55 ? "#101418" : "#ffffff";
    }
}
