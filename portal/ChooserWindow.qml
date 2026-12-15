import QtQuick
import Quickshell
import Quickshell.Io

// Batik's file dialog for other programs, drawn by Quickshell.
//
// The xdg-desktop-portal backend (batik-filechooser.py next to this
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
    property bool confirmShown: false
    property string pendingUri: ""
    property bool done: false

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
        console.log("CHOOSERRESULT " + JSON.stringify({ "response": response, "uris": uris }));
        Qt.quit();
    }

    function navigate(path) {
        if (!path || path === folder)
            return;
        folder = path;
        selectedPaths = [];
        message = "";
        confirmShown = false;
        loadEntries();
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
        } else {
            finish(0, [uriFor(folder)]);
        }
    }

    function acceptSave() {
        var name = nameInput.text.trim();
        if (name.length === 0) {
            message = "Please enter a name.";
            return;
        }
        var target = (folder === "/" ? "" : folder) + "/"
            + joinNameExt(name, extInput.text);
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
        listOut = [];
        listProc.command = [helper, "list", folder];
        if (!listProc.running)
            listProc.running = true;
    }

    function parseOut(lines) {
        try {
            return JSON.parse(lines.join("\n"));
        } catch (e) {
            return null;
        }
    }

    function globMatches(pattern, name) {
        var regex = "^";
        for (var i = 0; i < pattern.length; i++) {
            var ch = pattern.charAt(i);
            if (ch === "*")
                regex += ".*";
            else if (ch === "?")
                regex += ".";
            else
                regex += ch.replace(/[.+^${}()|[\]\\]/g, "\\$&");
        }
        regex += "$";
        return new RegExp(regex, "i").test(name);
    }

    function entryShown(entry) {
        if (!entry || entry.hidden)
            return false;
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
            var res = root.parseOut(root.listOut);
            var all = res && res.entries ? res.entries : [];
            all.sort(function (a, b) {
                if (a.dir !== b.dir)
                    return a.dir ? -1 : 1;
                return String(a.name).toLowerCase()
                    < String(b.name).toLowerCase() ? -1 : 1;
            });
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
            if (res && res.ok) {
                root.confirmShown = true;
            } else {
                root.finish(0, [root.pendingUri]);
            }
        }
    }

    // --- a button --------------------------------------------------------
    component ChooserButton: Rectangle {
        property string caption: ""
        property bool primary: false
        property bool enabledButton: true
        signal clicked
        implicitWidth: Math.max(76, buttonText.implicitWidth + 24)
        implicitHeight: 30
        radius: 6
        color: !enabledButton ? root.surface
            : primary ? root.accent
            : buttonMouse.containsMouse ? root.surfaceHover : root.surface
        border.width: 1
        border.color: primary ? root.accent : root.border
        opacity: enabledButton ? 1 : 0.45

        Text {
            id: buttonText
            anchors.centerIn: parent
            text: parent.caption
            color: parent.primary && parent.enabledButton ? "#ffffff" : root.text
            font.pixelSize: 13
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            enabled: parent.enabledButton
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }

    // --- the window --------------------------------------------------------
    FloatingWindow {
        title: Quickshell.env("BATIK_CHOOSER_TITLE") || "Save"
        implicitWidth: 940
        implicitHeight: 540
        minimumSize: Qt.size(700, 440)
        color: root.bg

        onClosed: root.finish(1, [])

        Row {
            anchors.fill: parent
            spacing: 0

            // Sidebar: places and devices.
            Rectangle {
                width: 195
                height: parent.height
                color: root.surface

                Column {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 4

                    Text {
                        text: "Places"
                        color: root.text
                        font.pixelSize: 13
                        font.bold: true
                        bottomPadding: 4
                    }

                    Repeater {
                        model: root.places
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 28
                            radius: 5
                            color: mouse.containsMouse ? root.surfaceHover
                                : root.folder === modelData.path ? root.border : "transparent"

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.right: parent.right
                                anchors.rightMargin: 8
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
                        topPadding: 12
                        bottomPadding: 4
                        text: "Devices"
                        color: root.text
                        font.pixelSize: 13
                        font.bold: true
                    }

                    Repeater {
                        model: root.devices
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 28
                            radius: 5
                            color: mouse.containsMouse ? root.surfaceHover
                                : root.folder === modelData.path ? root.border : "transparent"

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.right: parent.right
                                anchors.rightMargin: 8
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
                width: 1
                height: parent.height
                color: root.border
            }

            // The files of the folder in hand, and the bars below them.
            Column {
                width: parent.width - 195 - 1
                height: parent.height
                spacing: 0

                // Header: up, and the place itself.
                Row {
                    width: parent.width
                    height: 44
                    spacing: 8

                    Item { width: 10; height: 1 }

                    ChooserButton {
                        caption: "Up"
                        enabledButton: root.folder !== "/"
                        onClicked: root.goUp()
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 110
                        text: root.folder
                        color: root.text
                        font.pixelSize: 14
                        elide: Text.ElideMiddle
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: root.border
                }

                // The list of the folder.
                ListView {
                    id: fileList
                    width: parent.width
                    height: parent.height - 44 - 1
                        - (root.mode === "save" ? 52 : 0) - 48
                        - (root.message.length > 0 ? 22 : 0)
                    clip: true
                    model: root.entries

                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        width: fileList.width
                        height: 30
                        readonly property bool chosen:
                            root.selectedPaths.indexOf(modelData.path) >= 0
                        color: chosen ? root.border
                            : rowMouse.containsMouse ? root.surfaceHover : "transparent"

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.dir ? "▸" : "·"
                                color: root.textDim
                                font.pixelSize: 15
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
                                text: modelData.dir ? "" : root.sizeText(modelData.size)
                                color: root.textDim
                                font.pixelSize: 12
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (modelData.dir)
                                    return;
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

                // The name of the file to save, in its own two boxes.
                Row {
                    visible: root.mode === "save"
                    width: parent.width
                    height: root.mode === "save" ? 52 : 0
                    spacing: 8

                    Item { width: 10; height: 1 }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Name:"
                        color: root.text
                        font.pixelSize: 13
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 250
                        height: 32
                        radius: 6
                        color: root.surface
                        border.width: 1
                        border.color: nameInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: nameInput
                            anchors.fill: parent
                            anchors.margins: 6
                            color: root.text
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            onAccepted: root.accept()
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Extension:"
                        color: root.text
                        font.pixelSize: 13
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 110
                        height: 32
                        radius: 6
                        color: root.surface
                        border.width: 1
                        border.color: extInput.activeFocus ? root.accent : root.border

                        TextInput {
                            id: extInput
                            anchors.fill: parent
                            anchors.margins: 6
                            color: root.text
                            font.pixelSize: 13
                            verticalAlignment: TextInput.AlignVCenter
                            onAccepted: root.accept()
                        }
                    }
                }

                Text {
                    visible: root.message.length > 0
                    width: parent.width
                    height: root.message.length > 0 ? 22 : 0
                    leftPadding: 12
                    text: root.message
                    color: root.danger
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }

                // Cancel, and the action that takes the dialog's answer.
                Row {
                    width: parent.width
                    height: 48
                    spacing: 8

                    Item { width: 10; height: 1 }

                    ChooserButton {
                        caption: root.mode === "directory" ? "Choose"
                            : root.mode === "savefiles" ? "Save"
                            : root.mode === "open" ? "Open" : "Save"
                        primary: true
                        onClicked: root.accept()
                    }

                    ChooserButton {
                        caption: "Cancel"
                        onClicked: root.finish(1, [])
                    }
                }
            }
        }

        // Asked before a file that is already there is overwritten.
        Rectangle {
            visible: root.confirmShown
            anchors.centerIn: parent
            width: 380
            height: 150
            radius: 8
            color: root.surface
            border.width: 1
            border.color: root.border
            z: 10

            Column {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                Text {
                    width: parent.width
                    text: "This file is already here. Saving replaces it."
                    color: root.text
                    font.pixelSize: 13
                    wrapMode: Text.Wrap
                }

                Row {
                    spacing: 8

                    ChooserButton {
                        caption: "Overwrite"
                        primary: true
                        onClicked: {
                            root.confirmShown = false;
                            root.finish(0, [root.pendingUri]);
                        }
                    }

                    ChooserButton {
                        caption: "Cancel"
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
