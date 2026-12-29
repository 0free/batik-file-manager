import QtQuick
import "../lib"

// Hosts the tree of the folders and the four view modes, only the active
// view is visible.
Item {
    id: area

    signal contextMenuRequested(var entry, var point)
    // The menu of the empty space of the view, with the views, the order and
    // the other things of the folder.
    signal backgroundContextMenuRequested(var point)
    // The menu of the title of a column of the details view.
    signal columnMenuRequested(var key, var point)
    // The mouse rests on an entry of the view, its information is wanted.
    signal hoverRequested(var entry, var point)
    // The mouse moves over the entry that is told about.
    signal hoverMoved(var point)
    // The mouse leaves the entry.
    signal hoverEnded()

    // Type-ahead buffer: typing characters jumps to matching file/folder names.
    property string typeBuffer: ""

    // The dialogs and the note of the window that holds the area. The photo
    // viewer needs them for its own menu.
    property var dialogsHost: null
    property var toastHost: null
    // The window that draws the menu of a picture.
    property var menuHost: null

    // The tree is shown on the left of the views.
    readonly property bool treeShown: Config.showTree
    // The photo viewer takes the place of the files when it stands over the
    // whole view.
    readonly property bool photoFullShown: Config.photoViewerMode === "view"
        && Photos.current.length > 0

    Timer {
        id: typeClearTimer
        interval: 1200
        repeat: false
        onTriggered: area.typeBuffer = ""
    }

    // Background click: clicking on empty space (not on any file or folder)
    // clears the selection so that a Ctrl+A selection can be dismissed.
    // A right click opens the menu of the empty space.
    MouseArea {
        id: backgroundClick
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: (mouse) => {
            if (mouse.button === Qt.LeftButton) {
                Fs.clearSelection()
            } else if (mouse.button === Qt.RightButton) {
                area.backgroundContextMenuRequested(mapToItem(null, mouse.x, mouse.y))
            }
        }
    }

    // Mouse back/forward buttons navigate the history.
    MouseArea {
        id: navMouse
        anchors.fill: parent
        acceptedButtons: Qt.BackButton | Qt.ForwardButton
        onClicked: (mouse) => {
            if (mouse.button === Qt.BackButton)
                Fs.goBack();
            else if (mouse.button === Qt.ForwardButton)
                Fs.goForward();
            mouse.accepted = true;
        }
    }

    // Drop target for files dragged from other windows or the desktop.
    // Dropped files are copied into the current directory (Ctrl = move).
    DropArea {
        id: externalDrop
        anchors.fill: parent
        onEntered: (drag) => { drag.accepted = true }
        onDropped: (drop) => {
            var dest = Fs.path;
            if (dest.length > 1 && dest.endsWith("/"))
                dest = dest.slice(0, -1);
            // Entries dragged from the archive viewer are unpacked here.
            if (Archive.extractDroppedTo(drop, dest))
                return;
            var paths = Fs.dropPaths(drop);
            // Ignore drops of a file onto its own parent directory.
            paths = paths.filter(function (p) { return Fs.parentOf(p) !== dest; });
            // Dropped files are copied by default, holding Ctrl moves them.
            // dropOnTarget also guards against moving a folder into itself.
            Fs.dropOnTarget(paths, dest, !Fs.dropIsCopy(drop));
        }
    }

    // The keys of the tree, the tree on the left and the files on the right.
    function handleTreeKey(key) {
        if (!treeShown)
            return false;
        return treePane.handleKey(key);
    }

    // Type ahead: select the visible entry whose name starts with the typed
    // buffer (case-insensitive) and scroll it into view. The entry that is
    // selected now keeps its place as long as its name still starts with the
    // buffer, so typing more letters of the same name does not walk away from
    // it. Only a letter or a digit that no longer fits the entry sends the
    // search on to the next name that matches; it begins after the entry and
    // goes round the end of the folder.
    function typeAhead(text) {
        var visible = Fs.visible;
        if (visible.length === 0)
            return false;
        var lower = text.toLowerCase();
        var current = -1;
        for (var s = 0; s < visible.length; s++) {
            if (Fs.selected.length > 0 && visible[s].path === Fs.selected[0]) {
                current = s;
                break;
            }
        }
        if (current !== -1
                && Format.fileName(visible[current]).toLowerCase().indexOf(lower) === 0) {
            var mode = area.activeView();
            Fs.selectOnly(visible[current].path);
            if (mode && typeof mode.scrollToIndex === "function")
                mode.scrollToIndex(current);
            return true;
        }
        var start = current === -1 ? 0 : current + 1;
        for (var n = 0; n < visible.length; n++) {
            var i = (start + n) % visible.length;
            var name = Format.fileName(visible[i]);
            if (name.toLowerCase().indexOf(lower) === 0) {
                Fs.selectOnly(visible[i].path);
                var view = area.activeView();
                if (view && typeof view.scrollToIndex === "function")
                    view.scrollToIndex(i);
                return true;
            }
        }
        return false;
    }

    // The active view mode, it exposes scrollToIndex(index).
    function activeView() {
        if (Config.viewMode === "list")
            return listMode;
        if (Config.viewMode === "details")
            return detailsMode;
        if (Config.viewMode === "grid")
            return gridMode;
        if (Config.viewMode === "compact")
            return compactMode;
        return null;
    }

    // The place the view is scrolled to. A tab keeps it, so that switching
    // from one tab to another does not take the view back to the top.
    function viewPosition() {
        var view = area.activeView();
        return view && typeof view.viewPosition === "function"
            ? view.viewPosition() : { "x": 0, "y": 0 };
    }

    // Put the view at a place that was kept for a tab. The listing may still
    // be running when the tab is shown, so the place is put back once the
    // entries have arrived. It is deferred by one event loop turn so the
    // view has laid out the new entries already.
    property var pendingViewPosition: null
    function restoreViewPosition(position) {
        pendingViewPosition = position ? {
            "x": isFinite(Number(position.x)) ? Number(position.x) : 0,
            "y": isFinite(Number(position.y)) ? Number(position.y) : 0
        } : null;
        restorePositionTimer.restart();
    }

    function applyPendingViewPosition() {
        if (!pendingViewPosition)
            return;
        if (Fs.loading) {
            restorePositionTimer.restart();
            return;
        }
        var view = area.activeView();
        if (!view || typeof view.setViewPosition !== "function")
            return;
        var position = pendingViewPosition;
        pendingViewPosition = null;
        view.setViewPosition(position);
    }

    Timer {
        id: restorePositionTimer
        interval: 25
        repeat: false
        onTriggered: area.applyPendingViewPosition()
    }

    // A row that was picked out after the listing (the row of a deleted
    // entry) comes into sight once the view has taken the new entries. It is
    // deferred by one event loop turn so the delegates are laid out already.
    property int pendingRow: -1
    Timer {
        id: rowTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (area.pendingRow < 0)
                return;
            var view = area.activeView();
            if (view && typeof view.scrollToIndex === "function")
                view.scrollToIndex(area.pendingRow);
            area.pendingRow = -1;
        }
    }
    Connections {
        target: Fs
        function onSelectionIndexRequested(index) {
            area.pendingRow = index;
            rowTimer.restart();
        }
        // The view can take the place that was kept only after the entries
        // of the tab have been read and shown.
        function onLoadingChanged() {
            if (!Fs.loading)
                restorePositionTimer.restart();
        }
        function onVisibleChanged() {
            if (!Fs.loading)
                restorePositionTimer.restart();
        }
    }

    // The arrow keys belong to the tree as long as it is shown. A field
    // that has the focus keeps them, the cursor is moved with them.
    Keys.onPressed: (event) => {
        var key = event.key;
        var text = event.text;

        // Escape always clears the type-ahead buffer, then the selection,
        // even when a child item has focus. This guarantees a Ctrl+A
        // selection can always be dismissed with Escape.
        if (key === Qt.Key_Escape) {
            if (typeBuffer.length > 0)
                typeBuffer = "";
            else if (area.photoFullShown)
                // The photo viewer stands over the files, it closes first.
                Photos.close();
            else
                Fs.clearSelection();
            event.accepted = true;
            return;
        }

        // Do not intercept other keys while a text field or editor has focus.
        var focusItem = area.Window ? area.Window.activeFocusItem : null;
        if (focusItem && focusItem !== area)
            return;

        // The photo viewer stands over the whole view: it takes the keys and
        // the files behind it are not touched.
        if (area.photoFullShown) {
            if (photoFull.handleKey(key, event.modifiers))
                event.accepted = true;
            return;
        }

        // Printable character: extend the type-ahead buffer.
        if (text.length === 1 && key !== Qt.Key_Backspace && key !== Qt.Key_Tab
                && key !== Qt.Key_Return && key !== Qt.Key_Enter
                && key !== Qt.Key_Space
                && !(event.modifiers & Qt.ControlModifier)
                && !(event.modifiers & Qt.AltModifier)
                && !(event.modifiers & Qt.MetaModifier)) {
            typeBuffer += text;
            typeClearTimer.restart();
            if (typeAhead(typeBuffer))
                event.accepted = true;
            return;
        }

        // Backspace: remove the last character from the buffer, or go up
        // one folder when the buffer is empty.
        if (key === Qt.Key_Backspace) {
            typeBuffer = typeBuffer.slice(0, -1);
            typeClearTimer.restart();
            if (typeBuffer.length > 0) {
                if (typeAhead(typeBuffer))
                    event.accepted = true;
            } else {
                Fs.goUp();
                event.accepted = true;
            }
            return;
        }

        // Enter / Space: open the selected entry. A picture opens in the
        // photo viewer and a video in the player of the file manager, every
        // other file with the program of the desktop.
        if ((key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space)
                && !(event.modifiers & Qt.ControlModifier)
                && !(event.modifiers & Qt.AltModifier)
                && !(event.modifiers & Qt.MetaModifier)
                && !(event.modifiers & Qt.ShiftModifier)) {
            var entry = Fs.selectedEntries()[0];
            if (entry) {
                if (Photos.isImage(entry))
                    Photos.open(entry, "view");
                else if (Videos.isVideo(entry))
                    Videos.open(entry);
                else
                    Fs.openEntry(entry);
                event.accepted = true;
                return;
            }
        }

        // Tab moves focus between tree and views.
        if (key === Qt.Key_Tab && area.treeShown
                && !(event.modifiers & Qt.ControlModifier)
                && !(event.modifiers & Qt.AltModifier)
                && !(event.modifiers & Qt.ShiftModifier)) {
            treePane.focusPane = treePane.focusPane === "tree" ? "files" : "tree";
            event.accepted = true;
            return;
        }

        // Arrow and page keys belong to the tree while it has focus.
        if (key !== Qt.Key_Left && key !== Qt.Key_Right
                && key !== Qt.Key_Up && key !== Qt.Key_Down
                && key !== Qt.Key_PageUp && key !== Qt.Key_PageDown
                && key !== Qt.Key_Home && key !== Qt.Key_End)
            return;
        if (area.treeShown && treePane.focusPane === "tree") {
            if (area.handleTreeKey(key)) {
                event.accepted = true;
                return;
            }
            // Arrow keys do not leave the tree pane.
            event.accepted = true;
            return;
        }
        // The file view has to receive the keys even when the tree is hidden.
        var view = area.activeView();
        if (view && typeof view.handleKey === "function" && view.handleKey(key))
            event.accepted = true;
    }

    // The tree ----------------------------------------------------------------
    TreePane {
        id: treePane
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        x: I18n.rtl ? parent.width - Config.treeViewWidth : 0
        width: Config.showTree ? Config.treeViewWidth : 0
        visible: Config.showTree
        onContextMenuRequested: (entry, mouse) => area.contextMenuRequested(entry, mouse)
        onFocusPaneChanged: area.forceActiveFocus()
    }

    // The views ---------------------------------------------------------------
    ListMode {
        id: listMode
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: Config.viewMode === "list" && !area.photoFullShown
        onContextMenuRequested: (entry, mouse) => area.contextMenuRequested(entry, mouse)
        onHoverRequested: (entry, point) => area.hoverRequested(entry, point)
        onHoverMoved: (point) => area.hoverMoved(point)
        onHoverEnded: area.hoverEnded()
        onInteracted: {
            treePane.focusPane = "files";
            area.forceActiveFocus();
        }
    }

    DetailsMode {
        id: detailsMode
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: Config.viewMode === "details" && !area.photoFullShown
        onContextMenuRequested: (entry, mouse) => area.contextMenuRequested(entry, mouse)
        onColumnMenuRequested: (key, point) => area.columnMenuRequested(key, point)
        onHoverRequested: (entry, point) => area.hoverRequested(entry, point)
        onHoverMoved: (point) => area.hoverMoved(point)
        onHoverEnded: area.hoverEnded()
        onInteracted: {
            treePane.focusPane = "files";
            area.forceActiveFocus();
        }
    }

    GridMode {
        id: gridMode
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: Config.viewMode === "grid" && !area.photoFullShown
        onContextMenuRequested: (entry, mouse) => area.contextMenuRequested(entry, mouse)
        onHoverRequested: (entry, point) => area.hoverRequested(entry, point)
        onHoverMoved: (point) => area.hoverMoved(point)
        onHoverEnded: area.hoverEnded()
        onInteracted: {
            treePane.focusPane = "files";
            area.forceActiveFocus();
        }
    }

    CompactMode {
        id: compactMode
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: Config.viewMode === "compact" && !area.photoFullShown
        onContextMenuRequested: (entry, mouse) => area.contextMenuRequested(entry, mouse)
        onHoverRequested: (entry, point) => area.hoverRequested(entry, point)
        onHoverMoved: (point) => area.hoverMoved(point)
        onHoverEnded: area.hoverEnded()
        onInteracted: {
            treePane.focusPane = "files";
            area.forceActiveFocus();
        }
    }

    // The photo viewer over the whole view --------------------------------------
    PhotoViewer {
        id: photoFull
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: area.photoFullShown
        z: 45
        // The viewer reads its pictures only when it stands on the screen.
        wantsPictures: area.photoFullShown
        dialogsHost: area.dialogsHost
        toastHost: area.toastHost
        menuHost: area.menuHost
        // The viewer stands over the files: the area keeps the focus, so
        // that the keys of the viewer come to it.
        onVisibleChanged: {
            if (visible)
                area.forceActiveFocus();
        }
    }

    // Empty folder state -------------------------------------------------------
    Rectangle {
        id: emptyState
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: Fs.path.length > 0 && !Fs.loading && Fs.shownCount === 0
        z: 40
        color: "transparent"

        Column {
            anchors.centerIn: parent
            spacing: Theme.spacing

            Image {
                width: 48
                height: 48
                // An empty folder says so with a mark of its own instead of
                // the picture of a folder and the words "Empty folder".
                source: Fs.searchText.length > 0
                    ? Icons.type("folder")
                    : Icons.file("exclamation")
                opacity: 0.55
                fillMode: Image.PreserveAspectFit
            }

            Text {
                visible: Fs.searchText.length > 0
                text: I18n.t("status.noMatches")
                color: Theme.textDim
                font.pixelSize: Theme.fontSize
                horizontalAlignment: Text.AlignHCenter
            }

            Text {
                visible: Fs.searchText.length > 0
                text: I18n.t("status.tryAnotherSearch")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    // The files of a folder that is being read --------------------------------
    // The files of the folder that was left are not shown while the files of
    // the new folder are on their way: the view says that it is reading them.
    // A folder that answers quickly never shows this, so a change of folders
    // does not blink.
    Rectangle {
        id: loadingState
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        visible: shown
        z: 41
        color: Theme.bg

        // The reading of a folder is only told about when it takes a moment.
        property bool shown: false

        Timer {
            id: loadingDelay
            interval: 150
            repeat: false
            running: Fs.loadingFolder
            onTriggered: loadingState.shown = true
        }

        // The cover goes away as soon as the files are there (a timer that
        // fired stops itself, so its own `running` says nothing about this).
        Connections {
            target: Fs
            function onLoadingFolderChanged() {
                if (!Fs.loadingFolder)
                    loadingState.shown = false;
            }
        }

        // The files of the folder that was left lie under this cover, a click
        // must not reach them.
        MouseArea {
            anchors.fill: parent
        }

        Column {
            anchors.centerIn: parent
            spacing: Theme.spacing

            Spinner {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 34
                height: 34
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.t("status.loading")
                color: Theme.textDim
                font.pixelSize: Theme.fontSize
            }
        }
    }

    // The actions of the files that are picked out ------------------------------
    // The strip stands over the files, at the bottom of the folder, so that
    // the work is at hand without taking a row of the view for itself.
    Item {
        id: selectionActionsLayer
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? parent.left : (treePane.visible ? treePane.right : parent.left)
        anchors.right: I18n.rtl ? (treePane.visible ? treePane.left : parent.right) : parent.right
        anchors.leftMargin: treePane.visible ? Theme.spacing : 0
        anchors.rightMargin: I18n.rtl ? (treePane.visible ? Theme.spacing : 0) : 0
        z: 42

        SelectionActions {
            id: selectionActions
            dialogsHost: area.dialogsHost
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.spacing
        }
    }

}
