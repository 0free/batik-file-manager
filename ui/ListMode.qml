import QtQuick
import QtQuick.Controls
import "../lib"

// List view: one row per entry, wrapping into as many columns as the window
// can hold. Columns are wide enough for the longest name, fields are dropped
// progressively when a cell gets too narrow.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    // The mouse rests on an entry, its information is wanted.
    signal hoverRequested(var entry, var point)
    // The mouse moves over the entry that is told about.
    signal hoverMoved(var point)
    // The mouse leaves the entry.
    signal hoverEnded()

    // A row was clicked, the view that holds the list can use it to know
    // where the keys belong.
    signal interacted()

    readonly property real viewZoom: Config.viewScale
    readonly property int gap: Config.listSpacing
    readonly property int iconWidth: Math.round(Config.listIconSize * viewZoom)
    // The text is drawn with the size from the settings, the zoom of the
    // view only makes the icons bigger or smaller.
    readonly property int fontSize: Config.listFontSize
    readonly property int nameSpace: 8 + iconWidth + 10 + 12

    Measure {
        id: measure
        // The names are measured with the font they are drawn with.
        pixelSize: mode.fontSize
    }

    // Keeps the last click of the mouse. The view moves its content when an
    // entry is selected, so that the column of the entry comes into the
    // middle of the view. The tracker knows which entry was clicked, even
    // when the view has moved before the second click of a double click.
    ClickTracker {
        id: clicks
    }

    readonly property var nameInfo: measure.measure(Fs.visible)
    readonly property int nameWidth: nameInfo.width

    // The extra fields are dropped when the window is too narrow.
    readonly property bool showSize: width > 520
    readonly property int fieldSpace: showSize ? 76 + 12 : 0

    // A row is at least as tall as the text that stands in it.
    readonly property int rowHeight: Math.max(Math.round(Theme.rowHeight * viewZoom), mode.fontSize + 8) + gap

    // The rows that fit in the view.
    // A little slack so the scroll bar cannot push a row into a new column.
    readonly property int rowsInView: Math.max(1, Math.floor((height - 10) / rowHeight))

    // The rows a column holds. The view holds this many rows, and every
    // column of a band holds the same number of them, so that the rows
    // stand in a straight line across the page and no column is longer
    // than the others.
    readonly property int rowsPerColumn: mode.rowsInView

    // The width of the column with the given number. The entries fill the
    // rows, so the column holds every count-th entry of the list. The width
    // is the same in every band, so that the columns stand in a straight
    // line when the page is scrolled.
    function bandColumnWidth(col, count) {
        var max = 0;
        for (var t = 0; ; t++) {
            var index = col + t * count;
            if (index >= Fs.visible.length)
                break;
            var w = measure.widthOf(Fs.visible[index]);
            if (w > max)
                max = w;
        }
        return max;
    }

    // The columns stand next to each other or one below the other.
    readonly property bool stacked: Config.listScrollDirection === "vertical"

    // The wheel scrolls to the side when the columns stand next to each
    // other, otherwise it scrolls down.
    readonly property bool horizontalScroll: !stacked

    // Scroll the content with the wheel. When the columns stand next to each
    // other the wheel scrolls to the side, otherwise it scrolls down. When
    // the wanted axis cannot scroll, the other one is used, so that the wheel
    // never gets stuck.
    // One notch moves as many rows or columns as the setting says.
    function scrollWheel(event) {
        return Scroll.flick(scroller, mode.horizontalScroll, event,
            mode.rowHeight, mode.columnWidth);
    }

    // In a right to left language the columns stand from right to left, so
    // the view has to start at the right end of the page. The scroll of the
    // user is not touched after that.
    property bool userScrolled: false

    function syncRtlScroll() {
        if (!I18n.rtl || mode.stacked || mode.userScrolled)
            return;
        var maxX = Math.max(0, scroller.contentWidth - scroller.width);
        if (maxX > 0)
            scroller.contentX = maxX;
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
        return { "x": scroller.contentX, "y": scroller.contentY };
    }

    function setViewPosition(position) {
        if (!position)
            return;
        // The place that is put back is the place that was chosen, the
        // right-to-left start must not move it again.
        mode.userScrolled = true;
        scroller.contentX = isFinite(Number(position.x)) ? Number(position.x) : 0;
        scroller.contentY = isFinite(Number(position.y)) ? Number(position.y) : 0;
    }

    // Scroll to the entry at the given index in Fs.visible. When center is
    // true the column of the entry comes into the middle of the view, that
    // is what a click on an entry does.
    function scrollToIndex(index, center) {
        for (var i = 0; i < mode.columnData.length; i++) {
            var col = mode.columnData[i];
            var at = col.indices.indexOf(index);
            if (at !== -1) {
                // Where the row of the entry stands on the page.
                var top = col.y + at * mode.rowHeight;
                var bottom = top + mode.rowHeight;
                // The row is on the page when its column is in sight and the
                // row itself lies in the visible band. Nothing is scrolled
                // then: a click that moves the page would pull the row out
                // from under the cursor and the second click of a double
                // click would no longer belong to it.
                var columnInSight = col.x + col.width > scroller.contentX
                    && col.x < scroller.contentX + scroller.width;
                var rowInSight = bottom > scroller.contentY
                    && top < scroller.contentY + scroller.height;
                if (!center && columnInSight && rowInSight)
                    return;
                // The row is above or below the visible band: scroll to it.
                if (top < scroller.contentY)
                    scroller.contentY = Math.max(0, top);
                else if (bottom > scroller.contentY + scroller.height)
                    scroller.contentY = Math.min(
                        Math.max(0, scroller.contentHeight - scroller.height),
                        bottom - scroller.height);
                if (mode.stacked)
                    return;
                // The columns stand next to each other: the column that
                // holds the row comes into the middle of the view.
                if (center) {
                    mode.centerColumn(col);
                    return;
                }
                // Scroll horizontally to the column that holds the row.
                if (col.x < scroller.contentX) {
                    scroller.contentX = col.x;
                    mode.userScrolled = true;
                } else if (col.x + col.width > scroller.contentX + scroller.width) {
                    scroller.contentX = col.x + col.width - scroller.width;
                    mode.userScrolled = true;
                }
                return;
            }
        }
    }

    // Bring a column into the middle of the view. The column stands in the
    // middle when its own middle lies in the middle of the page.
    function centerColumn(col) {
        var maxX = Math.max(0, scroller.contentWidth - scroller.width);
        var x = Math.round(col.x + col.width / 2 - scroller.width / 2);
        x = Math.max(0, Math.min(x, maxX));
        if (Math.abs(x - scroller.contentX) < 1)
            return;
        scroller.contentX = x;
        mode.userScrolled = true;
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
                // A click brings the column of the entry into the middle of
                // the view.
                mode.scrollPendingCenter = true;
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
                mode.scrollToIndex(mode.scrollPendingIndex, mode.scrollPendingCenter);
            // Done with it: a pending index must not fire again for
            // the next selection/folder.
            mode.scrollPendingIndex = -1;
            mode.scrollPendingCenter = false;
        }
    }

    property int scrollPendingIndex: -1
    property bool scrollPendingCenter: false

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
        // The step to the row below and the step to the file beside it.
        // When the columns stand next to each other, the file below is the
        // next one and the file beside it is a column further. When the
        // entries fill the rows of a band, it is the other way round.
        var down = 1;
        var side = mode.rowsPerColumn;
        var band = mode.stacked ? mode.bandCountOf(idx) : 1;
        if (band > 1) {
            down = band;
            side = 1;
        }
        if (key === Qt.Key_Up)
            idx = Math.max(0, idx - down);
        else if (key === Qt.Key_Down)
            idx = Math.min(visible.length - 1, idx + down);
        else if (key === Qt.Key_Left)
            idx = Math.max(0, idx - side);
        else if (key === Qt.Key_Right)
            idx = Math.min(visible.length - 1, idx + side);
        else if (key === Qt.Key_PageUp)
            idx = Math.max(0, idx - mode.rowsPerColumn * down);
        else if (key === Qt.Key_PageDown)
            idx = Math.min(visible.length - 1, idx + mode.rowsPerColumn * down);
        else if (key === Qt.Key_Home)
            idx = 0;
        else if (key === Qt.Key_End)
            idx = visible.length - 1;
        else
            return false;
        Fs.selectOnly(visible[idx].path);
        // The column of the entry comes into the middle of the view.
        scrollToIndex(idx, true);
        return true;
    }

    // Every column is as wide as the longest name it holds. In the stacked
    // layout the columns stand next to each other as many as the view holds
    // and the rest comes below them, so that the page scrolls down.
    readonly property var columnData: {
        var out = [];
        if (!Config.flowColumns) {
            // One column, the entries stand one below the other.
            var indices = [];
            for (var i = 0; i < Fs.visible.length; i++)
                indices.push(i);
            out.push({
                "x": 0,
                "y": 0,
                "width": nameWidth + nameSpace + fieldSpace,
                "start": 0,
                "count": Fs.visible.length,
                "bandCount": 1,
                "indices": indices,
                "rows": Fs.visible.slice(0)
            });
            return out;
        }
        if (!mode.stacked) {
            // The columns stand next to each other, the page scrolls to the
            // side.
            var raw = measure.columns(Fs.visible, rowsPerColumn);
            var side = 0;
            for (var r = 0; r < raw.length; r++) {
                var rw = raw[r].width + nameSpace + fieldSpace;
                var ri = [];
                for (var k = 0; k < raw[r].count; k++)
                    ri.push(raw[r].start + k);
                out.push({
                    "x": side,
                    "y": 0,
                    "width": rw,
                    "start": raw[r].start,
                    "count": raw[r].count,
                    "bandCount": 1,
                    "indices": ri,
                    "rows": Fs.visible.slice(raw[r].start, raw[r].start + raw[r].count)
                });
                side += rw;
            }
            // In a right to left language the first column stands at the
            // right and the columns grow to the left.
            if (I18n.rtl) {
                for (var j = 0; j < out.length; j++)
                    out[j].x = side - out[j].x - out[j].width;
            }
            return out;
        }
        // The columns stand next to each other as many as the view holds and
        // the rest comes below them, so that the page scrolls down. The
        // entries keep their order: the folders first, then the files. They
        // fill the rows of a band, not its columns: the first entries stand
        // side by side in the first row, the next ones in the second row.
        var rows = mode.rowsInView;
        var total = Fs.visible.length;
        // How many columns stand next to each other? The width of a column
        // depends on the number of the columns, so the number is tried
        // until the band fits in the width of the view.
        var count = Math.max(1, Math.ceil(total / rows));
        while (count > 1) {
            var bandWidth = 0;
            for (var j = 0; j < count; j++)
                bandWidth += mode.bandColumnWidth(j, count)
                    + nameSpace + fieldSpace;
            if (bandWidth <= mode.width)
                break;
            count--;
        }
        // The room that is left is shared among the columns, so that the
        // band fills the width of the view.
        var used = 0;
        for (var u = 0; u < count; u++)
            used += mode.bandColumnWidth(u, count) + nameSpace + fieldSpace;
        var extra = count > 0
            ? Math.max(0, Math.floor((mode.width - used) / count)) : 0;
        // A band is a row of columns that stand next to each other. The
        // bands come one below the other. Every band has the same columns
        // and the same widths, so that they stand in a straight line when
        // the page is scrolled.
        var bandY = 0;
        var base = 0;
        while (base < total) {
            // The columns of the band stand next to each other.
            var x = 0;
            var bandRows = 0;
            for (var c = 0; c < count; c++) {
                var w = mode.bandColumnWidth(c, count) + nameSpace + fieldSpace + extra;
                // The entries of the column: every count-th entry of the
                // band, so that the rows of the band are filled first.
                var ci = [];
                var entries = [];
                for (var t = 0; t < rows; t++) {
                    var index = base + c + t * count;
                    if (index >= total)
                        break;
                    ci.push(index);
                    entries.push(Fs.visible[index]);
                }
                if (entries.length > bandRows)
                    bandRows = entries.length;
                var px = x;
                x += w;
                if (I18n.rtl)
                    px = mode.width - px - w;
                out.push({
                    "x": px,
                    "y": bandY,
                    "width": w,
                    "start": ci.length > 0 ? ci[0] : 0,
                    "count": ci.length,
                    "bandCount": count,
                    "indices": ci,
                    "rows": entries
                });
            }
            base += count * rows;
            bandY += bandRows * rowHeight;
        }
        return out;
    }

    function columnHeight(column) {
        return Math.max(column.count * rowHeight, rowHeight);
    }

    // The number of columns that stand next to each other in the band that
    // holds the entry with the given index.
    function bandCountOf(index) {
        var cols = mode.columnData;
        for (var i = 0; i < cols.length; i++) {
            if (cols[i].indices.indexOf(index) !== -1)
                return cols[i].bandCount ? cols[i].bandCount : 1;
        }
        return 1;
    }

    // Is the column on the page? The columns that are not on the page do not
    // make their rows.
    function columnInView(col) {
        if (col.x + col.width <= scroller.contentX
                || col.x >= scroller.contentX + scroller.width)
            return false;
        if (mode.stacked) {
            var h = mode.columnHeight(col);
            if (col.y + h <= scroller.contentY
                    || col.y >= scroller.contentY + scroller.height)
                return false;
        }
        return true;
    }

    // The width of the column that stands at the edge of the view, the wheel
    // scrolls to the side by it.
    readonly property int columnWidth: {
        var x = scroller.contentX;
        for (var i = 0; i < columnData.length; i++) {
            var col = columnData[i];
            if (x >= col.x && x < col.x + col.width)
                return col.width;
        }
        return columnData.length > 0 ? columnData[0].width : 120;
    }

    readonly property int totalWidth: {
        var w = 0;
        for (var i = 0; i < columnData.length; i++)
            w = Math.max(w, columnData[i].x + columnData[i].width);
        return w;
    }

    readonly property int totalHeight: {
        var h = 0;
        for (var i = 0; i < columnData.length; i++)
            h = Math.max(h, columnData[i].y + columnHeight(columnData[i]));
        return h;
    }

    // The place of the entries that are shown, so that the band of the
    // mouse can tell which of them lie in it.
    function entryRects() {
        var out = [];
        for (var i = 0; i < rep.count; i++) {
            var column = rep.itemAt(i);
            if (!column)
                continue;
            var items = column.contentItem.children;
            for (var j = 0; j < items.length; j++) {
                var it = items[j];
                if (!it.modelData || !it.modelData.path)
                    continue;
                var spot = it.mapToItem(mode, 0, 0);
                out.push({ "path": it.modelData.path, "x": spot.x, "y": spot.y,
                    "w": it.width, "h": it.height });
            }
        }
        return out;
    }

    // The band of the mouse: the entries that lie in it are highlighted and
    // are picked out when the button is let go.
    SelectionBand {
        id: selection
        view: mode
        // While the band is drawn the view must not scroll.
        onArmedChanged: scroller.interactive = !armed
    }

    Flickable {
        id: scroller
        anchors.fill: parent
        clip: true
        contentWidth: mode.totalWidth
        contentHeight: mode.totalHeight
        boundsBehavior: Flickable.StopAtBounds
        // The mouse wheel scrolls to the side when the columns stand next to
        // each other, down when they are stacked.
        flickableDirection: Flickable.HorizontalAndVerticalFlick
        // The columns of a right to left language start at the right end.
        onContentWidthChanged: mode.syncRtlScroll()
        onWidthChanged: mode.syncRtlScroll()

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
        // Flickable, because a horizontal layout has to scroll sideways.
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
        // with the mouse. The parent is the scroller itself and not its
        // content, so that the empty space below the last row belongs to it
        // as well.
        TapHandler {
            parent: scroller
            onTapped: Fs.clearSelection()
        }

        // The band of the mouse may be drawn from the empty space of the view
        // as well and not only from an entry. The point handler watches the
        // mouse without taking the press away from the view: the press in the
        // empty space belongs to nobody, so the band begins at once and the
        // view stays still while it is drawn.
        PointHandler {
            id: emptySpace
            parent: scroller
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

        // One grid per column, every column has its own width.
        Repeater {
            id: rep
            model: mode.columnData

            delegate: GridView {
                id: column
                required property var modelData
                x: modelData.x
                y: modelData.y
                width: modelData.width
                // Without columns that flow the one column holds every row,
                // it has to be as tall as they are so that the page can
                // scroll down to them.
                height: (!mode.stacked && !Config.flowColumns)
                    ? mode.columnHeight(modelData)
                    : scroller.height
                cellWidth: modelData.width
                cellHeight: mode.rowHeight
                // The rows of a column that is not on the page are not made.
                // A folder with many files would fill the memory with rows
                // that cannot be seen.
                model: mode.columnInView(modelData) ? modelData.rows : []
                flow: GridView.TopToBottom
                interactive: false
                flickableDirection: mode.horizontalScroll
                    ? Flickable.HorizontalFlick : Flickable.VerticalFlick
                clip: true
                // Stacked columns follow the vertical scroll of the page.
                contentY: mode.stacked
                    ? Math.max(0, Math.min(scroller.contentY - modelData.y,
                                           mode.columnHeight(modelData) - height))
                    : 0

        delegate: Rectangle {
            required property int index
            required property var modelData
            color: "transparent"

            width: column.cellWidth
            height: column.cellHeight

            readonly property bool selected: Fs.isSelected(modelData.path)
                || selection.paths[modelData.path] === true

            Rectangle {
                anchors.fill: parent
                anchors.leftMargin: 2
                anchors.rightMargin: 2
                anchors.topMargin: 1
                anchors.bottomMargin: 1
                radius: Theme.radiusSmall
                color: parent.selected ? Theme.selection : (cellMouse.containsMouse ? Theme.surfaceHover : "transparent")
            }

            // Thin separator between rows when columns stack vertically.
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: mode.stacked ? 1 : 0
                color: Theme.border
            }

            Icon {
                id: entryIcon
                anchors.left: I18n.rtl ? undefined : parent.left
                anchors.right: I18n.rtl ? parent.right : undefined
                anchors.leftMargin: I18n.rtl ? 0 : 8
                anchors.rightMargin: I18n.rtl ? 8 : 0
                anchors.verticalCenter: parent.verticalCenter
                width: mode.iconWidth
                height: width
                iconSize: width
                source: Icons.forEntry(modelData)
            }

            Text {
                id: nameText
                anchors.left: I18n.rtl
                    ? (mode.showSize ? sizeText.right : parent.left)
                    : entryIcon.right
                anchors.right: I18n.rtl
                    ? entryIcon.left
                    : (mode.showSize ? sizeText.left : parent.right)
                anchors.leftMargin: I18n.rtl ? 0 : 10
                anchors.rightMargin: I18n.rtl ? 10 : 0
                anchors.verticalCenter: parent.verticalCenter
                text: Format.fileName(modelData)
                color: parent.selected ? Theme.selectionText : Theme.text
                font.pixelSize: mode.fontSize
                font.bold: modelData.dir
                horizontalAlignment: Format.fileNameAlignment(modelData, I18n.alignment)
            }

            Text {
                id: sizeText
                anchors.left: I18n.rtl ? parent.left : undefined
                anchors.right: I18n.rtl ? undefined : parent.right
                anchors.leftMargin: I18n.rtl ? 12 : 0
                anchors.rightMargin: I18n.rtl ? 0 : 12
                anchors.verticalCenter: parent.verticalCenter
                width: 76
                horizontalAlignment: I18n.rtl ? Text.AlignLeft : Text.AlignRight
                visible: mode.showSize
                text: modelData.dir ? "" : Format.size(modelData.size)
                color: parent.selected ? Theme.selectionText : Theme.textDim
                font.pixelSize: mode.fontSize
                font.family: Theme.monoFamily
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
                id: cellMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                // The mouse tells which entry it rests on, the information of
                // the entry comes when the mouse has stayed a moment.
                onEntered: mode.hoverRequested(modelData,
                    mapToItem(null, cellMouse.mouseX, cellMouse.mouseY))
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
                    // Keep the click, so that a double click opens the entry
                    // that was clicked, even when the view has moved its
                    // content to bring the column into the middle.
                    if (mouse.button === Qt.LeftButton) {
                        var spot = mapToItem(null, mouse.x, mouse.y);
                        clicks.press(spot.x, spot.y, modelData);
                    }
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
                        scrollToEntry(modelData);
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
                    if (pressButton !== Qt.LeftButton)
                        return;
                    // The entry of the first click is opened, the view may
                    // have moved it away from the cursor since.
                    var entry = clicks.doubleClick(modelData);
                    if (!entry)
                        return;
                    // A picture opens in the photo viewer of the file
                    // manager, a video in the player of the file manager,
                    // every other file with the program of the desktop.
                    if (Photos.isImage(entry))
                        Photos.open(entry, "view");
                    else if (Videos.isVideo(entry))
                        Videos.open(entry);
                    else if (Audios.isAudio(entry))
                        Audios.open(entry);
                    else
                        Fs.openEntry(entry);
                }
            }
        }
            }
        }

        ScrollBar.horizontal: ScrollBar {
            policy: Config.listScrollDirection === "vertical" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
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
            policy: Config.listScrollDirection === "horizontal" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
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
