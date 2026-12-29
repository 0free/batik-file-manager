import QtQuick
import QtQuick.Controls
import "../lib"

// Details view: one rich row per entry with as many columns as fit.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    // The mouse rests on an entry, its information is wanted.
    signal hoverRequested(var entry, var point)
    // The mouse moves over the entry that is told about.
    signal hoverMoved(var point)
    // The mouse leaves the entry.
    signal hoverEnded()

    // A row was clicked, the tree beside the view can use it to know where
    // the keys belong.
    signal interacted()

    readonly property real viewZoom: Config.viewScale
    readonly property int gap: Config.detailsSpacing
    readonly property int iconWidth: Math.round(Theme.fileIconSize * 0.85 * viewZoom)
    // The text is drawn with the size from the settings, the zoom of the
    // view only makes the icons bigger or smaller.
    readonly property int fontSize: Config.detailsFontSize
    // A row is at least as tall as the text that stands in it. Only a link
    // has a second line, the place of the file is not written under the
    // name any more.
    readonly property int rowHeight: Math.max(Math.round(Theme.rowHeight * viewZoom), mode.fontSize + 8, 40)

    // The menu of a column of the header asks for the key of the column
    // and the place where it was opened.
    signal columnMenuRequested(var key, var point)

    // The columns that are shown, a file type brings its own columns.
    readonly property var visibleColumns: {
        var out = Config.columnsForFilter();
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
        return Config.detailSortKey(key);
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

    // The room that stands after the text of a column. The text begins at
    // the edge of its column, this room stands after it, so that the values
    // of two columns do not come near each other.
    readonly property int columnSlack: 12

    // Measured widths for each visible column based on content (header + all entries).
    // Only the first 200 entries are measured; measuring thousands of search
    // results would freeze the UI. A column is as wide as its content needs.
    readonly property var columnWidths: {
        var out = [];
        var content = [];
        var measureCount = Math.min(Fs.visible.length, 200);
        for (var i = 0; i < visibleColumns.length; i++) {
            var key = visibleColumns[i].key;
            var label = I18n.t(visibleColumns[i].label);
            var maxWidth = columnMeasure.measureText(label, false);
            for (var j = 0; j < measureCount; j++) {
                var value = mode.columnValue(key, Fs.visible[j]);
                // The numbers and the dates are drawn with a font of their
                // own, they are measured with it as well.
                var w = mode.monoColumn(key)
                    ? columnMeasure.measureMono(value)
                    : columnMeasure.measureText(value, false);
                if (w > maxWidth)
                    maxWidth = w;
            }
            content.push(Math.ceil(maxWidth));
        }
        // The two date columns hold the same kind of text: they are as wide
        // as the wider of the two, so that they stand in a row alike and
        // the values of one do not come near the values of the other.
        var dateWidth = 0;
        for (var k = 0; k < visibleColumns.length; k++) {
            var dateKey = visibleColumns[k].key;
            if (dateKey === "modified" || dateKey === "created") {
                if (content[k] > dateWidth)
                    dateWidth = content[k];
            }
        }
        for (var m = 0; m < content.length; m++) {
            var key2 = visibleColumns[m].key;
            var width = (key2 === "modified" || key2 === "created")
                ? dateWidth : content[m];
            out.push(Math.max(40, width + mode.columnSlack));
        }
        return out;
    }

    // The place of every column inside the block of fields. The header and
    // the rows take their place from here, so that the two cannot fall
    // apart and a label cannot wander away from its values.
    readonly property var columnOffsets: {
        var out = [];
        var x = 0;
        for (var i = 0; i < mode.columnWidths.length; i++) {
            out.push(x);
            x += mode.columnWidths[i] + gap;
        }
        return out;
    }

    // The place of a column inside the block of fields. In a right to left
    // language the columns stand the other way round.
    function columnX(index) {
        if (index < 0 || index >= mode.columnOffsets.length)
            return 0;
        if (I18n.rtl)
            return mode.columnsWidth - mode.columnOffsets[index]
                - mode.columnWidths[index];
        return mode.columnOffsets[index];
    }

    readonly property int columnsWidth: {
        var width = 0;
        for (var i = 0; i < mode.columnWidths.length; i++)
            width += mode.columnWidths[i];
        if (mode.columnWidths.length > 1)
            width += (mode.columnWidths.length - 1) * gap;
        return width;
    }

    // The width the names ask for: the column is as wide as the longest name
    // it holds, so that no name is cut off. The widths are kept by the
    // measuring item, so a new listing only measures the names it does not
    // know yet.
    readonly property int nameColumnWidth: {
        var info = columnMeasure.measure(Fs.visible);
        return Math.max(120, info.width + 8);
    }

    // The room the name column has in the window: the icon, the fields and
    // the margins stand beside it. When the longest name does not fit in
    // that room, the column is trimmed to it and the names are cut short,
    // so that the table still fits the window.
    readonly property int nameColumnRoom: Math.max(0, width - 12 - iconWidth
        - 10 - 14 - columnsWidth - 20)

    // The width the name column really gets: the room that is left in the
    // window, but never less than the width a name can still be read in.
    readonly property int nameColumn: Math.max(120,
        Math.min(nameColumnWidth, nameColumnRoom))

    readonly property int minimumContentWidth: 12 + iconWidth + 10
        + nameColumn + 14 + columnsWidth + 20

    // The width of the whole table. The header and the rows are as wide as
    // this, so that the fields stand in the same place in both of them.
    readonly property int contentWidth: Math.max(width, mode.minimumContentWidth)

    // The width of the column that stands at the edge of the view, the wheel
    // scrolls to the side by it. The table has the name in the middle and
    // the fields at the far end.
    readonly property int columnWidth: {
        var content = mode.contentWidth;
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
        return Math.max(120, mode.nameColumn);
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

    // Scroll to the side with the wheel. It is what Shift + wheel does, and
    // it is the way to reach the columns that lie beside the names when the
    // view is too narrow for them.
    function scrollSideways(event) {
        if (!event)
            return false;
        var maxX = Math.max(0, list.contentWidth - list.width);
        if (maxX <= 0)
            return false;
        var unit = mode.columnWidth > 0 ? mode.columnWidth : 120;
        // A wheel that is tilted sideways moves the content to the side it
        // points to, a wheel that is turned down moves the content to the
        // right. Both ways round are the same in a right to left language.
        var steps = Scroll.axisSteps(event, "x", unit);
        var forward = steps;
        if (steps === 0)
            forward = -Scroll.axisSteps(event, "y", unit);
        if (forward === 0)
            return false;
        // In a right to left language the content begins at the right end,
        // so the wheel turns it the other way round.
        var step = forward * unit * (I18n.rtl ? -1 : 1);
        var x = Math.max(0, Math.min(maxX, list.contentX + step));
        if (x === list.contentX)
            return false;
        list.contentX = x;
        return true;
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
        var next = Config.viewScale + (delta > 0 ? 0.1 : -0.1);
        Config.viewScale = Math.max(0.5, Math.min(2.0, Math.round(next * 100) / 100));
    }

    // The place the view is scrolled to. It is kept for the tab, so that the
    // tab comes back to the same place when it is shown again.
    function viewPosition() {
        return { "x": list.contentX, "y": list.contentY };
    }

    function setViewPosition(position) {
        if (!position)
            return;
        // The place that is put back is the place that was chosen, the
        // right-to-left start must not move it again.
        mode.userScrolled = true;
        list.contentX = isFinite(Number(position.x)) ? Number(position.x) : 0;
        list.contentY = isFinite(Number(position.y)) ? Number(position.y) : 0;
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
            // Done with it: a pending index must not fire again for
            // the next selection/folder.
            mode.scrollPendingIndex = -1;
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
            if (entry.dir)
                return I18n.t("column.folder");
            var category = Config.categoryOf(entry);
            return category ? Config.categoryLabel(category) : I18n.t("column.file");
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

    Rectangle {
        id: headerBar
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
            contentWidth: mode.contentWidth
            contentHeight: height
            boundsBehavior: Flickable.StopAtBounds
            contentX: list.contentX
            // The header follows the list, it is not scrolled on its own.
            interactive: false

            Item {
                id: headerContent
                width: mode.contentWidth
                height: headerBar.height

                MouseArea {
                    id: nameHeader
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.right: I18n.rtl ? parent.right : undefined
                    // The label stands where the names stand: beside the icon.
                    anchors.leftMargin: I18n.rtl ? 0 : 12 + mode.iconWidth + 10
                    anchors.rightMargin: I18n.rtl ? 12 + mode.iconWidth + 10 : 0
                    // Without a width the area collapses to zero pixels: it
                    // must span the free space before the column headers.
                    width: Math.max(0, parent.width - 12 - mode.iconWidth - 10
                        - 12 - mode.columnsWidth)
                    height: headerBar.height
                    cursorShape: Qt.PointingHandCursor
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: (mouse) => {
                        if (mouse.button === Qt.RightButton)
                            mode.columnMenuRequested("name", mapToItem(null, mouse.x, mouse.y));
                        else
                            mode.toggleSort("name");
                    }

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

                Item {
                    id: headerColumns
                    // The fields stand at the far end of the table, as the
                    // fields of the rows do. The place is set by hand, because
                    // the mirroring turns the anchors the other way round.
                    width: mode.columnsWidth
                    height: headerBar.height
                    x: I18n.rtl ? 20 : mode.contentWidth - 20 - mode.columnsWidth

                    Repeater {
                        model: mode.visibleColumns

                        delegate: Item {
                            required property var modelData
                            required property int index
                            x: mode.columnX(index)
                            width: mode.columnWidths[index]
                            height: headerBar.height

                            Text {
                                anchors.left: parent.left
                                anchors.right: parent.right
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
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: (mouse) => {
                                    if (mouse.button === Qt.RightButton)
                                        mode.columnMenuRequested(modelData.key,
                                            mapToItem(null, mouse.x, mouse.y));
                                    else
                                        mode.toggleSort(modelData.key);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // The place of the entries that are shown, so that the band of the
    // mouse can tell which of them lie in it.
    function entryRects() {
        var out = [];
        var items = list.contentItem.children;
        for (var j = 0; j < items.length; j++) {
            var it = items[j];
            if (!it.modelData || !it.modelData.path)
                continue;
            var spot = it.mapToItem(mode, 0, 0);
            out.push({ "path": it.modelData.path, "x": spot.x, "y": spot.y,
                "w": it.width, "h": it.height });
        }
        return out;
    }

    // The band of the mouse: the entries that lie in it are highlighted and
    // are picked out when the button is let go.
    SelectionBand {
        id: selection
        view: mode
        // While the band is drawn the view must not scroll.
        onArmedChanged: list.interactive = !armed
    }

    ListView {
        id: list
        anchors.top: headerBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        model: Fs.visible
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.HorizontalAndVerticalFlick
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
        contentWidth: mode.contentWidth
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

        // Shift + wheel scrolls to the side: the way to see the columns
        // that lie beside the names when the view is too narrow for them.
        WheelHandler {
            acceptedModifiers: Qt.ShiftModifier
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                if (mode.scrollSideways(event))
                    mode.userScrolled = true;
                // The view has the wheel, the flickable must not scroll on
                // its own.
                if (Scroll.hasWheel(event))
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

        // A click on the empty space of the view throws the selection of the
        // files away. The tap handler watches the mouse without taking the
        // press away from the view, so that the view can still be scrolled
        // with the mouse. The parent is the view itself and not its content,
        // so that the empty space below the last row belongs to it as well.
        TapHandler {
            parent: list
            onTapped: Fs.clearSelection()
        }

        // The band of the mouse may be drawn from the empty space of the view
        // as well and not only from an entry. The point handler watches the
        // mouse without taking the press away from the view: the press in the
        // empty space belongs to nobody, so the band begins at once and the
        // view stays still while it is drawn.
        PointHandler {
            id: emptySpace
            parent: list
            acceptedButtons: Qt.LeftButton

            // The place of the mouse in the view.
            function where() {
                return mode.mapFromItem(null, emptySpace.point.scenePosition.x,
                    emptySpace.point.scenePosition.y);
            }

            onActiveChanged: {
                if (active)
                    selection.press(where(), emptySpace.point.modifiers, true);
                else
                    selection.release();
            }
            onTranslationChanged: {
                if (active)
                    selection.move(where());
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
                || selection.paths[modelData.path] === true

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

            // The name column: as wide as the longest name of the folder, or
            // as wide as the room in the window when the names are longer.
            Column {
                anchors.left: I18n.rtl ? undefined : entryIcon.right
                anchors.right: I18n.rtl ? entryIcon.left : undefined
                anchors.leftMargin: I18n.rtl ? 0 : 10
                anchors.rightMargin: I18n.rtl ? 10 : 0
                width: mode.nameColumn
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

                // The place of the file is not written under its name: the
                // address bar says where the files are, and while searching
                // the column of the place says where each result lives. A
                // link still shows where it points to, that is told nowhere
                // else.
                Text {
                    width: parent.width
                    visible: modelData.link && modelData.target.length > 0
                    text: (I18n.rtl ? "← " : "→ ") + modelData.target
                    color: parent.parent.selected ? Theme.selectionText : Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.family: Theme.monoFamily
                    elide: Text.ElideMiddle
                }
            }

            Item {
                id: rowColumns
                // The fields stand at the far end of the table: on the right
                // in a left to right language, on the left in a right to left
                // one. The place is set by hand, because the mirroring turns
                // the anchors the other way round and would put the fields
                // over the names. It is the same place the header uses.
                width: mode.columnsWidth
                height: row.height
                x: I18n.rtl ? 20 : mode.contentWidth - 20 - mode.columnsWidth

                Repeater {
                    model: mode.visibleColumns

                        delegate: Text {
                            required property var modelData
                            required property int index
                            x: mode.columnX(index)
                            width: mode.columnWidths[index]
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: I18n.alignment
                            text: mode.columnValue(modelData.key, row.modelData)
                            color: row.selected ? Theme.selectionText : Theme.textDim
                            font.pixelSize: mode.fontSize
                            // The font of the application, so that the column
                            // is measured with the font the value is drawn
                            // with. An empty family would draw the value in
                            // another font, a wider one, and the column would
                            // be too narrow for it.
                            font.family: mode.monoColumn(modelData.key)
                                ? Theme.monoFamily : Qt.application.font.family
                            // The dates are never cut: the column is as wide
                            // as the date needs, and a date that is cut in
                            // the middle tells nothing.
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
                    if (Archive.extractDroppedTo(drop, modelData.path))
                        return;
                    // The paths of the dropped files and the wish of the
                    // drag: the control key means a copy.
                    var paths = Fs.dropPaths(drop);
                    var copy = Fs.dropIsCopy(drop);
                    Fs.dropOnTarget(paths, modelData.path, copy);
                }
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                // The mouse tells which entry it rests on, the information of
                // the entry comes when the mouse has stayed a moment.
                onEntered: mode.hoverRequested(modelData,
                    mapToItem(null, rowMouse.mouseX, rowMouse.mouseY))
                onPositionChanged: (mouse) => {
                    mode.hoverMoved(mapToItem(null, mouse.x, mouse.y));
                    // The band of the mouse follows the mouse.
                    selection.move(mapToItem(mode, mouse.x, mouse.y));
                }
                onExited: mode.hoverEnded()
                // Drag & drop: carry the selected entries so they can be
                // dropped onto a folder row to move (or Ctrl+copy) them.
                // Drag is left-button only so right-click always fires
                // onClicked and opens the context menu.
                property int pressButton: Qt.NoButton
                property real pressX: 0
                property real pressY: 0
                onPressed: (mouse) => {
                    pressX = mouse.x; pressY = mouse.y; pressButton = mouse.button;
                    // The keys that are held now decide whether the drag
                    // copies the files or moves them.
                    Fs.dragModifiers = mouse.modifiers;
                    // The band of the mouse begins when the button is held
                    // down on an entry.
                    if (mouse.button === Qt.LeftButton)
                        selection.press(mapToItem(mode, mouse.x, mouse.y), mouse.modifiers);
                }
                onReleased: {
                    pressButton = Qt.NoButton;
                    // The entries that lie in the band are picked out.
                    selection.release();
                }
                // The press was taken away, the band is given up.
                onCanceled: selection.cancel()
                // The files are carried out of the window as well: the drag
                // holds their addresses, so that another program can take
                // them. A file that is not picked is dragged on its own.
                Drag.active: pressed && pressButton === Qt.LeftButton && !selection.armed
                    && (Math.abs(mouseX - pressX) > 6 || Math.abs(mouseY - pressY) > 6)
                Drag.mimeData: Fs.dragMimeData(Fs.dragPaths(modelData))
                // The mark of the file follows the pointer, so that the user
                // sees what is being dragged.
                Drag.imageSource: Icons.forEntry(modelData)
                Drag.dragType: Drag.Automatic
                // The files may be copied or moved.
                Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
                onClicked: (m) => {
                    // The click that ends the band of the mouse must do
                    // nothing, but only a left one: a right click after
                    // a band selection opens the menu of the picked
                    // entries (as after Ctrl+A), the band's own release
                    // button is the left one.
                    if (selection.used && m.button === Qt.LeftButton)
                        return;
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
            // The bar is there when the content is wider than the view:
            // the table is then scrolled to the side with it.
            policy: list.contentWidth > list.width ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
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
