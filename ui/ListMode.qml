import QtQuick
import QtQuick.Controls
import "../lib"

// List view: one row per entry, wrapping into as many columns as the window
// can hold. Columns are wide enough for the longest name, fields are dropped
// progressively when a cell gets too narrow.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    LayoutMirroring.enabled: I18n.rtl

    // A row was clicked, the view that holds the list can use it to know
    // where the keys belong.
    signal interacted()

    readonly property real scale: Config.viewScale
    readonly property int gap: Config.listSpacing
    readonly property int iconWidth: Math.round(Theme.iconSize * 0.82 * scale)
    readonly property int fontSize: Math.round(Config.listFontSize * scale)
    readonly property int nameSpace: 8 + iconWidth + 10 + 12

    Measure {
        id: measure
        // The names are measured with the font they are drawn with, the
        // zoom of the view changes it.
        pixelSize: mode.fontSize
    }

    readonly property var nameInfo: measure.measure(Fs.visible)
    readonly property int nameWidth: nameInfo.width

    // The extra fields are dropped when the window is too narrow.
    readonly property bool showSize: width > 520
    readonly property int fieldSpace: showSize ? 76 + 12 : 0

    readonly property int rowHeight: Math.round(Theme.rowHeight * scale) + gap

    // Columns are filled from top to bottom, the next column starts when a
    // column is full.
    // A little slack so the scroll bar cannot push a row into a new column.
    readonly property int rowsPerColumn: Math.max(1, Math.floor((height - 10) / rowHeight))

    // The columns stand next to each other or one below the other.
    readonly property bool stacked: Config.listScrollDirection === "vertical"

    // The wheel scrolls to the side when the columns stand next to each
    // other, otherwise it scrolls down.
    readonly property bool horizontalScroll: !stacked

    function scrollWheel(deltaX, deltaY) {
        var canScrollX = scroller.contentWidth > scroller.width;
        var canScrollY = scroller.contentHeight > scroller.height;
        if (!stacked) {
            // Horizontal view: the wheel scrolls horizontally only, never
            // vertically, using the vertical wheel motion when there is no
            // wheel tilt.
            if (!canScrollX)
                return false;
            var horizontalDelta = deltaX !== 0 ? deltaX : deltaY;
            var nextX = Math.max(0, Math.min(scroller.contentWidth - scroller.width,
                                             scroller.contentX - horizontalDelta));
            if (nextX === scroller.contentX)
                return false;
            scroller.contentX = nextX;
            return true;
        }
        if (!canScrollY)
            return false;
        var verticalDelta = deltaY !== 0 ? deltaY : deltaX;
        var nextY = Math.max(0, Math.min(scroller.contentHeight - scroller.height,
                                         scroller.contentY - verticalDelta));
        if (nextY === scroller.contentY)
            return false;
        scroller.contentY = nextY;
        return true;
    }

    // Scroll to the entry at the given index in Fs.visible.
    function scrollToIndex(index) {
        for (var i = 0; i < mode.columnData.length; i++) {
            var col = mode.columnData[i];
            if (index >= col.start && index < col.start + col.count) {
                if (mode.stacked) {
                    // Columns are stacked vertically: scroll the page to the
                    // row, not the (bound) contentY of the inner grid.
                    var top = col.y + (index - col.start) * mode.rowHeight;
                    var bottom = top + mode.rowHeight;
                    if (top < scroller.contentY)
                        scroller.contentY = top;
                    else if (bottom > scroller.contentY + scroller.height)
                        scroller.contentY = bottom - scroller.height;
                } else {
                    // Columns stand next to each other: scroll horizontally
                    // to the column that holds the selected row.
                    if (col.x < scroller.contentX)
                        scroller.contentX = col.x;
                    else if (col.x + col.width > scroller.contentX + scroller.width)
                        scroller.contentX = col.x + col.width - scroller.width;
                }
                return;
            }
        }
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
        if (key === Qt.Key_Up)
            idx = Math.max(0, idx - 1);
        else if (key === Qt.Key_Down)
            idx = Math.min(visible.length - 1, idx + 1);
        else if (key === Qt.Key_Left)
            idx = Math.max(0, idx - mode.rowsPerColumn);
        else if (key === Qt.Key_Right)
            idx = Math.min(visible.length - 1, idx + mode.rowsPerColumn);
        else if (key === Qt.Key_PageUp)
            idx = Math.max(0, idx - mode.rowsPerColumn);
        else if (key === Qt.Key_PageDown)
            idx = Math.min(visible.length - 1, idx + mode.rowsPerColumn);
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

    // In the stacked layout every column is as wide as the longest name, so
    // that they all have the same width from top to bottom. In the layout
    // next to each other every column is as wide as the longest name it
    // holds.
    readonly property var columnData: {
        var raw = Config.flowColumns
            ? measure.columns(Fs.visible, rowsPerColumn)
            : [{ "width": nameWidth, "start": 0, "count": Fs.visible.length }];
        var out = [];
        var offset = 0;
        var y = 0;
        for (var i = 0; i < raw.length; i++) {
            var w = (mode.stacked ? mode.nameWidth : raw[i].width) + nameSpace + fieldSpace;
            out.push({
                "x": mode.stacked
                    ? (I18n.rtl ? mode.width - w : 0)
                    : offset,
                "y": mode.stacked ? y : 0,
                "width": w,
                "start": raw[i].start,
                "count": raw[i].count
            });
            offset += w;
            y += raw[i].count * rowHeight;
        }
        return out;
    }

    function columnHeight(column) {
        return Math.max(column.count * rowHeight, rowHeight);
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

    Flickable {
        id: scroller
        anchors.fill: parent
        clip: true
        contentWidth: mode.totalWidth
        contentHeight: mode.totalHeight
        boundsBehavior: Flickable.StopAtBounds
        // The mouse wheel scrolls to the side when the columns stand next to
        // each other.
        flickableDirection: mode.horizontalScroll
            ? Flickable.HorizontalFlick
            : Flickable.VerticalFlick

        WheelHandler {
            onWheel: (event) => {
                var delta = event.pixelDelta.x !== 0 ? event.pixelDelta.x
                    : (event.pixelDelta.y !== 0 ? event.pixelDelta.y
                    : (event.angleDelta.x !== 0 ? event.angleDelta.x
                    : event.angleDelta.y));
                if (delta === 0)
                    return;
                var deltaX = event.pixelDelta.x !== 0 ? event.pixelDelta.x
                    : (event.angleDelta.x !== 0 ? event.angleDelta.x : 0);
                var deltaY = event.pixelDelta.y !== 0 ? event.pixelDelta.y
                    : (event.angleDelta.y !== 0 ? event.angleDelta.y : 0);
                if (mode.scrollWheel(deltaX, deltaY))
                    event.accepted = true;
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
                model: Fs.visible.slice(modelData.start, modelData.start + modelData.count)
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
                id: cellMouse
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
                onDoubleClicked: Fs.openEntry(modelData)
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
