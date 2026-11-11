import QtQuick
import "../lib"

// The tree of the folders. It stands on the left of the views, the files of
// the folder are shown next to it. The left and right arrow keys open and
// close the folders and move between the tree and the files, the up and down
// arrow keys move through the tree.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    // The pane the keys work on.
    property string focusPane: "files"

    // The subfolders of the folders of the tree, they are read when a folder
    // is opened.
    property var folders: ({})

    // The folders that are opened or closed.
    property var open: ({})

    // The nodes of the tree that are shown.
    property var nodes: []

    // The node that is selected.
    property int selected: -1

    readonly property int rowHeight: Math.max(20, Config.treeTextSize + 8, Config.treeIconSize + 6, Config.treeArrowSize + Config.treeSpacing)
    readonly property int indentSize: Config.treeIndentSize
    readonly property int twistySize: Math.max(14, Config.treeArrowSize + 2)

    // ------------------------------------------------------------- the tree
    // Read the subfolders of a folder.
    function load(path) {
        if (folders[path] !== undefined)
            return;
        Helper.exec(["list", path], function (res) {
            var list = [];
            if (res && res.ok) {
                var entries = res.entries || [];
                for (var i = 0; i < entries.length; i++) {
                    if (entries[i].dir)
                        list.push(entries[i]);
                }
            }
            var map = {};
            for (var key in folders)
                map[key] = folders[key];
            map[path] = list;
            folders = map;
            // Loading an ancestor of the current folder can introduce the
            // path into the tree; select the current folder again in that case.
            rebuild(isInPath(path));
        });
    }

    // Is a folder of the tree open? The folders of the path to the folder
    // that is shown are open.
    function isOpen(path) {
        if (open[path] !== undefined)
            return open[path];
        return isInPath(path);
    }

    // Is a folder part of the path to the folder that is shown?
    function isInPath(path) {
        if (!path || !Fs.path)
            return false;
        if (path === "/")
            return true;
        return path === Fs.path || Fs.path.indexOf(path + "/") === 0;
    }

    // Open or close a folder of the tree.
    function toggle(node) {
        if (!node)
            return;
        var openNow = isOpen(node.path);
        var map = {};
        for (var key in open)
            map[key] = open[key];
        map[node.path] = !openNow;
        open = map;
        if (map[node.path] && folders[node.path] === undefined)
            load(node.path);
        rebuild(false);
    }

    // Are the subfolders of a folder known?
    function childrenKnown(path) {
        return path === Fs.path || folders[path] !== undefined;
    }

    // The subfolders of a folder, the folder that is shown is known.
    function childrenOf(path) {
        if (path === Fs.path) {
            var out = [];
            for (var i = 0; i < Fs.entries.length; i++) {
                if (Fs.entries[i].dir)
                    out.push(Fs.entries[i]);
            }
            return out;
        }
        var list = folders[path];
        return list ? list : [];
    }

    // The folders from the root to the folder that is shown.
    function pathChain(p) {
        var out = [];
        if (!p)
            return out;
        out.push({ "path": "/", "name": "/", "depth": 0 });
        var parts = p.split("/");
        var path = "";
        for (var i = 0; i < parts.length; i++) {
            if (parts[i].length === 0)
                continue;
            path = path + "/" + parts[i];
            out.push({ "path": path, "name": parts[i], "depth": out.length });
        }
        return out;
    }

    // Scroll the tree so the selected row is visible.
    function ensureVisible(index) {
        if (index < 0 || !treeFlick)
            return;
        var top = index * mode.rowHeight;
        var bottom = top + mode.rowHeight;
        if (top < treeFlick.contentY)
            treeFlick.contentY = top;
        else if (bottom > treeFlick.contentY + treeFlick.height)
            treeFlick.contentY = bottom - treeFlick.height;
    }

    // Navigating into a folder has to show its ancestors even when the user
    // closed one of them earlier.
    function forceOpenAncestors() {
        var chain = pathChain(Fs.path);
        var map = {};
        for (var key in open)
            map[key] = open[key];
        for (var i = 0; i < chain.length; i++) {
            var p = chain[i].path;
            map[p] = true;
            if (folders[p] === undefined)
                load(p);
        }
        open = map;
    }

    function addNode(out, entry, depth) {
        // A folder that holds itself would never end.
        if (depth > 32)
            return;
        var node = {
            "path": entry.path,
            "name": entry.name,
            "depth": depth,
            "open": isOpen(entry.path)
        };
        out.push(node);
        if (node.open) {
            var children = childrenOf(entry.path);
            for (var i = 0; i < children.length; i++)
                addNode(out, children[i], depth + 1);
        }
    }

    // Add the folders of the path and the folders that are opened beside
    // them. A folder of the path is only shown once, even when the folder
    // above it is open.
    function addChain(out, chain, index) {
        if (index >= chain.length)
            return;
        var node = chain[index];
        node.open = isOpen(node.path);
        out.push(node);
        if (!node.open)
            return;
        var children = childrenOf(node.path);
        for (var i = 0; i < children.length; i++) {
            var child = children[i];
            if (index + 1 < chain.length && child.path === chain[index + 1].path) {
                // The next folder of the path.
                addChain(out, chain, index + 1);
                continue;
            }
            addNode(out, child, node.depth + 1);
        }
        // The next folder of the path is not among the children when the
        // folder could not be read.
        if (index + 1 < chain.length && indexOfPath(out, chain[index + 1].path) === -1)
            addChain(out, chain, index + 1);
    }

    function indexOfPath(list, path) {
        for (var i = 0; i < list.length; i++) {
            if (list[i].path === path)
                return i;
        }
        return -1;
    }

    // Build the nodes that are shown: the parent directory of the folder
    // that is shown, expanded, with the current folder as its child and the
    // subfolders of the current folder below that. To navigate further up,
    // use the Up shortcut (Alt+Up) or the address bar.
    function buildNodes() {
        var out = [];
        if (Fs.path.length > 0) {
            // The parent of the current folder; for "/" there is none.
            var parentPath = Fs.parentOf(Fs.path);
            if (parentPath.length === 0) {
                parentPath = "/";
            }
            out.push({
                "path": parentPath,
                "name": parentPath === "/" ? "/" : parentPath.split("/").pop(),
                "depth": 0,
                "open": true
            });
            // Make sure the parent's subfolders are known.
            if (folders[parentPath] === undefined)
                load(parentPath);
            var parentChildren = childrenOf(parentPath);
            for (var i = 0; i < parentChildren.length; i++) {
                var child = parentChildren[i];
                var isCurrent = child.path === Fs.path;
                out.push({
                    "path": child.path,
                    "name": child.name,
                    "depth": 1,
                    "open": isCurrent
                });
                if (isCurrent) {
                    // Show the current folder's subfolders.
                    if (folders[Fs.path] === undefined)
                        load(Fs.path);
                    var children = childrenOf(Fs.path);
                    for (var j = 0; j < children.length; j++) {
                        out.push({
                            "path": children[j].path,
                            "name": children[j].name,
                            "depth": 2,
                            "open": false
                        });
                    }
                }
            }
        }
        return out;
    }

    function rebuild(pickCurrent) {
        nodes = buildNodes();
        if (pickCurrent) {
            selected = -1;
            for (var i = 0; i < nodes.length; i++) {
                if (nodes[i].path === Fs.path) {
                    selected = i;
                    break;
                }
            }
        }
        if (selected < 0 || selected >= nodes.length)
            selected = nodes.length > 0 ? 0 : -1;
        Qt.callLater(function () { mode.ensureVisible(mode.selected); });
    }

    function select(index) {
        if (index < 0 || index >= nodes.length)
            return;
        selected = index;
        ensureVisible(index);
    }

    // Move through the tree (arrow keys only navigate within the tree).
    function handleKey(key) {
        if (nodes.length === 0)
            return false;
        var page = Math.max(1, Math.floor(treeFlick.height / mode.rowHeight));
        if (key === Qt.Key_Home) {
            select(0);
            return true;
        }
        if (key === Qt.Key_End) {
            select(nodes.length - 1);
            return true;
        }
        if (key === Qt.Key_PageUp) {
            select(Math.max(0, selected - page));
            return true;
        }
        if (key === Qt.Key_PageDown) {
            select(Math.min(nodes.length - 1, selected + page));
            return true;
        }
        var node = selected >= 0 && selected < nodes.length ? nodes[selected] : null;
        if (key === Qt.Key_Up) {
            if (selected > 0) {
                select(selected - 1);
                return true;
            }
            return false;
        }
        if (key === Qt.Key_Down) {
            if (selected < nodes.length - 1) {
                select(selected + 1);
                return true;
            }
            return false;
        }
        if (!node)
            return false;
        if (key === (I18n.rtl ? Qt.Key_Left : Qt.Key_Right)) {
            if (!node.open) {
                toggle(node);
                return true;
            }
            // The first child of the folder.
            if (selected + 1 < nodes.length && nodes[selected + 1].depth > node.depth) {
                select(selected + 1);
                return true;
            }
            return true;
        }
        if (key === (I18n.rtl ? Qt.Key_Right : Qt.Key_Left)) {
            if (node.open) {
                toggle(node);
                return true;
            }
            // The folder above.
            for (var i = selected - 1; i >= 0; i--) {
                if (nodes[i].depth < node.depth) {
                    select(i);
                    return true;
                }
            }
            return true;
        }
        return false;
    }

    Connections {
        target: Fs
        function onPathChanged() {
            mode.forceOpenAncestors();
            mode.rebuild(true);
        }
        function onEntriesChanged() {
            mode.rebuild(false);
        }
    }

    Component.onCompleted: {
        mode.forceOpenAncestors();
        mode.rebuild(true);
    }

    // The tree ----------------------------------------------------------------
    Rectangle {
        id: treePane
        anchors.fill: parent
        radius: Theme.radiusSmall
        color: Theme.bgAlt
        border.width: 1
        border.color: Theme.borderSoft

        Text {
            id: treeHeader
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 8
            text: I18n.t("tree.folders")
            color: Theme.textFaint
            font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
            font.letterSpacing: 0.8
            horizontalAlignment: I18n.alignment
        }

        Flickable {
            id: treeFlick
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: treeHeader.bottom
            anchors.bottom: parent.bottom
            anchors.topMargin: 4
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            contentHeight: treeColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            WheelHandler {
                onWheel: (event) => {
                    var delta = event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y;
                    if (delta === 0)
                        return;
                    var nextY = Math.max(0, Math.min(treeFlick.contentHeight - treeFlick.height,
                                                     treeFlick.contentY - delta));
                    if (nextY !== treeFlick.contentY) {
                        treeFlick.contentY = nextY;
                        event.accepted = true;
                    }
                }
            }

            Column {
                id: treeColumn
                width: treeFlick.width
                spacing: 0

                Repeater {
                    model: mode.nodes

                    delegate: Item {
                        required property int index
                        required property var modelData

                        width: treeColumn.width
                        height: mode.rowHeight

                        readonly property bool current: modelData.path === Fs.path

                        Rectangle {
                            anchors.fill: parent
                            anchors.leftMargin: 2
                            anchors.rightMargin: 2
                            radius: Theme.radiusSmall
                            color: index === mode.selected
                                ? Theme.selection
                                : (parent.current
                                    ? Theme.accentSoft
                                    : (rowMouse.containsMouse ? Theme.surfaceHover : "transparent"))
                        }

                        Text {
                            id: twisty
                            anchors.left: I18n.rtl ? undefined : parent.left
                            anchors.leftMargin: 4 + modelData.depth * mode.indentSize
                            anchors.right: I18n.rtl ? parent.right : undefined
                            anchors.rightMargin: 4 + modelData.depth * mode.indentSize
                            anchors.verticalCenter: parent.verticalCenter
                            width: mode.twistySize
                            horizontalAlignment: Text.AlignHCenter
                            text: ">"
                            // Closed: points right (or left in RTL). Open:
                            // rotated a quarter turn so it points down.
                            rotation: modelData.open ? 90 : (I18n.rtl ? 180 : 0)
                            transformOrigin: Item.Center
                            color: Theme.textFaint
                            font.pixelSize: Config.treeArrowSize
                            font.family: Theme.monoFamily
                            font.bold: true
                        }

                        Icon {
                            id: nodeIcon
                            anchors.left: I18n.rtl ? undefined : twisty.right
                            anchors.leftMargin: 4
                            anchors.right: I18n.rtl ? twisty.left : undefined
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: Config.treeIconSize
                            height: width
                            iconSize: width
                            source: Icons.type("folder")
                            opacity: parent.current ? 1 : 0.8
                        }

                        Text {
                            anchors.left: I18n.rtl ? undefined : nodeIcon.right
                            anchors.leftMargin: 6
                            anchors.right: I18n.rtl ? nodeIcon.left : parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name
                            color: parent.current ? Theme.accent : Theme.textDim
                            font.pixelSize: Config.treeTextSize
                            font.bold: parent.current
                            elide: Text.ElideMiddle
                            horizontalAlignment: I18n.alignment
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: (m) => {
                                focusPane = "tree";
                                mode.select(index);
                                if (m.button === Qt.RightButton) {
                                    mode.contextMenuRequested({
                                        "name": modelData.name,
                                        "path": modelData.path,
                                        "dir": true
                                    }, mapToItem(null, m.x, m.y));
                                    return;
                                }
                                // A folder in the tree opens on a single click.
                                if (modelData.path !== Fs.path)
                                    Fs.navigate(modelData.path);
                            }
                            onDoubleClicked: {
                                if (modelData.path !== Fs.path)
                                    Fs.navigate(modelData.path);
                            }
                        }

                        // The triangle opens and closes the folder.
                        MouseArea {
                            anchors.left: I18n.rtl ? undefined : parent.left
                            anchors.leftMargin: 4 + modelData.depth * mode.indentSize
                            anchors.right: I18n.rtl ? parent.right : undefined
                            anchors.rightMargin: 4 + modelData.depth * mode.indentSize
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: mode.twistySize
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                focusPane = "tree";
                                mode.select(index);
                                mode.toggle(modelData);
                            }
                        }
                    }
                }
            }
        }
    }
}
