import QtQuick
import QtQuick.Controls
import "../lib"

// Details view: one rich row per entry with as many columns as fit.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    // A row was clicked, the tree beside the view can use it to know where
    // the keys belong.
    signal interacted()

    readonly property real scale: Config.viewScale
    readonly property int gap: Config.detailsSpacing
    readonly property int iconWidth: Math.round(Theme.iconSize * 0.85 * scale)
    // The text is drawn with the size from the settings, the zoom of the
    // view only makes the icons bigger or smaller.
    readonly property int fontSize: Config.detailsFontSize
    // A row is at least as tall as the text that stands in it.
    readonly property int rowHeight: Math.max(Math.round((Theme.rowHeight + 6) * scale), mode.fontSize + 8, 40)

    // The columns that are shown, a file type brings its own columns.
    readonly property var visibleColumns: {
        var columns = Config.columnsForFilter();
        var out = [];
        for (var i = 0; i < columns.length; i++) {
            if (columns[i].key !== "created" && columns[i].key !== "modified")
                out.push(columns[i]);
        }
        for (var j = 0; j < columns.length; j++) {
            if (columns[j].key === "created" || columns[j].key === "modified")
                out.push(columns[j]);
        }
        // When searching, show a location column so the user can see where
        // each result lives (results may come from different sub-directories).
        if (Fs.searchText.trim().length > 0) {
            var locationColumn = Config.detailColumn("location");
            if (locationColumn && out.indexOf(locationColumn) === -1)
                out.splice(1, 0, locationColumn);
        }
        return out;
    }

    // Column keys and sort keys do not fully agree: the date columns are
    // called modified/created, the sort uses mtime/ctime.
    function sortKeyForColumn(key) {
        if (key === "modified")
            return "mtime";
        if (key === "created")
            return "ctime";
        return key;
    }

    function toggleSort(key) {
        var sortKey = sortKeyForColumn(key);
        if (Config.sortKey === sortKey)
            Config.sortOrder = Config.sortOrder === "asc" ? "desc" : "asc";
        else
            Config.sortKey = sortKey;
        Fs.applyFilter();
    }

    // An arrow that marks the column which is sorted, direction included.
    function sortIndicator() {
        if (!Config.sortOrder || Config.sortOrder === "asc")
            return "▲";
        return "▼";
    }

    Measure {
        id: columnMeasure
        pixelSize: mode.fontSize
    }

    // Measured widths for each visible column based on content (header + all entries).
    // Only the first 200 entries are measured; measuring thousands of search
    // results would freeze the UI. Column widths are capped at 2x the catalog width.
    readonly property var columnWidths: {
        var out = [];
        var measureCount = Math.min(Fs.visible.length, 200);
        for (var i = 0; i < visibleColumns.length; i++) {
            var key = visibleColumns[i].key;
            var label = I18n.t(visibleColumns[i].label);
            var maxWidth = columnMeasure.measureText(label, false) + 12;
            for (var j = 0; j < measureCount; j++) {
                var value = mode.columnValue(key, Fs.visible[j]);
                var w = columnMeasure.measureText(value, mode.monoColumn(key));
                if (w > maxWidth)
                    maxWidth = w;
            }
            maxWidth = Math.ceil(maxWidth + 12);
            var catalogWidth = visibleColumns[i].width;
            maxWidth = Math.min(Math.max(maxWidth, 40), catalogWidth * 2);
            out.push(maxWidth);
        }
        return out;
    }

    readonly property int columnsWidth: {
        var width = 0;
        for (var i = 0; i < mode.columnWidths.length; i++)
            width += mode.columnWidths[i];
        if (mode.columnWidths.length > 1)
            width += (mode.columnWidths.length - 1) * 12;
        return width;
    }

    readonly property int minimumContentWidth: 12 + iconWidth + 10 + 220 + 14
        + columnsWidth + 20

    // The width of the column that stands at the edge of the view, the wheel
    // scrolls to the side by it. The table has the name in the middle and
    // the fields at the far end.
    readonly property int columnWidth: {
        var content = Math.max(width, mode.minimumContentWidth);
        var fields = mode.columnsWidth;
        var x = list.contentX;
        // The fields stand at the far end of the table.
        var fieldsStart = I18n.rtl ? 20 : content - 20 - fields;
        if (x >= fieldsStart) {
            // Inside the fields: the width of the field at the edge.
            var offset = x - fieldsStart;
            for (var i = 0; i < mode.columnWidths.length; i++) {
                if (offset < mode.columnWidths[i])
                    return mode.columnWidths[i];
                offset -= mode.columnWidths[i] + gap;
            }
            return mode.columnWidths.length > 0
                ? mode.columnWidths[mode.columnWidths.length - 1] : 120;
        }
        // The name in the middle of the table.
        var nameLeft = I18n.rtl ? 20 + fields + 14 : 12 + mode.iconWidth + 10;
        var nameRight = I18n.rtl ? content - 12 - mode.iconWidth - 10 : fieldsStart - 14;
        return Math.max(120, nameRight - nameLeft);
    }

    // Scroll the content with the wheel. When the details are shown in
    // columns next to each other the wheel scrolls to the side, otherwise it
    // scrolls down. When the wanted axis cannot scroll, the other one is
    // used, so that the wheel never gets stuck.
    // One notch moves as many rows or columns as the setting says.
    function scrollWheel(event) {
        return Scroll.flick(list, Config.detailsScrollDirection === "horizontal", event,
            mode.rowHeight, mode.columnWidth);
    }

    // In a right to left language the columns of a row stand from right to
    // left, so a view that is too narrow has to start at the right end.
    property bool userScrolled: false

    function syncRtlScroll() {
        if (!I18n.rtl || mode.userScrolled)
            return;
        var maxX = Math.max(0, list.contentWidth - list.width);
        if (maxX > 0)
            list.contentX = maxX;
    }

    // A new folder starts at the right again.
    Connections {
        target: Fs
        function onPathChanged() {
            mode.userScrolled = false;
            mode.syncRtlScroll();
        }
    }

    // Ctrl + wheel makes the entries bigger or smaller.
    function zoom(delta) {
        var scale = Config.viewScale + (delta > 0 ? 0.1 : -0.1);
        Config.viewScale = Math.max(0.6, Math.min(2.4, Math.round(scale * 100) / 100));
    }

    // Scroll to the entry at the given index in Fs.visible.
    function scrollToIndex(index) {
        // Only scroll when the row is not on the page: a click that moves
        // the list would pull the row out from under the cursor and the
        // second click of a double click would no longer belong to it.
        var item = list.itemAtIndex(index);
        if (item) {
            var pos = item.mapToItem(list, 0, 0);
            if (pos.x < list.width && pos.x + item.width > 0
                    && pos.y < list.height && pos.y + item.height > 0)
                return;
        }
        list.positionViewAtIndex(index, ListView.Center);
    }

    // Bring the given entry into view after it has been selected. Deferred by
    // one event loop iteration so the view has finalized its layout before
    // scrolling; calling positionViewAtIndex synchronously inside a click
    // handler is ignored by the flickable.
    function scrollToEntry(entry) {
        var visible = Fs.visible;
        for (var i = 0; i < visible.length; i++) {
            if (visible[i].path === entry.path) {
                mode.scrollPendingIndex = i;
                scrollTimer.restart();
                return;
            }
        }
    }

    Timer {
        id: scrollTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (mode.scrollPendingIndex >= 0)
                mode.scrollToIndex(mode.scrollPendingIndex);
        }
    }

    property int scrollPendingIndex: -1

    // Arrow key navigation within the visible entries.
    function handleKey(key) {
        var visible = Fs.visible;
        if (visible.length === 0)
            return false;
        var idx = -1;
        for (var i = 0; i < visible.length; i++) {
            if (Fs.isSelected(visible[i].path)) { idx = i; break; }
        }
        if (idx === -1)
            idx = 0;
        var page = Math.max(1, Math.floor(mode.height / mode.rowHeight) - 1);
        if (key === Qt.Key_Up)
            idx = Math.max(0, idx - 1);
        else if (key === Qt.Key_Down)
            idx = Math.min(visible.length - 1, idx + 1);
        else if (key === Qt.Key_PageUp)
            idx = Math.max(0, idx - page);
        else if (key === Qt.Key_PageDown)
            idx = Math.min(visible.length - 1, idx + page);
        else if (key === Qt.Key_Home)
            idx = 0;
        else if (key === Qt.Key_End)
            idx = visible.length - 1;
        else
            return false;
        Fs.selectOnly(visible[idx].path);
        scrollToIndex(idx);
        return true;
    }

    // Value of a column for one entry.
    function columnValue(key, entry) {
        switch (key) {
        case "size":
            return entry.dir ? "—" : Format.size(entry.size);
        case "location":
            // Show the parent directory of the entry (its location on disk),
            // for folders as well as files. parentOf() returns "/" for the
            // root instead of an empty string.
            return Fs.parentOf(entry.path);
        case "type":
            return entry.dir ? I18n.t("column.folder")
                : (entry.ext.length > 0 ? entry.ext.toUpperCase() : I18n.t("column.file"));
        case "dimensions":
            return entry.dir ? "—" : Format.dimensions(entry);
        case "width":
            return entry.dir || !entry.width ? "—" : entry.width + " px";
        case "height":
            return entry.dir || !entry.height ? "—" : entry.height + " px";
        case "bitrate":
            return entry.dir ? "—" : Format.bitrate(entry.bitrate);
        case "duration":
            return entry.dir ? "—" : Format.duration(entry.duration);
        case "modified":
            return Format.dateTime(entry.mtime);
        case "created":
            return Format.dateTime(entry.ctime);
        case "perms":
            return entry.mode;
        }
        return "";
    }

    // The columns that hold a number are written in the fixed width font.
    function monoColumn(key) {
        return key === "size" || key === "perms" || key === "dimensions" || key === "width"
            || key === "height" || key === "bitrate" || key === "duration";
    }

    // The path line is only shown on wide windows.
    readonly property bool showPath: width > 1240

    Rectangle {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 26
        color: Theme.bgAlt

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }

        Flickable {
            anchors.fill: parent
            clip: true
            contentWidth: Math.max(width, mode.minimumContentWidth)
            contentHeight: height
            boundsBehavior: Flickable.StopAtBounds
            contentX: list.contentX
            // The header follows the list, it is not scrolled on its own.
            interactive: false

            Item {
                width: Math.max(header.width, mode.minimumContentWidth)
                height: header.height

                MouseArea {
                    id: nameHeader
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.right: I18n.rtl ? parent.right : undefined
                    anchors.leftMargin: I18n.rtl ? 0 : 34
                    anchors.rightMargin: I18n.rtl ? 34 : 0
                    // Without a width the area collapses to zero pixels: it
                    // must span the free space before the column headers.
                    width: parent.width - 34 - 12 - headerColumns.width
                    height: header.height
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mode.toggleSort("name")

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        text: (Config.sortKey === "name"
                               ? mode.sortIndicator() + " " : "")
                              + I18n.t("column.name")
                        color: Config.sortKey === "name" ? Theme.textDim : Theme.textFaint
                        font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                        horizontalAlignment: I18n.alignment
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    }
                }

                Row {
                    id: headerColumns
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.leftMargin: I18n.rtl ? 20 : 0
                    anchors.rightMargin: I18n.rtl ? 0 : 20
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: gap
                    LayoutMirroring.enabled: I18n.rtl

                    Repeater {
                        model: mode.visibleColumns

                        delegate: Item {
                            required property var modelData
                            required property int index
                            width: mode.columnWidths[index]
                            height: header.height

                            Text {
                                anchors.left: I18n.rtl ? undefined : parent.left
                                anchors.right: I18n.rtl ? parent.right : undefined
                                anchors.leftMargin: I18n.rtl ? 0 : 6
                                anchors.rightMargin: I18n.rtl ? 6 : 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: (Config.sortKey === mode.sortKeyForColumn(modelData.key)
                                       ? mode.sortIndicator() + " " : "")
                                      + I18n.t(modelData.label)
                                color: Config.sortKey === mode.sortKeyForColumn(modelData.key)
                                       ? Theme.textDim : Theme.textFaint
                                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                                horizontalAlignment: I18n.alignment
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mode.toggleSort(modelData.key)
                            }
                        }
                    }
                }
            }
        }
    }

    ListView {
        id: list
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        model: Fs.visible
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.HorizontalAndVerticalFlick
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
        contentWidth: Math.max(width, mode.minimumContentWidth)
        // The columns of a right to left language start at the right end.
        onContentWidthChanged: mode.syncRtlScroll()
        onWidthChanged: mode.syncRtlScroll()
        spacing: gap

        // Ctrl + wheel changes the size of the entries.
        WheelHandler {
            acceptedModifiers: Qt.ControlModifier
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                // The helper knows whether the system scrolls the other way
                // round, a positive step is a wheel that was turned up.
                var delta = Scroll.axisDelta(event, "y");
                if (delta === 0)
                    return;
                mode.zoom(delta);
                event.accepted = true;
            }
        }

        // The wheel scrolls the content. It is handled here and not by the
        // ListView, because a horizontal layout has to scroll sideways.
        WheelHandler {
            acceptedModifiers: Qt.NoModifier
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                if (mode.scrollWheel(event))
                    mode.userScrolled = true;
                // The view has the wheel, the flickable must not scroll on
                // its own.
                if (Scroll.hasWheel(event))
                    event.accepted = true;
            }
        }

        delegate: Rectangle {
            id: row
            required property int index
            required property var modelData
            color: "transparent"

            width: list.contentWidth
            height: mode.rowHeight

            readonly property bool selected: Fs.isSelected(modelData.path)

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 4
                anchors.rightMargin: 4
                radius: Theme.radiusSmall
                color: parent.selected ? Theme.selection : (rowMouse.containsMouse ? Theme.surfaceHover : "transparent")
            }

            Icon {
                id: entryIcon
                anchors.left: I18n.rtl ? undefined : parent.left
                anchors.right: I18n.rtl ? parent.right : undefined
                anchors.leftMargin: I18n.rtl ? 0 : 12
                anchors.rightMargin: I18n.rtl ? 12 : 0
                anchors.verticalCenter: parent.verticalCenter
                width: mode.iconWidth
                height: width
                iconSize: width
                source: Icons.forEntry(modelData)
            }

            Column {
                anchors.left: I18n.rtl ? rowColumns.right : entryIcon.right
                anchors.right: I18n.rtl ? entryIcon.left : rowColumns.left
                anchors.leftMargin: I18n.rtl ? 14 : 10
                anchors.rightMargin: I18n.rtl ? 10 : 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: gap

                Text {
                    width: parent.width
                    text: Format.fileName(modelData)
                    color: parent.parent.selected ? Theme.selectionText : Theme.text
                    font.pixelSize: mode.fontSize
                    font.bold: modelData.dir
                    horizontalAlignment: Format.fileNameAlignment(modelData, I18n.alignment)
                    elide: Text.ElideMiddle
                }

                Text {
                    width: parent.width
                    visible: mode.showPath || (modelData.link && modelData.target.length > 0)
                    text: modelData.link && modelData.target.length > 0
                        ? (I18n.rtl ? "← " : "→ ") + modelData.target
                        : modelData.path
                    color: parent.parent.selected ? Theme.selectionText : Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.family: Theme.monoFamily
                    elide: Text.ElideMiddle
                }
            }

            Row {
                id: rowColumns
                anchors.left: I18n.rtl ? parent.left : undefined
                anchors.right: I18n.rtl ? undefined : parent.right
                anchors.leftMargin: I18n.rtl ? 20 : 0
                anchors.rightMargin: I18n.rtl ? 0 : 20
                anchors.verticalCenter: parent.verticalCenter
                spacing: gap
                LayoutMirroring.enabled: I18n.rtl

                Repeater {
                    model: mode.visibleColumns

                        delegate: Text {
                            required property var modelData
                            required property int index
                            width: mode.columnWidths[index]
                            horizontalAlignment: I18n.alignment
                            text: mode.columnValue(modelData.key, row.modelData)
                            color: row.selected ? Theme.selectionText : Theme.textDim
                            font.pixelSize: mode.fontSize
                            font.family: mode.monoColumn(modelData.key) ? Theme.monoFamily : ""
                            // Date columns (modified, created) must not be trimmed:
                            // full dates and times need to stay readable.
                            elide: modelData.key === "modified" || modelData.key === "created"
                                ? Text.ElideNone : Text.ElideMiddle
                        }
                }
            }

            // Drop target: only folder rows accept drops. Dropping moves the
            // selected entries into this folder (Ctrl held = copy).
            DropArea {
                anchors.fill: parent
                enabled: modelData.dir
                onEntered: (drag) => { drag.accepted = true }
                onDropped: (drop) => {
                    // Read dragged file paths from MIME data. mimeData may be
                    // exposed as a callable method (Qt Quick) or as a property
                    // object depending on the Quickshell/Qt version.
                    var md = drop.mimeData;
                    if (typeof md === "function")
                        md = md();
                    var paths = [];
                    if (md) {
                        var text = "";
                        if (typeof md.data === "function")
                            text = md.data("text/uri-list") || md.data("text/plain") || "";
                        else if (md["text/uri-list"])
                            text = md["text/uri-list"] || "";
                        else if (md["text/plain"])
                            text = md["text/plain"] || "";
                        if (text)
                            paths = text.split("\n")
                                .map(function (p) { return p.replace(/\r+$/, ""); })
                                .filter(function (p) { return p.length > 0; })
                                .map(function (p) {
                                    if (p.indexOf("file://") !== 0)
                                        return p;
                                    var uri = p.substring(7);
                                    var slash = uri.indexOf("/");
                                    if (slash < 0)
                                        return "";
                                    try { return decodeURIComponent(uri.substring(slash)); }
                                    catch (e) { return uri.substring(slash); }
                                })
                                .filter(function (p) { return p.length > 0; });
                    }
                    var copy = !!(drop.modifiers & Qt.ControlModifier);
                    Fs.dropOnTarget(paths, modelData.path, copy);
                }
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                // Drag & drop: carry the selected entries so they can be
                // dropped onto a folder row to move (or Ctrl+copy) them.
                // Drag is left-button only so right-click always fires
                // onClicked and opens the context menu.
                property int pressButton: Qt.NoButton
                property real pressX: 0
                property real pressY: 0
                onPressed: (mouse) => { pressX = mouse.x; pressY = mouse.y; pressButton = mouse.button }
                onReleased: pressButton = Qt.NoButton
                Drag.active: pressed && Fs.selected.length > 0 && pressButton === Qt.LeftButton
                    && (Math.abs(mouseX - pressX) > 6 || Math.abs(mouseY - pressY) > 6)
                Drag.mimeData: {
                    "text/plain": Fs.selected.join("\n"),
                    "text/uri-list": Fs.selected.map(Format.fileUrl).join("\n"),
                    "application/x-batik-files": Fs.selected
                }
                Drag.dragType: Drag.Automatic
                onClicked: (m) => {
                    interacted();
                    if (m.button === Qt.RightButton) {
                        // Keep a multi selection when the right click lands on
                        // one of the selected entries.
                        if (!Fs.isSelected(modelData.path))
                            Fs.selectOnly(modelData.path);
                        mode.contextMenuRequested(modelData, mapToItem(null, m.x, m.y));
                        return;
                    }
                    if (m.modifiers & Qt.ControlModifier)
                        Fs.toggleSelection(modelData.path);
                    else if (m.modifiers & Qt.ShiftModifier)
                        Fs.selectRange(modelData.path);
                    else
                        Fs.selectOnly(modelData.path);
                    scrollToEntry(modelData);
                    mode.interacted();
                }
                onDoubleClicked: {
                    // A picture opens in the photo viewer of the file
                    // manager, a video in the player of the file manager,
                    // every other file with the program of the desktop.
                    if (Photos.isImage(modelData))
                        Photos.open(modelData, "view");
                    else if (Videos.isVideo(modelData))
                        Videos.open(modelData);
                    else if (Audios.isAudio(modelData))
                        Audios.open(modelData);
                    else
                        Fs.openEntry(modelData);
                }
            }
        }

        ScrollBar.horizontal: ScrollBar {
            policy: Config.detailsScrollDirection === "vertical" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
            implicitHeight: 12
            contentItem: Rectangle {
                implicitWidth: 6
                implicitHeight: 6
                radius: 3
                color: parent.pressed ? Theme.textDim : Theme.textFaint
                opacity: 0.7
            }
            background: Rectangle {
                color: "transparent"
            }
        }
        ScrollBar.vertical: ScrollBar {
            policy: Config.detailsScrollDirection === "horizontal" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
            implicitWidth: 12
            contentItem: Rectangle {
                implicitWidth: 6
                implicitHeight: 6
                radius: 3
                color: parent.pressed ? Theme.textDim : Theme.textFaint
                opacity: 0.7
            }
            background: Rectangle {
                color: "transparent"
            }
        }
    }
}
