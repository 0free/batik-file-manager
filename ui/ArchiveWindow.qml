import QtQuick
import QtQuick.Layouts
import "../lib"

// The window of the viewer of the archives.
//
// The files that the archive holds stand in a list with their size and the
// date they were made. The archive can be unpacked into a folder of its own
// that stands next to it.
Rectangle {
    id: window

    // The window asks to be closed.
    signal closeRequested()

    color: Theme.bg

    // The room of the columns of the size and of the date.
    readonly property int sizeWidth: 110
    readonly property int dateWidth: 140
    // The height of a row of the list.
    readonly property int rowHeight: Math.max(24, Theme.rowHeight)

    // The name of a column with the mark of the order, when the files are
    // sorted by that column.
    function sortLabel(key, text) {
        if (Archive.sortKey !== key)
            return text;
        return Archive.sortAscending ? text + " \u25b2" : text + " \u25bc";
    }

    // --- the folders in the archive -------------------------------------
    // A folder stands in the list like a file, with its whole inner way
    // as its name. To read the folders at a glance the rows are indented
    // by their depth, a folder is written bold with the number of the
    // things in it, and a file shows its own name with the folder it
    // stands in written dimmer before it. The full name stays the name
    // of the entry: choosing and unpacking use it unchanged.

    // The name of an entry without the slash a folder carries at the end.
    function cleanName(name, isDir) {
        var n = String(name || "");
        if (isDir && n.endsWith("/"))
            n = n.substring(0, n.length - 1);
        return n;
    }

    // The parts of a way in the archive, without empty parts and a
    // leading ".".
    function nameParts(name, isDir) {
        return cleanName(name, isDir).split("/").filter(function (part) {
            return part.length > 0 && part !== ".";
        });
    }

    // The folder an entry stands in, without a slash at the end; empty
    // when the entry stands at the top.
    function parentPath(name, isDir) {
        var parts = nameParts(name, isDir);
        parts.pop();
        return parts.join("/");
    }

    // The entry's own name, the last part of its way.
    function shortName(name, isDir) {
        var parts = nameParts(name, isDir);
        return parts.length > 0 ? parts[parts.length - 1] : cleanName(name, isDir);
    }

    // How deep an entry stands: the top of the archive is zero.
    function depthOf(name, isDir) {
        return Math.max(0, nameParts(name, isDir).length - 1);
    }

    // The number of things in every folder: counted once for the whole
    // archive, so that a row only has to look its folder up.
    readonly property var folderCounts: {
        var counts = {};
        var all = Archive.entries || [];
        for (var i = 0; i < all.length; i++) {
            var parts = nameParts(all[i].name, all[i].dir);
            var prefix = "";
            for (var j = 0; j + 1 < parts.length; j++) {
                prefix = prefix.length > 0 ? prefix + "/" + parts[j] : parts[j];
                counts[prefix] = (counts[prefix] || 0) + 1;
            }
        }
        return counts;
    }

    // The place in the list where a range of files begins.
    property int anchorIndex: -1
    // How many rows fit in the view, for the keys that turn a page.
    readonly property int pageRows: Math.max(1,
        Math.floor(view.height / rowHeight))

    // The small question of this window for renaming or deleting an entry
    // inside the open archive.
    property string editMode: ""
    property string editTargetName: ""
    property string editValue: ""
    property string editError: ""

    function beginRename() {
        if (!Archive.opened || Archive.busy || Archive.extracting
                || archiveDialogs.active || Archive.selected.length !== 1)
            return;
        var entry = Archive.entryNamed(Archive.selected[0]);
        if (!entry)
            return;
        editTargetName = entry.name;
        editValue = shortName(entry.name, entry.dir);
        editError = "";
        editMode = "rename";
        Qt.callLater(function () { renameInput.focusInput(); });
    }

    function beginDelete() {
        if (!Archive.opened || Archive.busy || Archive.extracting
                || archiveDialogs.active || Archive.selected.length === 0)
            return;
        editError = "";
        editMode = "delete";
        Qt.callLater(function () { editOverlay.forceActiveFocus(); });
    }

    function cancelEdit() {
        editMode = "";
        editTargetName = "";
        editValue = "";
        editError = "";
        Qt.callLater(function () {
            if (Archive.opened && !archiveDialogs.active)
                view.forceActiveFocus();
        });
    }

    function confirmEdit() {
        if (editMode === "rename") {
            if (Archive.busy || Archive.extracting)
                return;
            var base = String(editValue || "").trim();
            if (base.length === 0 || base === "." || base === ".."
                    || base.indexOf("/") !== -1) {
                editError = "Enter a name without slashes.";
                return;
            }
            var target = editTargetName;
            editMode = "";
            editTargetName = "";
            editValue = "";
            editError = "";
            Archive.renameEntry(target, base);
            Qt.callLater(function () {
                if (Archive.opened && !archiveDialogs.active)
                    view.forceActiveFocus();
            });
        } else if (editMode === "delete") {
            if (Archive.busy || Archive.extracting)
                return;
            var names = Archive.selected.slice();
            editMode = "";
            editError = "";
            Archive.deleteEntries(names);
            Qt.callLater(function () {
                if (Archive.opened && !archiveDialogs.active)
                    view.forceActiveFocus();
            });
        }
    }

    // Choose a file from the list, with the same ways the views of the files
    // use: a plain click chooses one file, Ctrl adds or takes one, Shift
    // chooses the way from the file that was taken before.
    function chooseRow(index, modifiers) {
        var list = Archive.sortedEntries;
        if (index < 0 || index >= list.length)
            return;
        view.forceActiveFocus();
        if ((modifiers & Qt.ShiftModifier) && anchorIndex >= 0) {
            Archive.selectRange(anchorIndex, index);
        } else if (modifiers & (Qt.ControlModifier | Qt.MetaModifier)) {
            Archive.toggleSelect(list[index].name);
            anchorIndex = index;
        } else {
            Archive.selectOnly(list[index].name);
            anchorIndex = index;
        }
        view.currentIndex = index;
    }

    // Go to another file with the keys and choose it.
    function moveCurrent(delta) {
        var list = Archive.sortedEntries;
        if (list.length === 0)
            return;
        var next = Math.max(0, Math.min(list.length - 1, view.currentIndex + delta));
        view.currentIndex = next;
        view.positionViewAtIndex(next, ListView.Contain);
        Archive.selectOnly(list[next].name);
        anchorIndex = next;
    }

    // The header ------------------------------------------------------------
    Rectangle {
        id: topBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Theme.toolbarSize
        color: Theme.bgAlt

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacingSmall
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Archive.name.length > 0 ? Archive.name : I18n.t("archive.window")
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            // Only the files whose names hold these words are shown.
            AppInput {
                id: filterInput
                Layout.preferredWidth: 170
                Layout.alignment: Qt.AlignVCenter
                placeholder: I18n.t("archive.filter")
                text: Archive.filter
                onEdited: (value) => Archive.filter = value
                onAccepted: view.forceActiveFocus()

                Keys.onEscapePressed: (event) => {
                    Archive.filter = "";
                    view.forceActiveFocus();
                    event.accepted = true;
                }
            }

            AppButton {
                icon: "selectall"
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("shortcut.selectAll")
                enabled: Archive.opened && !Archive.busy
                         && Archive.sortedEntries.length > 0
                onClicked: Archive.selectAll()
            }

            AppButton {
                icon: "extract"
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("archive.extract")
                enabled: Archive.opened && !Archive.busy
                onClicked: Archive.extractToFolder("", "archive")
            }

            AppButton {
                icon: "extractselected"
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("archive.extractSelected")
                enabled: Archive.selected.length > 0 && !Archive.busy
                onClicked: Archive.extractSelected("archive")
            }

            AppButton {
                icon: "save"
                buttonSize: Theme.toolbarIconSize
                tooltip: "Save selected to…"
                enabled: Archive.opened && Archive.selected.length > 0 && !Archive.busy
                onClicked: Archive.saveSelectedToPortal("archive")
            }

            AppButton {
                icon: "pencil"
                buttonSize: Theme.toolbarIconSize
                tooltip: "Rename"
                enabled: Archive.opened && !Archive.busy && !Archive.extracting
                         && Archive.selected.length === 1
                onClicked: window.beginRename()
            }

            AppButton {
                icon: "trash"
                buttonSize: Theme.toolbarIconSize
                tooltip: "Delete"
                enabled: Archive.opened && !Archive.busy && !Archive.extracting
                         && Archive.selected.length > 0
                onClicked: window.beginDelete()
            }

            AppButton {
                icon: "close"
                closeButton: true
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("common.close")
                onClicked: window.closeRequested()
            }
        }
    }

    // The names of the columns ------------------------------------------------
    Rectangle {
        id: head
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: Math.max(26, headRow.implicitHeight + Theme.spacingSmall * 2)
        color: Theme.bgAlt

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            id: headRow

            anchors.fill: parent
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacing
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: window.sortLabel("name", I18n.t("archive.name"))
                color: nameArea.containsMouse ? Theme.text : Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment
                elide: Text.ElideRight

                // The files are sorted by the name when the column is taken.
                MouseArea {
                    id: nameArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Archive.toggleSort("name")
                }
            }

            Text {
                Layout.preferredWidth: window.sizeWidth
                text: window.sortLabel("size", I18n.t("archive.size"))
                color: sizeArea.containsMouse ? Theme.text : Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment
                elide: Text.ElideRight

                // The files are sorted by this column when it is taken.
                MouseArea {
                    id: sizeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Archive.toggleSort("size")
                }
            }

            Text {
                Layout.preferredWidth: window.dateWidth
                text: window.sortLabel("date", I18n.t("archive.date"))
                color: dateArea.containsMouse ? Theme.text : Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment
                elide: Text.ElideRight

                // The files are sorted by this column when it is taken.
                MouseArea {
                    id: dateArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Archive.toggleSort("date")
                }
            }
        }
    }

    // The files of the archive ------------------------------------------------
    ListView {
        id: view

        anchors.top: head.bottom
        anchors.bottom: status.top
        anchors.left: parent.left
        anchors.right: parent.right
        clip: true
        model: Archive.sortedEntries
        boundsBehavior: Flickable.StopAtBounds
        // The keys of the list work while the archive is open.
        focus: Archive.opened
        activeFocusOnTab: true
        // The archive has no files, it says so.
        visible: Archive.sortedEntries.length > 0

        Keys.onPressed: (event) => {
            var ctrl = (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier)) !== 0;
            var handled = true;
            if (event.key === Qt.Key_Up) {
                window.moveCurrent(-1);
            } else if (event.key === Qt.Key_Down) {
                window.moveCurrent(1);
            } else if (event.key === Qt.Key_Home) {
                window.moveCurrent(-Math.max(0, view.currentIndex));
            } else if (event.key === Qt.Key_End) {
                window.moveCurrent(Archive.sortedEntries.length - 1
                                    - Math.max(0, view.currentIndex));
            } else if (event.key === Qt.Key_PageUp) {
                window.moveCurrent(-window.pageRows);
            } else if (event.key === Qt.Key_PageDown) {
                window.moveCurrent(window.pageRows);
            } else if (event.key === Qt.Key_Space) {
                if (view.currentIndex < 0 && Archive.sortedEntries.length > 0)
                    view.currentIndex = 0;
                var current = Archive.sortedEntries[view.currentIndex];
                if (current)
                    Archive.toggleSelect(current.name);
            } else if (event.key === Qt.Key_A && ctrl) {
                // Ctrl+Shift+A lets every file go, as the views of the files do.
                if (event.modifiers & Qt.ShiftModifier)
                    Archive.clearSelection();
                else
                    Archive.selectAll();
            } else if (event.key === Qt.Key_Escape) {
                if (Archive.filter.length > 0) {
                    Archive.filter = "";
                } else {
                    Archive.clearSelection();
                }
            } else if (event.key === Qt.Key_F2) {
                if (Archive.selected.length === 1)
                    window.beginRename();
            } else if (event.key === Qt.Key_Delete) {
                if (Archive.selected.length > 0)
                    window.beginDelete();
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (Archive.selected.length > 0)
                    Archive.extractSelected();
            } else {
                handled = false;
            }
            if (handled)
                event.accepted = true;
        }

        delegate: Item {
            id: row

            required property var modelData
            required property int index

            readonly property string cleanName: window.cleanName(row.modelData.name, row.modelData.dir)
            readonly property string parentPath: window.parentPath(row.modelData.name, row.modelData.dir)
            readonly property string shownName: window.shortName(row.modelData.name, row.modelData.dir)
            readonly property int depth: window.depthOf(row.modelData.name, row.modelData.dir)

            width: view.width
            height: window.rowHeight

            Rectangle {
                anchors.fill: parent
                visible: row.index % 2 === 1
                color: Theme.surfaceAlt
            }

            // The file under the mouse is marked, so that the eye finds it.
            Rectangle {
                anchors.fill: parent
                visible: rowMouse.containsMouse
                         && !Archive.isSelected(row.modelData.name)
                color: Theme.surfaceHover
            }

            // The files that are chosen are marked.
            Rectangle {
                anchors.fill: parent
                visible: Archive.isSelected(row.modelData.name)
                color: Theme.selection
            }

            // The file where the keys stand has a line around it while the
            // list holds the keys.
            Rectangle {
                anchors.fill: parent
                visible: view.activeFocus && row.index === view.currentIndex
                color: "transparent"
                border.width: 1
                border.color: Theme.accent
                z: 2
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spacing
                anchors.rightMargin: Theme.spacing
                spacing: Theme.spacing
                LayoutMirroring.enabled: I18n.rtl

                // Deeper entries stand further in, so the folders of
                // the archive can be read as a tree.
                Item {
                    Layout.preferredWidth: row.depth * Math.round(Theme.fontSize * 1.25)
                    Layout.fillHeight: true
                }

                Icon {
                    Layout.preferredWidth: Config.archiveIconSize
                    Layout.preferredHeight: Config.archiveIconSize
                    source: Archive.iconFor(row.modelData)
                }

                // The name itself stands in full, the folder it lies in
                // stands dimmer before it, so two files of the same name
                // in different folders can still be told apart and the
                // eye rests on the name.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        visible: row.parentPath.length > 0
                        Layout.maximumWidth: Math.round(row.width * 0.45)
                        text: row.parentPath + "/"
                        color: Archive.isSelected(row.modelData.name)
                            ? Theme.selectionText : Theme.textFaint
                        font.pixelSize: Theme.fontSize
                        elide: Text.ElideLeft
                        horizontalAlignment: I18n.alignment
                    }

                    Text {
                        Layout.fillWidth: true
                        text: row.shownName
                        color: Archive.isSelected(row.modelData.name)
                            ? Theme.selectionText : Theme.text
                        font.pixelSize: Theme.fontSize
                        font.bold: row.modelData.dir
                        elide: Text.ElideMiddle
                        horizontalAlignment: I18n.alignment
                    }
                }

                Text {
                    Layout.preferredWidth: window.sizeWidth
                    // A folder tells how many entries lie under it, as
                    // the window counts the archive as a whole.
                    text: row.modelData.dir
                        ? I18n.t("archive.items", window.folderCounts[row.cleanName] || 0)
                        : Format.size(row.modelData.size)
                    color: Archive.isSelected(row.modelData.name)
                        ? Theme.selectionText : Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }

                Text {
                    Layout.preferredWidth: window.dateWidth
                    text: row.modelData.date ? row.modelData.date : ""
                    color: Archive.isSelected(row.modelData.name)
                        ? Theme.selectionText : Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }
            }

            // The file is chosen when it is taken, with the ways of the
            // views of the files.
            // The row carries its chosen entries out of the window as an
            // archive drag, so that a drop into a folder unpacks them there.
            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                property bool archiveEntryDrag: true
                property int pressButton: Qt.NoButton
                property real pressX: 0
                property real pressY: 0
                property bool dragged: false

                onPressed: (mouse) => {
                    pressX = mouse.x;
                    pressY = mouse.y;
                    pressButton = mouse.button;
                    dragged = false;
                }
                onPositionChanged: (mouse) => {
                    if (pressed && pressButton === Qt.LeftButton
                            && (Math.abs(mouse.x - pressX) > 6
                                || Math.abs(mouse.y - pressY) > 6))
                        dragged = true;
                }
                onReleased: pressButton = Qt.NoButton
                Drag.active: pressed && pressButton === Qt.LeftButton && dragged
                Drag.mimeData: Archive.dragMimeData(row.modelData.name)
                Drag.imageSource: Archive.iconFor(row.modelData)
                Drag.dragType: Drag.Automatic
                Drag.supportedActions: Qt.CopyAction
                onClicked: (event) => {
                    if (dragged) {
                        dragged = false;
                        return;
                    }
                    window.chooseRow(row.index, event.modifiers);
                }
            }
        }
    }

    // A ring turns while the archive is read.
    Spinner {
        anchors.centerIn: view
        visible: Archive.busy && Archive.entries.length === 0
    }

    // The archive has no files, it says so.
    Text {
        anchors.centerIn: view
        visible: Archive.opened && !Archive.busy && Archive.entries.length === 0
                 && Archive.errorText.length === 0
        text: I18n.t("archive.empty")
        color: Theme.textDim
        font.pixelSize: Theme.fontSize
    }

    // No file holds the words of the filter.
    Text {
        anchors.centerIn: view
        width: Math.max(40, view.width - Theme.spacingLarge * 4)
        visible: Archive.opened && !Archive.busy && Archive.entries.length > 0
                 && Archive.sortedEntries.length === 0
        text: I18n.t("archive.noMatch")
        color: Theme.textDim
        font.pixelSize: Theme.fontSize
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
    }

    // The archive cannot be read, it says so.
    Text {
        anchors.centerIn: view
        width: Math.max(40, view.width - Theme.spacingLarge * 4)
        visible: Archive.errorText.length > 0
        text: Archive.errorText
        color: Theme.danger
        font.pixelSize: Theme.fontSize
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
    }

    // The picture of a work floats above the state bar. The words of the
    // work come when the mouse rests on it.
    Row {
        id: transferBarRow
        anchors.bottom: status.top
        anchors.right: parent.right
        anchors.rightMargin: Theme.spacing
        anchors.bottomMargin: Theme.spacingSmall
        spacing: Theme.spacingSmall

        TransferBar {
            localWork: true
            width: visible ? implicitWidth : 0
            height: implicitHeight
        }

        TransferBar {
            localWork: false
            width: visible ? implicitWidth : 0
            height: implicitHeight
        }
    }

    // The state bar ------------------------------------------------------------
    Rectangle {
        id: status
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: Config.statusBarHeight
        color: Theme.bgAlt

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Text {
                text: I18n.t("archive.items", Archive.filter.length > 0
                    ? Archive.sortedEntries.length : Archive.count)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            // How many files are chosen, and how big they are together.
            Text {
                visible: Archive.selected.length > 0
                text: I18n.t("archive.selected", Archive.selected.length)
                      + (Archive.selectedSize > 0
                          ? " \u00b7 " + Format.size(Archive.selectedSize) : "")
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                text: I18n.t("archive.totalSize", Format.size(Archive.size))
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            Item {
                Layout.fillWidth: true
            }

            Text {
                text: Archive.kind.length > 0 ? Archive.kind.toUpperCase() : ""
                color: Theme.textFaint
                font.pixelSize: Config.statusBarFontSize - 1
                font.family: Theme.monoFamily
                Layout.alignment: Qt.AlignVCenter
            }
        }
    }

    // Files and folders dropped on the window are put into the open archive.
    DropArea {
        id: archiveDrop
        anchors.fill: parent
        enabled: Archive.opened && !Archive.busy && !Archive.extracting
                 && window.editMode === "" && !archiveDialogs.active
        onEntered: (drag) => {
            if (Archive.isArchiveDrag(drag)) {
                drag.accepted = false;
                return;
            }
            drag.accepted = true;
        }
        onDropped: (drop) => {
            if (Archive.isArchiveDrag(drop))
                return;
            var paths = Fs.dropPaths(drop);
            if (paths.length > 0 && Archive.opened
                    && !Archive.busy && !Archive.extracting)
                Archive.addPaths(paths);
        }
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 2
        z: 700
        visible: archiveDrop.containsDrag
        color: Theme.accent
        opacity: 0.12
        border.width: 2
        border.color: Theme.accent
        radius: Theme.radiusSmall
    }

    // The question for renaming or deleting an entry inside the archive.
    Rectangle {
        id: editOverlay
        anchors.fill: parent
        z: 790
        visible: window.editMode !== ""
        color: "#80000000"
        focus: window.editMode === "delete"

        Keys.onEscapePressed: (event) => {
            window.cancelEdit();
            event.accepted = true;
        }
        Keys.onReturnPressed: (event) => {
            window.confirmEdit();
            event.accepted = true;
        }
        Keys.onEnterPressed: (event) => {
            window.confirmEdit();
            event.accepted = true;
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.AllButtons
            onWheel: (wheel) => wheel.accepted = true
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(380, window.width - Theme.spacingLarge * 2)
            height: editColumn.implicitHeight + Theme.spacingLarge * 2
            radius: Theme.radius
            color: Theme.bgAlt
            border.width: 1
            border.color: Theme.border

            ColumnLayout {
                id: editColumn
                anchors.fill: parent
                anchors.margins: Theme.spacingLarge
                spacing: Theme.spacing

                Text {
                    Layout.fillWidth: true
                    text: window.editMode === "rename" ? "Rename item" : "Delete item"
                    color: Theme.text
                    font.pixelSize: Theme.fontSize
                    font.bold: true
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }

                AppInput {
                    id: renameInput
                    Layout.fillWidth: true
                    visible: window.editMode === "rename"
                    placeholder: "Name"
                    text: window.editValue
                    onEdited: (value) => {
                        window.editValue = value;
                        window.editError = "";
                    }
                    onAccepted: window.confirmEdit()
                }

                Text {
                    Layout.fillWidth: true
                    visible: window.editMode === "delete"
                    text: window.editMode === "delete"
                        ? "Delete " + (Archive.selected.length === 1
                            ? "\"" + window.cleanName(Archive.selected[0],
                                String(Archive.selected[0]).endsWith("/")) + "\""
                            : Archive.selected.length + " items")
                            + " from the archive? This cannot be undone."
                        : ""
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    wrapMode: Text.Wrap
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.fillWidth: true
                    visible: window.editError.length > 0
                    text: window.editError
                    color: Theme.danger
                    font.pixelSize: Theme.fontSizeSmall
                    wrapMode: Text.Wrap
                    horizontalAlignment: I18n.alignment
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingSmall
                    Item { Layout.fillWidth: true }

                    AppButton {
                        icon: "close"
                        caption: "Cancel"
                        buttonSize: Theme.toolbarIconSize
                        onClicked: window.cancelEdit()
                    }

                    AppButton {
                        icon: window.editMode === "rename" ? "check" : "trash"
                        caption: window.editMode === "rename" ? "Rename" : "Delete"
                        buttonSize: Theme.toolbarIconSize
                        onClicked: window.confirmEdit()
                    }
                }
            }
        }
    }

    // Ctrl+F goes to the filter, as in the views of the files.
    Shortcut {
        sequence: "Ctrl+F"
        onActivated: filterInput.focusInput()
    }

    // The field shows what the archive shows, even when the filter is let go
    // from the keys of the list.
    Connections {
        target: Archive

        function onFilterChanged() {
            if (filterInput.text !== Archive.filter)
                filterInput.setValue(Archive.filter);
            window.anchorIndex = -1;
            view.currentIndex = -1;
            view.positionViewAtBeginning();
        }

        function onSortKeyChanged() {
            window.anchorIndex = -1;
        }

        function onSortAscendingChanged() {
            window.anchorIndex = -1;
        }

        function onOpenedChanged() {
            window.editMode = "";
            window.editTargetName = "";
            window.editValue = "";
            window.editError = "";
            if (Archive.opened) {
                view.currentIndex = Archive.sortedEntries.length > 0 ? 0 : -1;
                Qt.callLater(function () { view.forceActiveFocus(); });
            } else {
                archiveDialogs.close();
            }
        }
    }

    // The note that tells what has happened.
    Toast {
        id: toast
    }

    Connections {
        target: Fs
        function onNotice(text) {
            toast.show(text, false);
        }
        function onError(text) {
            toast.show(text, true);
        }
    }

    Connections {
        target: Archive
        function onPasswordRequired(origin) {
            if (origin === "archive")
                archiveDialogs.showPassword(origin);
        }
        function onOverwriteRequired(origin) {
            if (origin === "archive") {
                var job = Archive.overwriteJobs[origin];
                if (job)
                    archiveDialogs.showOverwrite("extract", [job.path],
                        job.dest || Fs.parentDirOf(job.path),
                        job.conflicts || [], origin);
            }
        }
    }

    // The password question of the archive window is asked in the window
    // that shows the locked archive.
    Dialogs {
        id: archiveDialogs
        anchors.fill: parent
        z: 800
        focusBack: view
    }

    // Escape closes the question that is open in this window.
    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        enabled: archiveDialogs.active
        onActivated: archiveDialogs.close()
    }

    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        enabled: window.editMode !== "" && !archiveDialogs.active
        onActivated: window.cancelEdit()
    }
}
