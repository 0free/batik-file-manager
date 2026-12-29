import QtQuick
import QtQuick.Controls
import "../lib"

// Grid view: large tiles with optional image previews.
Item {
    id: mode

    signal contextMenuRequested(var entry, var point)

    // The mouse rests on an entry, its information is wanted.
    signal hoverRequested(var entry, var point)
    // The mouse moves over the entry that is told about.
    signal hoverMoved(var point)
    // The mouse leaves the entry.
    signal hoverEnded()

    // The font of the names and of the size below them. The setting is the
    // size that is drawn.
    readonly property int nameFontSize: Math.max(9, Config.gridFontSize)
    readonly property int sizeFontSize: Math.max(8, Math.round(Config.gridFontSize * 0.85))
    // How many lines a name in a tile may take. A name that is longer is
    // cut off, so that a small tile does not become a tall one.
    readonly property int nameLines: 3

    // A row was clicked, the tree beside the view can use it to know where
    // the keys belong.
    signal interacted()

    readonly property int gap: Config.gridSpacing
    // The width of the preview in a tile. It is the size of the thumbnails
    // of the settings, so that a thumbnail of 256 pixels is shown with
    // 256 pixels. The size of the icons is the floor for the files without
    // a preview: the icon takes four fifths of the room, so it gets its
    // own size back.
    readonly property int previewWidth: Math.max(16, Math.round(
        Math.max(Theme.fileIconSize * 1.25, Config.thumbnailSize)))

    Measure {
        id: measure
        // The names are measured with the font they are drawn with.
        pixelSize: mode.nameFontSize
    }

    readonly property var nameInfo: measure.measure(Fs.visible)

    // Where the name and the size stand in a tile: beside the thumbnail or
    // below it. Every size of a thumbnail has a place of its own, the size
    // that is shown now tells which one it is.
    readonly property bool textBelow: Config.textPositionForThumbnail(Config.thumbnailSize) === "below"

    // The width of a tile, set by the table of the settings. The number of
    // the table is the least width of a tile: the columns share the room of
    // the view between them, so a row of tiles fills the window. The zoom
    // of the picture does not touch the width of the tile.
    readonly property int minTileWidth: 60
    readonly property int configuredTileWidth: Math.max(minTileWidth,
        Math.round(Config.gridTileWidth))
    // The room around the content of a tile.
    readonly property int tilePadding: 10
    // The room around the content of a tile. The cell of a tile is wider
    // than the tile itself, for this room.
    readonly property int tileMargin: 3
    // How many tiles stand next to each other. The least width of a tile
    // tells how many fit into the view.
    readonly property int configuredCellWidth: configuredTileWidth + tileMargin * 2
    readonly property int columns: Math.max(1,
        Math.floor((width + gap) / (configuredCellWidth + gap)))
    // The columns share the width of the view, the room between them is the
    // spacing of the grid. A view that is narrower than one tile keeps the
    // least width, the view scrolls to the side then.
    readonly property int cellWidth: Math.max(configuredCellWidth,
        Math.floor((width - gap * (columns - 1)) / columns))
    readonly property int tileWidth: cellWidth - tileMargin * 2
    // The narrowest the column with the name may become. A name that is
    // narrower than that would break into single letters, the preview gives
    // up its room instead.
    readonly property int minTextWidth: Math.max(40, mode.nameFontSize * 3)
    // The preview has to fit into the tile next to the names. It keeps its
    // full size, the name takes the room that is left.
    readonly property int tilePreviewWidth: Math.max(16, Math.min(previewWidth,
        textBelow ? tileWidth - tilePadding * 2
            : Math.max(16, tileWidth - Config.tilesSpacing - minTextWidth)))
    // The width of the column with the name and the size. The preview gives
    // up its room for it, so that the name is not too narrow.
    readonly property int tileTextWidth: Math.max(24, textBelow
        ? tileWidth - tilePadding * 2
        : tileWidth - tilePreviewWidth - Config.tilesSpacing)
    // The width of the preview and the text together, they stand beside
    // each other when the text is not below the preview.
    readonly property int tileRowWidth: tilePreviewWidth + Config.tilesSpacing + tileTextWidth
    readonly property int rowsPerColumn: Math.max(1, Math.floor((height - 10) / cellHeight))
    readonly property int columnsNeeded: Math.max(1, Math.ceil(Fs.visible.length / rowsPerColumn))
    readonly property int rowsNeeded: Math.max(1, Math.ceil(Fs.visible.length / columns))

    // Scroll the content with the wheel. When the tiles stand in columns
    // next to each other the wheel scrolls to the side, otherwise it scrolls
    // down. When the wanted axis cannot scroll, the other one is used, so
    // that the wheel never gets stuck.
    // One notch moves as many rows or columns of tiles as the setting says.
    function scrollWheel(event) {
        return Scroll.flick(grid, Config.gridScrollDirection === "horizontal", event,
            mode.cellHeight, mode.cellWidth);
    }

    // Ctrl + wheel changes the size of the thumbnails. The size of the
    // thumbnails is the size of the pictures in the tiles, so the wheel
    // walks through the sizes of the table of the settings.
    function zoom(delta) {
        var sizes = Config.thumbnailSizes;
        var index = sizes.indexOf(Config.thumbnailSize);
        if (index < 0)
            index = 0;
        var next = Math.max(0, Math.min(sizes.length - 1,
            index + (delta > 0 ? 1 : -1)));
        Config.thumbnailSize = sizes[next];
    }

    // The place the view is scrolled to. It is kept for the tab, so that the
    // tab comes back to the same place when it is shown again.
    function viewPosition() {
        return { "x": grid.contentX, "y": grid.contentY };
    }

    function setViewPosition(position) {
        if (!position)
            return;
        grid.contentX = isFinite(Number(position.x)) ? Number(position.x) : 0;
        grid.contentY = isFinite(Number(position.y)) ? Number(position.y) : 0;
    }

    // Scroll to the entry at the given index in Fs.visible. The tile comes
    // wholly into view: a tile that is only half in sight is moved the
    // little that is needed, so that it can be seen as a whole. A tile that
    // is not made yet is put in the middle of the view.
    function scrollToIndex(index) {
        var item = grid.itemAtIndex(index);
        if (!item) {
            grid.positionViewAtIndex(index, GridView.Center);
            return;
        }
        // Where the tile stands in the view. A place that is negative lies
        // above or beside the window, a place that is too big lies below
        // it.
        var pos = item.mapToItem(grid, 0, 0);
        // The room that is missing on every side.
        var dx = 0;
        var dy = 0;
        if (item.width >= grid.width)
            dx = pos.x;
        else if (pos.x < 0)
            dx = pos.x;
        else if (pos.x + item.width > grid.width)
            dx = pos.x + item.width - grid.width;
        if (item.height >= grid.height)
            dy = pos.y;
        else if (pos.y < 0)
            dy = pos.y;
        else if (pos.y + item.height > grid.height)
            dy = pos.y + item.height - grid.height;
        // The tile lies wholly in the window, nothing is moved.
        if (dx === 0 && dy === 0)
            return;
        grid.contentX = grid.contentX + dx;
        grid.contentY = grid.contentY + dy;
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
    // The tiles that are alive. They ask for their picture again when the
    // size of the thumbnails changes.
    property var thumbnailTiles: []
    // How many pictures may be on their way at the same time. The queue of
    // the helper would grow without end otherwise, and a picture of a file
    // that is not on the screen any more is of no use.
    readonly property int thumbnailLimit: 24
    // Cache under the user's XDG cache directory, not a predictable shared
    // /tmp path.
    readonly property string thumbnailDir: {
        var base = Fs.env("XDG_CACHE_HOME");
        if (!base)
            base = Fs.env("HOME") + "/.cache";
        return base + "/batik/thumbs";
    }

    // The cache of the thumbnails may grow without end. The oldest pictures
    // are removed when the cache is bigger than this.
    readonly property int thumbnailCacheLimit: 512 * 1024 * 1024
    // The map of the thumbnail paths is small, but a long walk through many
    // folders would still keep every path in memory. The oldest ones are
    // dropped; a picture that is needed again is simply asked for again.
    readonly property int thumbnailMemoryLimit: 2000
    readonly property int thumbnailFailedMemoryLimit: 500

    Component.onCompleted: {
        thumbnailCache = {};
        thumbnailPending = {};
        thumbnailFailed = {};
        Helper.exec(["mkdir", thumbnailDir], function () {});
        // Keep the cache of the thumbnails from filling the disk.
        Helper.exec(["thumb-clean", thumbnailDir, String(thumbnailCacheLimit)], function () {});
    }

    // The size of the thumbnails changed: the pictures of the old size are
    // of no use now. The grid clears the cache and asks every tile for its
    // picture again. It is done here and not in the tiles, for the tiles
    // would clear the cache and ask for every file of the folder once more
    // each, which made the app busy for a long while.
    Connections {
        target: Config
        function onThumbnailSizeChanged() {
            mode.thumbnailCache = {};
            mode.thumbnailPending = {};
            mode.thumbnailFailed = {};
            mode.thumbnailVersion++;
            // The pictures of the old size are dropped, so that the helper
            // does not spend its time on pictures that nobody wants.
            Helper.clearPictures();
            // Every tile asks for its picture again, at the new size.
            for (var i = 0; i < mode.thumbnailTiles.length; i++) {
                var tile = mode.thumbnailTiles[i];
                if (!tile)
                    continue;
                tile.imageLoadFailed = false;
                mode.requestThumbnail(tile.modelData);
            }
            // The pictures of the old size take room on the disk, they go.
            Helper.exec(["thumb-clean", mode.thumbnailDir, String(mode.thumbnailCacheLimit)], function () {});
        }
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

    // The maps of the thumbnails keep the oldest entries out. The keys are
    // in the order they were added, which is close enough to the order they
    // were last wanted in for a picture that can be made again.
    function trimThumbnailMap(map, limit) {
        var keys = Object.keys(map);
        if (keys.length <= limit)
            return;
        var drop = keys.length - limit;
        for (var i = 0; i < drop; i++)
            delete map[keys[i]];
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
        // Too many pictures are on their way already. This one waits until a
        // place is free, so that the queue of the helper stays small.
        if (Object.keys(thumbnailPending).length >= thumbnailLimit)
            return;
        thumbnailPending[key] = true;
        var base = entry.name.replace(/[^a-zA-Z0-9_.-]/g, "_").slice(-48);
        var out = thumbnailDir + "/" + pathHash(key) + "-" + base + ".png";
        Helper.execPicture(["thumbnail", entry.path, out, Config.thumbnailSize.toString()], function (res) {
            delete thumbnailPending[key];
            if (res && res.ok && res.thumb) {
                thumbnailCache[key] = res.thumb;
                delete thumbnailFailed[key];
                trimThumbnailMap(thumbnailCache, thumbnailMemoryLimit);
                thumbnailVersion++;
            } else if (res && res.error !== "cancelled") {
                // A picture that was dropped is not a failure, it is asked
                // for again the next time.
                thumbnailFailed[key] = Date.now();
                trimThumbnailMap(thumbnailFailed, thumbnailFailedMemoryLimit);
            }
            // A place is free now, the pictures that waited may be made.
            mode.pumpThumbnails();
        });
    }

    // The tiles that have no picture yet ask for one again. Only a number of
    // pictures is made at a time, the others wait for a free place.
    function pumpThumbnails() {
        for (var i = 0; i < thumbnailTiles.length; i++) {
            var tile = thumbnailTiles[i];
            if (!tile || !tile.thumbnailEnabled)
                continue;
            if (tile.thumbnailSrc.length > 0)
                continue;
            requestThumbnail(tile.modelData);
        }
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
    // A name keeps at most a few lines, a narrow tile would break it into
    // single letters otherwise.
    // The probe uses the font and the width of the name in the tile, so the
    // number of lines is the same.
    Text {
        id: nameProbe
        visible: false
        width: mode.tileTextWidth
        font.pixelSize: mode.nameFontSize
        wrapMode: Text.Wrap
        maximumLineCount: mode.nameLines
        elide: Text.ElideRight
        text: mode.nameInfo.name
    }

    // The height of the longest name in a tile and the height of the line
    // with the size below it. The tile is as tall as they need.
    readonly property int nameHeight: nameProbe.implicitHeight
    readonly property int sizeLineHeight: Math.round(mode.sizeFontSize * 1.3)

    // A tile is as tall as the preview and the text need. With the text
    // below the preview both are stacked on top of each other.
    readonly property int cellHeight: (textBelow
        ? mode.tilePreviewWidth + Config.tilesSpacing + mode.nameHeight + mode.sizeLineHeight
        : Math.max(mode.tilePreviewWidth, mode.nameHeight + mode.sizeLineHeight + Config.tilesSpacing)) + 10

    // The place of the entries that are shown, so that the band of the
    // mouse can tell which of them lie in it.
    function entryRects() {
        var out = [];
        var items = grid.contentItem.children;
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
        onArmedChanged: grid.interactive = !armed
    }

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
        flickableDirection: Flickable.HorizontalAndVerticalFlick
        // Tiles flow from the right in RTL.
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: Math.max(width, (Config.gridScrollDirection === "horizontal"
            ? mode.columnsNeeded : mode.columns) * cellWidth)
        contentHeight: Config.gridScrollDirection === "horizontal"
            ? height : Math.max(height, mode.rowsNeeded * cellHeight)

        // Ctrl + wheel changes the size of the thumbnails.
        WheelHandler {
            acceptedModifiers: Qt.ControlModifier
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                // The helper knows how far the wheel was turned and whether
                // the system scrolls the other way round, a positive step is
                // a wheel that was turned up.
                var delta = Scroll.axisDelta(event, "y");
                if (delta === 0)
                    return;
                mode.zoom(delta);
                event.accepted = true;
            }
        }

        // The wheel scrolls the content. It is handled here and not by the
        // GridView, because a horizontal layout has to scroll sideways.
        WheelHandler {
            acceptedModifiers: Qt.NoModifier
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                if (mode.scrollWheel(event))
                    event.accepted = true;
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
            parent: grid
            onTapped: Fs.clearSelection()
        }

        // The band of the mouse may be drawn from the empty space of the view
        // as well and not only from an entry. The point handler watches the
        // mouse without taking the press away from the view: the press in the
        // empty space belongs to nobody, so the band begins at once and the
        // view stays still while it is drawn.
        PointHandler {
            id: emptySpace
            parent: grid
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

        delegate: Item {
            id: tile

            required property int index
            required property var modelData

            width: grid.cellWidth
            height: grid.cellHeight

            readonly property bool selected: Fs.isSelected(modelData.path)
                || selection.paths[modelData.path] === true
            readonly property bool previewable: mode.visible && Config.previewImages && Icons.previewable(modelData)
            readonly property bool thumbnailEnabled: mode.canThumbnail(modelData)
            readonly property string thumbnailSrc: mode.thumbnailPath(modelData)
            // Set when a direct image load fails, so the icon can be shown instead.
            property bool imageLoadFailed: false

            Rectangle {
                anchors.fill: parent
                anchors.margins: mode.tileMargin
                radius: Theme.radius
                color: parent.selected ? Theme.selection : (tileMouse.containsMouse ? Theme.surfaceHover : "transparent")
                border.width: parent.selected ? 1 : 0
                border.color: Theme.accent
            }

            // The content of a tile: the preview and the text. The text
            // stands beside the preview or below it, depending on the
            // setting.
            Item {
                id: tileContent
                anchors.fill: parent
                anchors.margins: mode.tileMargin

                Item {
                    id: preview
                    width: mode.tilePreviewWidth
                    height: width
                    clip: true
                    // With the text below, the preview is on top and in the
                    // middle, beside it the preview is on the side the text
                    // is not.
                    x: mode.textBelow
                        ? (tileContent.width - width) / 2
                        : (tileContent.width - mode.tileRowWidth) / 2
                            + (I18n.rtl ? mode.tileTextWidth + Config.tilesSpacing : 0)
                    y: mode.textBelow ? 0 : (tileContent.height - height) / 2

                    Image {
                        id: tileImage
                        anchors.fill: parent
                        visible: tile.previewable || tile.thumbnailSrc.length > 0
                        source: tile.previewable
                            ? mode.fileUrl(modelData.path)
                            : tile.thumbnailSrc
                        fillMode: Image.PreserveAspectFit
                        sourceSize.width: mode.previewWidth
                        sourceSize.height: mode.previewWidth
                        asynchronous: true
                        smooth: true
                        mipmap: true
                        // A grid can walk through thousands of pictures. Qt's
                        // picture cache would keep them after their tile is
                        // gone; every other viewer already turns it off.
                        cache: false
                        onStatusChanged: {
                            if (status === Image.Error)
                                tile.imageLoadFailed = true;
                        }
                    }

                    Icon {
                        anchors.fill: parent
                        visible: (!tile.previewable || tile.imageLoadFailed)
                            && tile.thumbnailSrc.length === 0
                        iconSize: Math.min(mode.previewWidth * 0.8, mode.tilePreviewWidth)
                        source: Icons.forEntry(modelData)
                    }
                }

                Column {
                    id: tileText
                    spacing: Config.tilesSpacing
                    width: mode.tileTextWidth
                    x: mode.textBelow
                        ? (tileContent.width - width) / 2
                        : (tileContent.width - mode.tileRowWidth) / 2
                            + (I18n.rtl ? 0 : mode.tilePreviewWidth + Config.tilesSpacing)
                    y: mode.textBelow
                        ? preview.y + preview.height + Config.tilesSpacing
                        : (tileContent.height - height) / 2

                    Text {
                        id: tileName
                        width: parent.width
                        text: Format.fileName(modelData)
                        color: tile.selected ? Theme.selectionText : Theme.text
                        font.pixelSize: mode.nameFontSize
                        wrapMode: Text.Wrap
                        maximumLineCount: mode.nameLines
                        elide: Text.ElideRight
                        horizontalAlignment: mode.textBelow
                            ? Text.AlignHCenter
                            : (I18n.rtl ? Text.AlignRight : Text.AlignLeft)
                    }

                    Text {
                        id: tileSize
                        width: parent.width
                        visible: !modelData.dir
                        text: Format.size(modelData.size)
                        color: tile.selected ? Theme.selectionText : Theme.textFaint
                        font.pixelSize: mode.sizeFontSize
                        font.family: Theme.monoFamily
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        horizontalAlignment: mode.textBelow
                            ? Text.AlignHCenter
                            : (I18n.rtl ? Text.AlignRight : Text.AlignLeft)
                    }
                }
            }

            Component.onCompleted: {
                imageLoadFailed = false;
                mode.thumbnailTiles.push(tile);
                if (thumbnailEnabled)
                    mode.requestThumbnail(modelData);
            }

            // The tile is gone: the grid shall not ask for a picture that
            // nobody can see any more.
            Component.onDestruction: {
                var i = mode.thumbnailTiles.indexOf(tile);
                if (i !== -1)
                    mode.thumbnailTiles.splice(i, 1);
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
                id: tileMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                // The mouse tells which entry it rests on, the information of
                // the entry comes when the mouse has stayed a moment.
                onEntered: mode.hoverRequested(modelData,
                    mapToItem(null, tileMouse.mouseX, tileMouse.mouseY))
                onPositionChanged: (mouse) => {
                    mode.hoverMoved(mapToItem(null, mouse.x, mouse.y));
                    // The band of the mouse follows the mouse.
                    selection.move(mapToItem(mode, mouse.x, mouse.y));
                }
                onExited: mode.hoverEnded()
                // Drag & drop: carry the selected entries so they can be
                // dropped onto a folder tile to move (or Ctrl+copy) them.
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
