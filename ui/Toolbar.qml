import QtQuick
import "../lib"

// The icon strip of the file manager. Buttons can be dragged to reorder
// them. Edit mode adds a remove badge to every button and a button that
// brings hidden ones back.
//
// The strip stands in the title bar as a horizontal line, beside the places
// as a vertical one, or gathered in a box that opens under a single button
// in the title bar.
//
// The popovers (sort menu, add menu) are re-parented to the window so that
// they are painted above the file list.
Item {
    id: bar

    property bool vertical: false
    // The strip stands upright beside the places.
    // All the buttons stand in one box under a single button.
    property bool collapsed: false
    property bool boxOpen: false

    // The strip is only shown when the user has put it in this place.
    property bool wanted: true
    // The window is not used any more, the buttons go away.
    property bool away: false

    // The buttons fade away, and the room of the strip goes with them.
    visible: wanted && (!away || opacity > 0.01)
    opacity: away ? 0 : 1
    Behavior on opacity {
        NumberAnimation {
            duration: 160
        }
    }

    // The box of gathered buttons and the popovers are no children of the
    // strip, so they would stand on their own when the strip goes away with
    // the window. They go with it: the auto-hide takes the whole window of
    // icons away, and a strip that has been put elsewhere starts closed.
    onAwayChanged: {
        if (away)
            closeMenus();
    }
    onWantedChanged: {
        if (!wanted)
            closeMenus();
    }

    readonly property int itemSize: Theme.toolbarIconSize
    readonly property int gap: Config.toolbarSpacing
    // The number of columns of the box.
    readonly property int boxColumns: 4

    property var dragOrder: []
    property bool dragging: false

    readonly property var overlay: bar.Window ? bar.Window.contentItem : null

    readonly property bool sortMenuOpen: sortMenu.open
    readonly property bool addMenuOpen: addMenu.open

    function order() {
        return dragging && dragOrder.length > 0 ? dragOrder : Config.toolbarItems();
    }

    // The size of a button along the line of the strip.
    function widthOf(id) {
        switch (id) {
        case "viewmode":
            return itemSize * 4 + 6;
        case "newfolder":
            return itemSize * 2;
        default:
            return itemSize;
        }
    }

    // Size of the visible buttons without the add button.
    function itemsWidth() {
        var o = order();
        var total = 0;
        for (var i = 0; i < o.length; i++)
            total += widthOf(o[i]) + gap;
        return Math.max(0, total - gap);
    }

    // The cells of the box. The switcher of the views takes two of them.
    function boxCells() {
        var o = order();
        var cells = [];
        var x = 0;
        var y = 0;
        var rowHeight = 1;
        for (var i = 0; i < o.length; i++) {
            var wide = o[i] === "viewmode" ? 2 : 1;
            var high = o[i] === "viewmode" ? 2 : 1;
            if (x + wide > boxColumns) {
                x = 0;
                y += rowHeight;
                rowHeight = 1;
            }
            cells.push({ "x": x, "y": y, "w": wide, "h": high });
            x += wide;
            rowHeight = Math.max(rowHeight, high);
        }
        return cells;
    }

    // The size of the box with all the buttons.
    function boxSize() {
        var cells = boxCells();
        var rows = 0;
        var columns = 0;
        for (var i = 0; i < cells.length; i++) {
            rows = Math.max(rows, cells[i].y + cells[i].h);
            columns = Math.max(columns, cells[i].x + cells[i].w);
        }
        // The add button and the pencil stand in a row of their own.
        var height = (rows + 1) * itemSize + rows * gap;
        return {
            "width": columns * itemSize + (columns - 1) * gap,
            "height": height
        };
    }

    // The size of a cell of the box.
    function cellSize(place) {
        return {
            "width": place.w > 1 ? place.w * itemSize + (place.w - 1) * gap : itemSize,
            "height": place.h > 1 ? place.h * itemSize + (place.h - 1) * gap : itemSize
        };
    }

    // The place of a button in the strip.
    function placeOf(id) {
        var o = order();
        if (bar.collapsed) {
            var cells = boxCells();
            var index = o.indexOf(id);
            return index >= 0 && cells[index] !== undefined
                ? cells[index] : { "x": 0, "y": 0, "w": 1, "h": 1 };
        }
        var offset = 0;
        for (var i = 0; i < o.length; i++) {
            if (o[i] === id)
                break;
            offset += widthOf(o[i]) + gap;
        }
        return bar.vertical
            ? { "x": 0, "y": offset, "w": 1, "h": 1 }
            : { "x": offset, "y": 0, "w": 1, "h": 1 };
    }

    // The space the buttons of the strip take along its line.
    readonly property int stripExtent: itemsWidth()

    readonly property int contentWidth: collapsed
        ? itemSize
        : (vertical ? itemSize : stripExtent)

    readonly property int contentHeight: collapsed
        ? itemSize
        : (vertical ? stripExtent : itemSize)

    implicitHeight: collapsed ? itemSize : (vertical ? contentHeight : 40)
    implicitWidth: contentWidth

    function iconFor(id) {
        var item = Config.toolbarItem(id);
        return item ? item.icon : "file";
    }

    function tipFor(id) {
        return Config.toolbarLabel(id);
    }

    function checkedFor(id) {
        if (id === "settings")
            return window.settingsShown;
        if (id === "imagePreview")
            return Config.previewImages;
        if (id === "showThumbnails")
            return Config.showThumbnails;
        if (id === "showDevices")
            return Config.showDevices;
        if (id === "scrollDirection") {
            if (Config.viewMode === "list")
                return Config.listScrollDirection === "vertical";
            if (Config.viewMode === "grid")
                return Config.gridScrollDirection === "vertical";
            if (Config.viewMode === "compact")
                return Config.compactScrollDirection === "vertical";
            if (Config.viewMode === "details")
                return Config.detailsScrollDirection === "vertical";
            return false;
        }
        if (id === "showExtensions")
            return Config.showExtensions;
        if (id === "showHidden")
            return Config.showHidden;
        if (id === "hiddenFirst")
            return Config.hiddenFirst;
        if (id === "foldersFirst")
            return Config.foldersFirst;
        if (id === "statusBar")
            return Config.showStatusBar;
        if (id === "viewlist")
            return Config.viewMode === "list";
        if (id === "viewdetails")
            return Config.viewMode === "details";
        if (id === "viewgrid")
            return Config.viewMode === "grid";
        if (id === "viewcompact")
            return Config.viewMode === "compact";
        return false;
    }

    function actionFor(id) {
        switch (id) {
        case "back":
            Fs.goBack();
            break;
        case "forward":
            Fs.goForward();
            break;
        case "up":
            Fs.goUp();
            break;
        case "home":
            Fs.goHome();
            break;
        case "refresh":
            Fs.refresh();
            break;
        case "newfolder":
            window.showNewFolder();
            break;
        case "settings":
            window.toggleSettings();
            break;
        case "sort":
            openSortMenu();
            break;
        case "imagePreview":
            Config.previewImages = !Config.previewImages;
            break;
        case "showThumbnails":
            Config.showThumbnails = !Config.showThumbnails;
            break;
        case "showDevices":
            Config.showDevices = !Config.showDevices;
            break;
        case "scrollDirection":
            Config.toggleScrollDirection();
            break;
        case "showExtensions":
            Config.showExtensions = !Config.showExtensions;
            break;
        case "showHidden":
            Config.showHidden = !Config.showHidden;
            Fs.applyFilter();
            break;
        case "hiddenFirst":
            Config.hiddenFirst = !Config.hiddenFirst;
            Fs.applyFilter();
            break;
        case "foldersFirst":
            Config.foldersFirst = !Config.foldersFirst;
            Fs.applyFilter();
            break;
        case "statusBar":
            Config.showStatusBar = !Config.showStatusBar;
            break;
        case "viewlist":
            Config.viewMode = "list";
            break;
        case "viewdetails":
            Config.viewMode = "details";
            break;
        case "viewgrid":
            Config.viewMode = "grid";
            break;
        case "viewcompact":
            Config.viewMode = "compact";
            break;
        case "keyboardShortcuts":
            window.showShortcutSettings();
            break;
        }
    }

    // Popovers ---------------------------------------------------------------
    function placePopup(popup, anchor) {
        if (!bar.overlay)
            return;
        var p = anchor.mapToItem(bar.overlay, 0, 0);
        if (bar.vertical) {
            var rightX = p.x + anchor.width + 4;
            var leftX = p.x - popup.width - 4;
            // In RTL the vertical toolbar usually stands on the right, so the
            // popup opens towards the inside (left) first.
            var rightFits = rightX + popup.width <= bar.overlay.width - 4;
            var leftFits = leftX >= 4;
            var useRight = I18n.rtl ? (!leftFits && rightFits) : (rightFits || !leftFits);
            popup.x = Math.max(4, Math.min(bar.overlay.width - popup.width - 4,
                                       useRight ? rightX : leftX));
            popup.y = Math.max(4, Math.min(bar.overlay.height - popup.height - 4, p.y));
            return;
        }
        popup.x = Math.max(4, Math.min(bar.overlay.width - popup.width - 4,
                                       p.x + anchor.width / 2 - popup.width / 2));
        popup.y = p.y + anchor.height + 4;
    }

    function placeOtherMenu() {
        if (!bar.overlay || !bar.overlay.width)
            return;
        var p = otherRow.mapToItem(bar.overlay, 0, 0);
        var gap = 4;
        var rightX = p.x + sortMenu.width + gap;
        var leftX = p.x - sortOtherMenu.width - gap;
        var rightFits = rightX + sortOtherMenu.width <= bar.overlay.width - 4;
        var leftFits = leftX >= 4;
        var useRight = I18n.rtl ? (!leftFits && rightFits) : (rightFits || !leftFits);
        sortOtherMenu.x = Math.max(4, Math.min(bar.overlay.width - sortOtherMenu.width - 4,
                                       useRight ? rightX : leftX));
        sortOtherMenu.y = Math.max(4, Math.min(bar.overlay.height - sortOtherMenu.height - 4,
                                       p.y - popupPadding));
    }

    function openSortMenu() {
        closeAddMenu();
        if (Config.toolbarHidden.indexOf("sort") !== -1)
            return;
        var anchor = rep.itemAt(Config.toolbarOrder.indexOf("sort"));
        if (!anchor)
            return;
        sortMenu.open = !sortMenu.open;
        if (sortMenu.open)
            // Defer placement one frame so the popup's width is finalized
            // before we anchor it to the sort button.
            Qt.callLater(function () { if (sortMenu.open) placePopup(sortMenu, anchor); });
    }

    function closeSortMenu() {
        sortMenu.open = false;
        sortMenu.otherOpen = false;
    }

    function openAddMenu() {
        closeSortMenu();
        addMenu.open = !addMenu.open;
        if (addMenu.open)
            Qt.callLater(function () { if (addMenu.open) placePopup(addMenu, addButton); });
    }

    function closeAddMenu() {
        addMenu.open = false;
    }

    function closeMenus() {
        closeSortMenu();
        closeAddMenu();
        boxOpen = false;
    }

    // The row of the box that holds the add button and the pencil.
    readonly property int boxFooterY: {
        var cells = boxCells();
        var rows = 0;
        for (var i = 0; i < cells.length; i++)
            rows = Math.max(rows, cells[i].y + cells[i].h);
        return rows * (itemSize + gap);
    }

    // The box with all the buttons, it opens under the button of the title
    // bar and stands over the window.
    Rectangle {
        id: box
        parent: bar.overlay ? bar.overlay : bar
        visible: bar.collapsed && bar.boxOpen
        z: 760
        width: bar.boxSize().width + 12
        height: bar.boxSize().height + 12
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        function place() {
            if (!box.parent || box.parent === bar)
                return;
            var p = boxButton.mapToItem(box.parent, 0, 0);
            box.x = Math.max(4, Math.min(box.parent.width - box.width - 4,
                                         p.x + boxButton.width / 2 - box.width / 2));
            box.y = p.y + boxButton.height + 4;
        }
    }

    Item {
        id: lane
        parent: bar.collapsed ? box : bar
        x: 0
        y: bar.vertical || bar.collapsed ? 0 : Math.round((bar.height - bar.itemSize) / 2)
        width: bar.collapsed ? bar.boxSize().width
            : (bar.vertical ? bar.contentWidth : bar.width)
        height: bar.collapsed ? bar.boxSize().height : bar.itemSize

        Repeater {
            id: rep
            model: Config.toolbarOrder

            delegate: Item {
                id: slot
                required property int index
                required property string modelData

                readonly property bool hidden: Config.toolbarHidden.indexOf(modelData) !== -1
                readonly property var place: bar.placeOf(modelData)
                readonly property var cell: bar.cellSize(place)

                width: bar.collapsed ? cell.width
                    : (bar.vertical ? bar.itemSize : (hidden ? 0 : bar.widthOf(modelData)))
                height: bar.collapsed ? cell.height
                    : (bar.vertical ? (hidden ? 0 : bar.widthOf(modelData)) : bar.itemSize)
                visible: !hidden

                // The place of the button along the line of the strip or in
                // the box.
                x: {
                    if (bar.collapsed) {
                        var px = place.x * (bar.itemSize + bar.gap);
                        return I18n.rtl ? lane.width - px - width : px;
                    }
                    return bar.vertical ? 0
                        : (I18n.rtl ? bar.width - place.x - width : place.x);
                }

                y: {
                    if (bar.collapsed)
                        return place.y * (bar.itemSize + bar.gap);
                    return bar.vertical ? place.y : 0;
                }

                Behavior on x {
                    NumberAnimation {
                        duration: 120
                        easing.type: Easing.OutCubic
                    }
                }

                // ------------------------------------------------------ content
                AppButton {
                    id: actionButton
                    anchors.fill: parent
                    visible: modelData !== "viewmode"
                    icon: bar.iconFor(modelData)
                    tooltip: bar.tipFor(modelData)
                    buttonSize: bar.itemSize
                    draggable: !bar.collapsed
                    checked: bar.checkedFor(modelData)
                    iconOnAccent: modelData === "settings"
                    enabled: {
                        if (modelData === "back")
                            return Fs.canGoBack;
                        if (modelData === "forward")
                            return Fs.canGoForward;
                        if (modelData === "up")
                            return Fs.canGoUp;
                        return true;
                    }
                    onClicked: bar.actionFor(modelData)

                    onDragStarted: {
                        bar.dragging = false;
                        bar.dragOrder = bar.order().slice();
                    }
                    onDragMoved: (localX, localY) => {
                        if (!bar.dragging) {
                            bar.dragging = true;
                            bar.dragOrder = bar.order().slice();
                        }
                        if (!bar.dragging)
                            return;
                        // The strip is dragged along its line.
                        var visualPos = bar.vertical ? slot.y + localY : slot.x + localX;
                        // In a mirrored strip the buttons advance to the
                        // left, so convert the visual position to the logical
                        // one used by the order list.
                        var globalPos = (!bar.vertical && I18n.rtl)
                            ? bar.width - visualPos : visualPos;
                        var order = bar.dragOrder.slice();
                        var from = order.indexOf(modelData);
                        var target = order.length - 1;
                        for (var i = 0; i < order.length; i++) {
                            var modelIndex = Config.toolbarOrder.indexOf(order[i]);
                            var other = rep.itemAt(modelIndex);
                            if (!other)
                                continue;
                            var middle;
                            if (bar.vertical) {
                                middle = other.y + other.height / 2;
                            } else {
                                var otherMiddle = other.x + other.width / 2;
                                middle = I18n.rtl ? bar.width - otherMiddle : otherMiddle;
                            }
                            if (globalPos < middle) {
                                target = i;
                                break;
                            }
                        }
                        if (from !== -1 && target !== from) {
                            order.splice(from, 1);
                            order.splice(target, 0, modelData);
                            bar.dragOrder = order;
                        }
                    }
                    onDragEnded: {
                        if (!bar || !bar.dragging)
                            return;
                        {
                            // The order of the strip holds every button, the
                            // hidden ones keep their place, only the shown
                            // ones are moved.
                            var full = Config.toolbarOrder.slice();
                            var visible = Config.toolbarItems();
                            var merged = [];
                            var index = 0;
                            for (var i = 0; i < full.length; i++) {
                                if (visible.indexOf(full[i]) === -1) {
                                    merged.push(full[i]);
                                    continue;
                                }
                                if (index < bar.dragOrder.length)
                                    merged.push(bar.dragOrder[index]);
                                else
                                    merged.push(full[i]);
                                index++;
                            }
                            Config.toolbarOrder = merged;
                        }
                        bar.dragging = false;
                        bar.dragOrder = [];
                    }
                }

                // View mode switcher ------------------------------------------------
                Rectangle {
                    id: segment
                    visible: modelData === "viewmode"
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: Theme.radiusSmall
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.borderSoft

                    Grid {
                        id: segmentGrid
                        anchors.fill: parent
                        anchors.margins: bar.collapsed ? 0 : 2
                        // The switcher stands in a row, in a column or in
                        // four fields of the box.
                        columns: bar.collapsed ? 2 : (bar.vertical ? 1 : 4)
                        rowSpacing: 0
                        columnSpacing: 0
                        LayoutMirroring.enabled: I18n.rtl

                        Repeater {
                            model: [
                                { "id": "tree", "icon": "tree", "tip": I18n.t("nav.tree") },
                                { "id": "details", "icon": "details", "tip": I18n.t("shortcut.viewDetails") + " (Ctrl+2)" },
                                { "id": "grid", "icon": "grid", "tip": I18n.t("shortcut.viewGrid") + " (Ctrl+3)" },
                                { "id": "compact", "icon": "compact", "tip": I18n.t("shortcut.viewCompact") + " (Ctrl+4)" }
                            ]

                            delegate: AppButton {
                                required property var modelData
                                width: bar.collapsed ? bar.itemSize
                                    : (bar.vertical ? segmentGrid.width : bar.itemSize)
                                height: bar.collapsed ? bar.itemSize
                                    : (bar.vertical ? bar.itemSize : segmentGrid.height)
                                icon: modelData.icon
                                tooltip: modelData.tip
                                checked: modelData.id === "tree"
                                    ? Config.showTree
                                    : Config.viewMode === modelData.id
                                iconOnAccent: true
                                buttonSize: bar.itemSize * 0.68
                                onClicked: {
                                    if (modelData.id === "tree") {
                                        // The tree stands beside the list of the
                                        // files of the folder.
                                        if (!Config.showTree)
                                            Config.viewMode = "list";
                                        Config.showTree = !Config.showTree;
                                        return;
                                    }
                                    Config.viewMode = modelData.id;
                                }
                            }
                        }
                    }
                }

            }
        }
    }

    property int popupPadding: 12

    // Measure the widest sort option text so the menu is wide enough.
    FontMetrics {
        id: sortMenuMetrics
        font.pixelSize: Theme.fontSize
    }

    readonly property int sortMenuWidth: {
        var w = sortMenuMetrics.advanceWidth(I18n.t("sort.by")) + 12;
        ["name", "size", "mtime", "type", "ext"].forEach(function (k) {
            var label = I18n.t("sort." + k);
            var tw = sortMenuMetrics.advanceWidth(label) + 34; // icon + margins
            w = Math.max(w, tw);
        });
        var orderLabel = Config.sortOrder === "asc" ? I18n.t("sort.ascending") : I18n.t("sort.descending");
        w = Math.max(w, sortMenuMetrics.advanceWidth(orderLabel) + 34);
        return w + popupPadding * 2;
    }

    // The sorts that do not stand in the menu itself. They are gathered in
    // the submenu behind Other.
    readonly property var otherSortItems: [
        { "id": "height", "label": I18n.t("sort.frameHeight") },
        { "id": "width", "label": I18n.t("sort.frameWidth") },
        { "id": "bitrate", "label": I18n.t("column.bitrate") },
        { "id": "dimensions", "label": I18n.t("column.dimensions") },
        { "id": "duration", "label": I18n.t("column.duration") },
        { "id": "ctime", "label": I18n.t("column.created") },
        { "id": "location", "label": I18n.t("column.location") },
        { "id": "perms", "label": I18n.t("column.permissions") }
    ]

    readonly property int sortOtherMenuWidth: {
        var w = sortMenuMetrics.advanceWidth(I18n.t("sort.other")) + 40;
        otherSortItems.forEach(function (item) {
            w = Math.max(w, sortMenuMetrics.advanceWidth(item.label) + 34);
        });
        return w + popupPadding * 2;
    }

    FontMetrics {
        id: addMenuMetrics
        font.pixelSize: Theme.fontSize
    }

    readonly property int addMenuWidth: {
        var w = addMenuMetrics.advanceWidth(I18n.t("nav.addButton")) + 16;
        Config.toolbarHiddenItems().forEach(function (item) {
            var tw = addMenuMetrics.advanceWidth(item.label) + 40;
            w = Math.max(w, tw);
        });
        var allLabel = I18n.t("types.allInBar");
        w = Math.max(w, addMenuMetrics.advanceWidth(allLabel) + 16);
        return w + popupPadding * 2;
    }

    // The list of the other sorts closes when the mouse has left it for a
    // moment. The pause lets the mouse reach the list from the button that
    // opened it.
    Timer {
        id: otherCloseTimer
        interval: 250
        onTriggered: {
            if (!otherMouse.containsMouse && !sortOtherMenu.hoverInside)
                sortMenu.otherOpen = false;
        }
    }

    // Sort menu -------------------------------------------------------------
    Item {
        id: sortMenu
        parent: bar.overlay ? bar.overlay : bar
        property bool open: false
        property int selectionAtOpen: Fs.selectedCount

        property bool otherOpen: false

        onOpenChanged: {
            if (open)
                selectionAtOpen = Fs.selectedCount;
            else
                otherOpen = false;
        }

        onOtherOpenChanged: {
            if (otherOpen)
                Qt.callLater(bar.placeOtherMenu);
        }

        visible: open
        z: 800
        width: sortMenuWidth
        height: sortColumn.implicitHeight + popupPadding * 2

        // Drop shadow so the panel reads as a floating layer above the list.
        Repeater {
            model: 3
            delegate: Rectangle {
                required property int index
                anchors.fill: parent
                anchors.margins: -index
                radius: Theme.radiusSmall + index
                color: Qt.rgba(0, 0, 0, 0.09)
                z: -1
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSmall
            color: Theme.surface
            border.width: 1
            border.color: Theme.border
        }

        Column {
            id: sortColumn
            anchors.left: I18n.rtl ? undefined : parent.left
            anchors.right: I18n.rtl ? parent.right : undefined
            anchors.top: parent.top
            anchors.margins: popupPadding
            spacing: 2
            LayoutMirroring.enabled: I18n.rtl

            Text {
                text: I18n.t("sort.by")
                color: Theme.textFaint
                font.pixelSize: Theme.fontSizeSmall
                leftPadding: I18n.rtl ? 0 : 6
                rightPadding: I18n.rtl ? 6 : 0
                width: parent.width - popupPadding * 2
                horizontalAlignment: I18n.alignment
            }

            Repeater {
                model: [
                    { "id": "name", "label": I18n.t("sort.name") },
                    { "id": "size", "label": I18n.t("sort.size") },
                    { "id": "mtime", "label": I18n.t("sort.mtime") },
                    { "id": "type", "label": I18n.t("sort.type") },
                    { "id": "ext", "label": I18n.t("sort.ext") }
                ]

                delegate: Rectangle {
                    required property var modelData
                    width: sortMenuWidth - popupPadding * 2
                    height: 28
                    radius: Theme.radiusSmall
                    color: rowMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14
                        height: 14
                        iconSize: 14
                        visible: Config.sortKey === modelData.id
                        source: Icons.file("check")
                    }

                    Text {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 8 : 26
                        anchors.rightMargin: I18n.rtl ? 26 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: Config.sortKey === modelData.id ? Theme.accent : Theme.text
                        font.pixelSize: Theme.fontSize
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.alignment
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Config.sortKey = modelData.id;
                            Fs.applyFilter();
                            bar.closeMenus();
                        }
                    }
                }
            }

            Rectangle {
                id: otherRow
                width: sortMenuWidth - popupPadding * 2
                height: 28
                radius: Theme.radiusSmall
                color: otherMouse.containsMouse || sortMenu.otherOpen
                    ? Theme.surfaceHover : "transparent"

                Text {
                    anchors.left: I18n.rtl ? otherChevron.right : parent.left
                    anchors.right: I18n.rtl ? parent.right : otherChevron.left
                    anchors.leftMargin: I18n.rtl ? 4 : 8
                    anchors.rightMargin: I18n.rtl ? 8 : 4
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t("sort.other")
                    color: bar.otherSortItems.some(function (item) {
                        return item.id === Config.sortKey;
                    }) ? Theme.accent : Theme.text
                    font.pixelSize: Theme.fontSize
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    horizontalAlignment: I18n.alignment
                }

                Icon {
                    id: otherChevron
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.leftMargin: I18n.rtl ? 6 : 0
                    anchors.rightMargin: I18n.rtl ? 0 : 6
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14
                    height: 14
                    iconSize: 14
                    source: Icons.file("chevright")
                    mirrored: I18n.rtl
                }

                MouseArea {
                    id: otherMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: sortMenu.otherOpen = true
                    onExited: otherCloseTimer.restart()
                    onClicked: sortMenu.otherOpen = true
                }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.borderSoft
            }

            Rectangle {
                width: parent.width
                height: 28
                radius: Theme.radiusSmall
                color: orderMouse.containsMouse ? Theme.surfaceHover : "transparent"

                Text {
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.right: I18n.rtl ? parent.right : undefined
                    anchors.leftMargin: I18n.rtl ? 8 : 26
                    anchors.rightMargin: I18n.rtl ? 26 : 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: Config.sortOrder === "asc" ? I18n.t("sort.ascending") : I18n.t("sort.descending")
                    color: Theme.text
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                }

                MouseArea {
                    id: orderMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        Config.sortOrder = Config.sortOrder === "asc" ? "desc" : "asc";
                        Fs.applyFilter();
                    }
                }
            }
        }
    }

    // The sorts behind Other -------------------------------------------------
    Item {
        id: sortOtherMenu
        parent: bar.overlay ? bar.overlay : bar
        visible: sortMenu.open && sortMenu.otherOpen
        // True while the mouse is over one of the sorts of the list.
        property bool hoverInside: false
        z: 801
        width: sortOtherMenuWidth
        height: otherColumn.implicitHeight + popupPadding * 2

        Repeater {
            model: 3
            delegate: Rectangle {
                required property int index
                anchors.fill: parent
                anchors.margins: -index
                radius: Theme.radiusSmall + index
                color: Qt.rgba(0, 0, 0, 0.09)
                z: -1
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSmall
            color: Theme.surface
            border.width: 1
            border.color: Theme.border
        }

        Column {
            id: otherColumn
            anchors.left: I18n.rtl ? undefined : parent.left
            anchors.right: I18n.rtl ? parent.right : undefined
            anchors.top: parent.top
            anchors.margins: popupPadding
            spacing: 2
            LayoutMirroring.enabled: I18n.rtl

            Repeater {
                model: bar.otherSortItems

                delegate: Rectangle {
                    required property var modelData
                    width: sortOtherMenuWidth - popupPadding * 2
                    height: 28
                    radius: Theme.radiusSmall
                    color: otherItemMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14
                        height: 14
                        iconSize: 14
                        visible: Config.sortKey === modelData.id
                        source: Icons.file("check")
                    }

                    Text {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 8 : 26
                        anchors.rightMargin: I18n.rtl ? 26 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: Config.sortKey === modelData.id ? Theme.accent : Theme.text
                        font.pixelSize: Theme.fontSize
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.alignment
                    }

                    MouseArea {
                        id: otherItemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: sortOtherMenu.hoverInside = true
                        onExited: {
                            sortOtherMenu.hoverInside = false;
                            otherCloseTimer.restart();
                        }
                        onClicked: {
                            Config.sortKey = modelData.id;
                            Fs.applyFilter();
                            bar.closeMenus();
                        }
                    }
                }
            }
        }
    }

    // Add menu --------------------------------------------------------------
    Item {
        id: addMenu
        parent: bar.overlay ? bar.overlay : bar
        property bool open: false
        visible: open
        z: 800
        width: addMenuWidth
        height: addColumn.implicitHeight + popupPadding * 2

        Repeater {
            model: 3
            delegate: Rectangle {
                required property int index
                anchors.fill: parent
                anchors.margins: -index
                radius: Theme.radiusSmall + index
                color: Qt.rgba(0, 0, 0, 0.09)
                z: -1
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: Theme.radiusSmall
            color: Theme.surface
            border.width: 1
            border.color: Theme.border
        }

        Column {
            id: addColumn
            anchors.left: I18n.rtl ? undefined : parent.left
            anchors.right: I18n.rtl ? parent.right : undefined
            anchors.top: parent.top
            anchors.margins: popupPadding
            spacing: 1
            LayoutMirroring.enabled: I18n.rtl

            Text {
                width: addMenuWidth - popupPadding * 2
                text: I18n.t("nav.addButton")
                color: Theme.textFaint
                font.pixelSize: Theme.fontSizeSmall
                leftPadding: I18n.rtl ? 0 : 8
                rightPadding: I18n.rtl ? 8 : 0
                bottomPadding: 3
                visible: Config.toolbarHiddenItems().length > 0
                horizontalAlignment: I18n.alignment
            }

            Repeater {
                model: Config.toolbarHiddenItems()

                delegate: Rectangle {
                    required property var modelData
                    width: addMenuWidth - popupPadding * 2
                    height: 30
                    radius: Theme.radiusSmall
                    color: itemMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        iconSize: 16
                        mirrored: I18n.rtl
                        source: modelData.icon
                            ? Icons.file(modelData.icon)
                            : ""
                    }

                    Text {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 8 : 32
                        anchors.rightMargin: I18n.rtl ? 32 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: Theme.text
                        font.pixelSize: Theme.fontSize
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.alignment
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Config.showToolbarItem(modelData.id);
                            bar.closeMenus();
                        }
                    }
                }
            }

            Text {
                text: I18n.t("types.allInBar")
                color: Theme.textFaint
                font.pixelSize: Theme.fontSizeSmall
                leftPadding: 8
                rightPadding: 8
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                width: parent.width - 16
                visible: Config.toolbarHiddenItems().length === 0
                horizontalAlignment: I18n.alignment
            }
        }
    }

    // The button of the title bar that opens the box with all the buttons.
    AppButton {
        id: boxButton
        visible: bar.collapsed
        x: 0
        y: Math.round((bar.height - bar.itemSize) / 2)
        width: bar.itemSize
        height: bar.itemSize
        icon: "dots"
        tooltip: I18n.t("nav.allButtons")
        buttonSize: bar.itemSize
        checked: bar.boxOpen
        onClicked: {
            bar.boxOpen = !bar.boxOpen;
            if (bar.boxOpen)
                box.place();
        }
    }

    Timer {
        id: boxTimer
        interval: 100
        repeat: true
        running: bar.boxOpen
        onTriggered: box.place()
    }

    // Click-away catcher so the popovers behave like real menus. It starts
    // below the title bar so that the buttons of the strip stay clickable.
    // A strip that stands upright keeps its whole column. The box of the
    // gathered buttons covers the window up to the button that opened it.
    MouseArea {
        id: clickAway
        parent: bar.overlay ? bar.overlay : bar
        z: 640
        visible: bar.sortMenuOpen || bar.addMenuOpen || bar.boxOpen
        x: {
            if (!bar.overlay)
                return 0;
            var p = bar.mapToItem(bar.overlay, 0, 0);
            // The box of the gathered buttons stands over the whole window,
            // so every click beside it belongs to the catcher. The box
            // itself lies above the catcher and keeps its buttons working.
            if (bar.collapsed)
                return 0;
            if (bar.vertical)
                return I18n.rtl ? 0 : p.x + bar.contentWidth + 4;
            return 0;
        }
        y: {
            if (!bar.overlay)
                return 0;
            var p = bar.mapToItem(bar.overlay, 0, 0);
            if (bar.collapsed)
                return 0;
            return bar.vertical ? p.y : p.y + bar.height;
        }
        width: {
            if (!bar.overlay)
                return 0;
            var p = bar.mapToItem(bar.overlay, 0, 0);
            if (bar.collapsed)
                return bar.overlay.width;
            if (bar.vertical && I18n.rtl)
                return Math.max(0, p.x - 4);
            return Math.max(0, bar.overlay.width - x);
        }
        height: bar.overlay ? Math.max(0, bar.overlay.height - y) : 0
        onClicked: {
            bar.closeMenus();
            bar.boxOpen = false;
        }
    }

    // The menus are gone when the window loses the focus.
    Connections {
        target: bar.Window
        function onActiveChanged() {
            if (bar.Window && !bar.Window.active) {
                bar.closeMenus();
                bar.boxOpen = false;
            }
        }
    }

    // Dismiss the menu when the selection changes, i.e. when the user starts
    // working with the files again.
    Connections {
        target: Fs
        function onChanged() {
            if (sortMenu.open && Fs.selectedCount !== sortMenu.selectionAtOpen)
                bar.closeSortMenu();
        }
    }
}
