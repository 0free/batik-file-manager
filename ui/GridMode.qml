import QtQuick
import QtQuick.Controls
import "../lib"

// Grid view: large tiles with optional image previews.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    LayoutMirroring.enabled: I18n.rtl

    // A row was clicked, the tree beside the view can use it to know where
    // the keys belong.
    signal interacted()

    readonly property int gap: Config.gridSpacing
    readonly property real scale: Config.viewScale
    // The size of the tiles, changed with the mouse wheel and the control
    // key while the grid view is shown. It is kept in the settings. The
    // thumbnail size setting also sets a minimum tile size so larger thumbnails
    // are actually shown larger on screen.
    readonly property real iconScale: Config.gridScale
    readonly property int baseTileWidth: Math.max(108, Math.round(Math.max(Theme.iconSize * 3.1, Config.thumbnailSize * 0.42) * scale * iconScale))

    readonly property real textScale: scale * iconScale

    Measure {
        id: measure
        pixelSize: Math.max(9, Math.round(Config.gridFontSize * Config.viewScale))
    }

    readonly property var nameInfo: measure.measure(Fs.visible)

    // Width of the preview at the left of every tile.
    readonly property int previewWidth: Math.round(baseTileWidth * 0.78)
    // The tile is at least wide enough for the preview plus a readable name
    // column, and grows with long names up to three times that size.
    readonly property int minimumTileWidth: Math.max(baseTileWidth + 60, Config.gridTileWidth)
    readonly property int tileWidth: Math.max(minimumTileWidth,
        Math.min(nameInfo.width + previewWidth + Config.gridSpacing + 20,
                 minimumTileWidth * 3))
    readonly property int columns: Math.max(1, Math.floor((width + gap) / (tileWidth + gap)))
    readonly property int cellWidth: Math.floor(width / columns)
    readonly property int rowsPerColumn: Math.max(1, Math.floor((height - 10) / cellHeight))
    readonly property int columnsNeeded: Math.max(1, Math.ceil(Fs.visible.length / rowsPerColumn))
    readonly property int rowsNeeded: Math.max(1, Math.ceil(Fs.visible.length / columns))

    function scrollWheel(deltaX, deltaY) {
        var canScrollX = grid.contentWidth > grid.width;
        var canScrollY = grid.contentHeight > grid.height;
        if (Config.gridScrollDirection === "horizontal") {
            // Horizontal view: the wheel scrolls horizontally only, never
            // vertically, using the vertical wheel motion when there is no
            // wheel tilt.
            if (!canScrollX)
                return false;
            var horizontalDelta = deltaX !== 0 ? deltaX : deltaY;
            var nextX = Math.max(0, Math.min(grid.contentWidth - grid.width,
                                             grid.contentX - horizontalDelta));
            if (nextX === grid.contentX)
                return false;
            grid.contentX = nextX;
            return true;
        }
        if (!canScrollY)
            return false;
        var verticalDelta = deltaY !== 0 ? deltaY : deltaX;
        var nextY = Math.max(0, Math.min(grid.contentHeight - grid.height,
                                         grid.contentY - verticalDelta));
        if (nextY === grid.contentY)
            return false;
        grid.contentY = nextY;
        return true;
    }

    // Scroll to the entry at the given index in Fs.visible.
    function scrollToIndex(index) {
        grid.positionViewAtIndex(index, GridView.Center);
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
                grid.positionViewAtIndex(mode.scrollPendingIndex, GridView.Center);
        }
    }

    property int scrollPendingIndex: -1

    // ------------------------------------------------------- thumbnails
    // Thumbnail cache: file path -> thumbnail path.
    property var thumbnailCache: null
    // Paths currently being fetched, to avoid duplicate requests.
    property var thumbnailPending: null
    // Files that cannot be thumbnailed, with the failure timestamp so they
    // can be retried after a cooldown (e.g. when ffmpegthumbnailer is
    // installed later or a transient error clears).
    property var thumbnailFailed: null
    // Bumped whenever the cache changes so thumbnailSrc bindings re-evaluate.
    property int thumbnailVersion: 0
    // Cache under the user's XDG cache directory, not a predictable shared
    // /tmp path.
    readonly property string thumbnailDir: {
        var base = Fs.env("XDG_CACHE_HOME");
        if (!base)
            base = Fs.env("HOME") + "/.cache";
        return base + "/batik/thumbs";
    }

    Component.onCompleted: {
        thumbnailCache = {};
        thumbnailPending = {};
        thumbnailFailed = {};
        Helper.exec(["mkdir", thumbnailDir], function () {});
    }

    function canThumbnail(entry) {
        return !!entry && !entry.dir && !entry.link
            && (entry.cat === "video" || entry.cat === "pdf");
    }

    // Small deterministic hash so two files with similar names do not share a
    // thumbnail, and so edited files get a fresh cache entry.
    function pathHash(text) {
        var hash = 5381;
        for (var i = 0; i < text.length; i++)
            hash = ((hash << 5) + hash + text.charCodeAt(i)) | 0;
        return (hash >>> 0).toString(16);
    }

    function thumbnailKey(entry) {
        return entry.path + "\u001f" + entry.size + "\u001f" + entry.mtime
            + "\u001f" + Config.thumbnailSize;
    }

    function fileUrl(path) {
        return "file://" + String(path).split("/").map(encodeURIComponent).join("/");
    }

    // The thumbnail path for a file, or "" when none is available yet.
    function thumbnailPath(entry) {
        if (!entry || !thumbnailCache || !Config.showThumbnails || !canThumbnail(entry))
            return "";
        // Read thumbnailVersion and thumbnailSize so bindings re-evaluate
        // when the cache or the thumbnail size changes.
        var _ = thumbnailVersion;
        var __ = Config.thumbnailSize;
        return thumbnailCache[thumbnailKey(entry)] || "";
    }

    // Request a thumbnail for a video/PDF from the helper (ffmpegthumbnailer
    // or pdftoppm). Images are loaded directly by the Image element.
    function requestThumbnail(entry) {
        if (!entry || !thumbnailCache || !thumbnailPending || !Config.showThumbnails || !canThumbnail(entry))
            return;
        var key = thumbnailKey(entry);
        if (thumbnailCache[key] || thumbnailPending[key])
            return;
        // Retry after a cooldown if a previous attempt failed.
        var failedAt = thumbnailFailed[key];
        if (failedAt !== undefined && Date.now() - failedAt < 30000)
            return;
        thumbnailPending[key] = true;
        var base = entry.name.replace(/[^a-zA-Z0-9_.-]/g, "_").slice(-48);
        var out = thumbnailDir + "/" + pathHash(key) + "-" + base + ".png";
        Helper.exec(["thumbnail", entry.path, out, Config.thumbnailSize.toString()], function (res) {
            delete thumbnailPending[key];
            if (res && res.ok && res.thumb) {
                thumbnailCache[key] = res.thumb;
                thumbnailVersion++;
                delete thumbnailFailed[key];
            } else {
                thumbnailFailed[key] = Date.now();
            }
        });
    }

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
        var horizontal = Config.gridScrollDirection === "horizontal";
        var page = horizontal ? mode.rowsPerColumn
            : Math.max(1, mode.columns * mode.rowsPerColumn);
        if (key === Qt.Key_PageUp)
            idx = Math.max(0, idx - page);
        else if (key === Qt.Key_PageDown)
            idx = Math.min(visible.length - 1, idx + page);
        else if (key === Qt.Key_Home)
            idx = 0;
        else if (key === Qt.Key_End)
            idx = visible.length - 1;
        else if (horizontal) {
            // TopToBottom flow: columns filled top-to-bottom.
            // Up/Down move within a column, Left/Right between columns.
            var rows = mode.rowsPerColumn;
            if (key === Qt.Key_Up)
                idx = Math.max(0, idx - 1);
            else if (key === Qt.Key_Down)
                idx = Math.min(visible.length - 1, idx + 1);
            else if (key === Qt.Key_Left)
                idx = Math.max(0, idx - rows);
            else if (key === Qt.Key_Right)
                idx = Math.min(visible.length - 1, idx + rows);
            else
                return false;
        } else {
            // LeftToRight flow: rows filled left-to-right.
            // Left/Right move within a row, Up/Down between rows.
            var cols = mode.columns;
            if (key === Qt.Key_Up)
                idx = Math.max(0, idx - cols);
            else if (key === Qt.Key_Down)
                idx = Math.min(visible.length - 1, idx + cols);
            else if (key === Qt.Key_Left)
                idx = Math.max(0, idx - 1);
            else if (key === Qt.Key_Right)
                idx = Math.min(visible.length - 1, idx + 1);
            else
                return false;
        }
        Fs.selectOnly(visible[idx].path);
        scrollToIndex(idx);
        return true;
    }

    // Names that do not fit into a tile wrap, the row grows to hold them.
    Text {
        id: nameProbe
        visible: false
        width: Math.max(60, mode.cellWidth - 16)
        font.pixelSize: Math.max(9, Math.round(Theme.fontSizeSmall * mode.textScale))
        wrapMode: Text.Wrap
        text: mode.nameInfo.name
    }

    readonly property int cellHeight: mode.baseTileWidth + 46
        + Math.max(0, Math.ceil(nameProbe.implicitHeight / Math.max(1, nameProbe.lineHeight)) - 1) * nameProbe.lineHeight

    GridView {
        id: grid
        anchors.fill: parent
        clip: true
        model: Fs.visible
        cellWidth: mode.cellWidth
        cellHeight: mode.cellHeight
        // Horizontal scrolling lays tiles out in vertical columns; vertical
        // scrolling fills rows across the available width.
        flow: Config.gridScrollDirection === "horizontal" ? GridView.TopToBottom : GridView.LeftToRight
        flickableDirection: Config.gridScrollDirection === "horizontal"
            ? Flickable.HorizontalFlick : Flickable.VerticalFlick
        // Tiles flow from the right in RTL.
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: Config.gridScrollDirection === "horizontal"
            ? Math.max(width, mode.columnsNeeded * cellWidth) : width
        contentHeight: Config.gridScrollDirection === "horizontal"
            ? height : Math.max(height, mode.rowsNeeded * cellHeight)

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

        delegate: Item {
            required property int index
            required property var modelData

            width: grid.cellWidth
            height: grid.cellHeight

            readonly property bool selected: Fs.isSelected(modelData.path)
            readonly property bool previewable: mode.visible && Config.previewImages && Icons.previewable(modelData)
            readonly property bool thumbnailEnabled: mode.canThumbnail(modelData)
            readonly property string thumbnailSrc: mode.thumbnailPath(modelData)
            // Set when a direct image load fails, so the icon can be shown instead.
            property bool imageLoadFailed: false

            Rectangle {
                anchors.fill: parent
                anchors.margins: 3
                radius: Theme.radius
                color: parent.selected ? Theme.selection : (tileMouse.containsMouse ? Theme.surfaceHover : "transparent")
                border.width: parent.selected ? 1 : 0
                border.color: Theme.accent
            }

            Row {
                id: tileRow
                anchors.verticalCenter: parent.verticalCenter
                anchors.horizontalCenter: parent.horizontalCenter
                LayoutMirroring.enabled: I18n.rtl
                spacing: Config.tilesSpacing

                Item {
                    id: preview
                    width: mode.previewWidth
                    height: width
                    clip: true

                    Image {
                        id: tileImage
                        anchors.fill: parent
                        visible: tileRow.parent.previewable || tileRow.parent.thumbnailSrc.length > 0
                        source: tileRow.parent.previewable
                            ? mode.fileUrl(modelData.path)
                            : tileRow.parent.thumbnailSrc
                        fillMode: Image.PreserveAspectFit
                        sourceSize.width: mode.baseTileWidth
                        sourceSize.height: mode.baseTileWidth
                        asynchronous: true
                        smooth: true
                        mipmap: true
                        cache: true
                        onStatusChanged: {
                            if (status === Image.Error)
                                tileRow.parent.imageLoadFailed = true;
                        }
                    }

                    Icon {
                        anchors.fill: parent
                        visible: (!tileRow.parent.previewable || tileRow.parent.imageLoadFailed)
                            && tileRow.parent.thumbnailSrc.length === 0
                        iconSize: mode.baseTileWidth * 0.8
                        source: Icons.forEntry(modelData)
                    }
                }

                Column {
                    spacing: Config.tilesSpacing
                    width: Math.max(40, mode.tileWidth - preview.width - Config.tilesSpacing)

                    Text {
                        id: tileName
                        width: parent.width
                        text: Format.fileName(modelData)
                        color: tileRow.parent.selected ? Theme.selectionText : Theme.text
                        font.pixelSize: Math.max(9, Math.round(Config.gridFontSize * Config.viewScale))
                        wrapMode: Text.Wrap
                        horizontalAlignment: I18n.rtl ? Text.AlignRight : Text.AlignLeft
                    }

                    Text {
                        width: parent.width
                        visible: !modelData.dir
                        text: Format.size(modelData.size)
                        color: tileRow.parent.selected ? Theme.selectionText : Theme.textFaint
                        font.pixelSize: Math.max(8, Math.round((Theme.fontSizeSmall - 2) * mode.textScale))
                        font.family: Theme.monoFamily
                        horizontalAlignment: I18n.rtl ? Text.AlignRight : Text.AlignLeft
                    }
                }
            }

            Component.onCompleted: {
                imageLoadFailed = false;
                if (thumbnailEnabled)
                    mode.requestThumbnail(modelData);
            }

            // Re-request thumbnails when the delegate is recycled for a
            // different file (e.g. when search results replace the view).
            // onModelDataChanged does not fire for JS-array models, so we
            // watch a derived key instead.
            property string modelKey: modelData.path + "\u001f" + modelData.size + "\u001f" + modelData.mtime
            onModelKeyChanged: {
                imageLoadFailed = false;
                if (thumbnailEnabled)
                    mode.requestThumbnail(modelData);
            }

            Connections {
                target: Config
                function onShowThumbnailsChanged() {
                    // Turning previews back on must request thumbnails for
                    // delegates that already exist, not only for new ones.
                    if (Config.showThumbnails && thumbnailEnabled) {
                        imageLoadFailed = false;
                        mode.requestThumbnail(modelData);
                    }
                }
                function onThumbnailSizeChanged() {
                    // The thumbnail size changed: invalidate the cache so
                    // thumbnails are regenerated at the new size.
                    thumbnailCache = {};
                    thumbnailPending = {};
                    thumbnailFailed = {};
                    thumbnailVersion++;
                    // Re-request thumbnails for all visible entries that can
                    // have one.
                    for (var i = 0; i < Fs.visible.length; i++) {
                        if (mode.canThumbnail(Fs.visible[i]))
                            mode.requestThumbnail(Fs.visible[i]);
                    }
                }
            }

            // When previewable changes (e.g. toggle of imagePreviews), reset
            // the failure flag so images are re-attempted.
            onPreviewableChanged: imageLoadFailed = false

            // Drop target: only folder tiles accept drops. Dropping moves the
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
                id: tileMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                // Drag & drop: carry the selected entries so they can be
                // dropped onto a folder tile to move (or Ctrl+copy) them.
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

        ScrollBar.horizontal: ScrollBar {
            policy: Config.gridScrollDirection === "vertical" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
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
            policy: Config.gridScrollDirection === "horizontal" ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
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
