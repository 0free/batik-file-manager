import QtQuick
import "../lib"

    // Path bar: clickable breadcrumb segments plus a search field and an
    // editable location bar.
    Item {
        id: bar

        property bool locationEditing: false
        // The text that is written by hand while the path is edited. It is
        // kept apart from the path of the folder, so that the path is
        // always the one of the tab that is shown.
        property string editText: ""

        // Auto-complete suggestions for typed paths.
        property var locationSuggestions: []
        property string locationCompletionQuery: ""
        property int locationCompletionGeneration: 0
        // Filling the field at the start of an edit is not typing by hand:
        // it must not open the suggestions for the path that is there.
        property bool suppressLocationCompletion: false

        // The menu of the right click on the bar. It stands open until a
        // row is taken or the mouse clicks somewhere else.
        property bool locationMenuOpen: false
        property var locationMenuItems: []
        // The path that is copied when the path of the bar is copied.
        property string locationMenuPath: ""
        // The box of the search options stands under the search field. It
        // holds the toggles that say what the search looks for.
        property bool searchOptionsOpen: false

        function focusSearch() {
            closeSearchOptions();
            search.focusInput();
        }

        function closeSearchOptions() {
            searchOptionsOpen = false;
        }

        function toggleSearchOptions() {
            if (searchOptionsOpen) {
                closeSearchOptions();
                return;
            }
            closeLocationMenu();
            searchOptionsOpen = true;
        }

        // The crumb that stands at the given place of the bar. Nothing is
        // returned when the place is the empty space of the bar.
        function crumbAt(x, y) {
            for (var i = 0; i < crumbs.count; i++) {
                var item = crumbs.itemAtIndex(i);
                if (item && item.onName(x, y))
                    return item;
            }
            return null;
        }

        // Whether a right click at the point of the bar belongs to the field
        // of the search. The field takes no right clicks of its own, but they
        // must not fall through to the editing of the location.
        function rightClickHitsSearch(x, y) {
            return x >= search.x && x < search.x + search.width
                && y >= search.y && y < search.y + search.height;
        }

        function beginLocationEdit() {
            closeSearchOptions();
            editText = Fs.path;
            locationSuggestions = [];
            locationCompletionQuery = "";
            locationCompletionGeneration++;
            locationCompleteTimer.stop();
            locationEditing = true;
            // The field shows the path that is shown now.
            suppressLocationCompletion = true;
            locationInput.setValue(editText);
            suppressLocationCompletion = false;
            Qt.callLater(function () { locationInput.focusInput(); });
        }

        function cancelLocationEdit() {
            locationEditing = false;
            locationCompleteTimer.stop();
            locationCompletionGeneration++;
            locationSuggestions = [];
            locationCompletionQuery = "";
            editText = "";
            closeLocationMenu();
        }

        // The menu of the right click on the bar. It opens at the place of
        // the click, which is given in the coordinates of the bar. While
        // the path is edited it holds the actions of the text, otherwise
        // the actions of the path.
        function openLocationMenu(x, y) {
            closeSearchOptions();
            if (bar.locationEditing) {
                bar.locationMenuItems = [
                    { "id": "selectAll", "label": I18n.t("address.selectAll"), "icon": "selectall" },
                    { "id": "cut", "label": I18n.t("address.cut"), "icon": "cut" },
                    { "id": "copy", "label": I18n.t("address.copy"), "icon": "copy" },
                    { "id": "paste", "label": I18n.t("address.paste"), "icon": "paste" }
                ];
            } else {
                bar.locationMenuItems = [
                    { "id": "copypath", "label": I18n.t("menu.copyPath"), "icon": "copy" },
                    { "id": "pastepath", "label": I18n.t("address.paste"), "icon": "paste" },
                    { "id": "edit", "label": I18n.t("menu.edit"), "icon": "pencil" }
                ];
                // The path of the crumb under the mouse, or the path of the
                // folder that is shown.
                var item = bar.crumbAt(x, y);
                bar.locationMenuPath = item ? item.modelData.path : Fs.path;
            }
            bar.locationMenuOpen = true;
            Qt.callLater(function () {
                if (!bar.overlay)
                    return;
                var point = bar.mapToItem(bar.overlay, x, y);
                locationMenu.place(point.x, point.y);
            });
        }

        function closeLocationMenu() {
            bar.locationMenuOpen = false;
        }

        // The action of a row of the menu of the bar.
        function locationMenuAction(id) {
            if (id === "copypath") {
                var path = bar.locationMenuPath;
                if (!path || path.length === 0)
                    return;
                Helper.exec(["clipboard", path], function (res) {
                    if (res && res.ok)
                        Fs.notice(I18n.t("menu.copiedPath"));
                    else
                        Fs.error(I18n.t("menu.copyFailed"));
                });
            } else if (id === "pastepath") {
                // The field is filled with what the clipboard holds.
                bar.beginLocationEdit();
                Qt.callLater(function () {
                    locationInput.input.forceActiveFocus();
                    locationInput.input.selectAll();
                    locationInput.input.paste();
                });
            } else if (id === "edit") {
                bar.beginLocationEdit();
            } else if (id === "selectAll") {
                locationInput.input.selectAll();
            } else if (id === "cut") {
                locationInput.input.cut();
            } else if (id === "copy") {
                locationInput.input.copy();
            } else if (id === "paste") {
                locationInput.input.paste();
            }
        }

        function acceptLocationEdit() {
            var path = String(editText || "").trim();
            // A highlighted suggestion is the one that is wanted.
            var picked = locationSuggestionsList.currentIndex;
            if (picked >= 0 && picked < bar.locationSuggestions.length)
                path = bar.locationSuggestions[picked];
            else if (path === "~")
                path = Fs.homeDir();
            else if (path.indexOf("~/") === 0)
                path = Fs.homeDir() + path.substring(1);
            if (path.length > 0)
                Fs.navigate(path);
            cancelLocationEdit();
        }

        // Ask the helper for the folders that continue what has been typed.
        // The answer is only kept when the text and the edit are still the
        // same, so an older listing never replaces a newer one.
        function updateLocationSuggestions(text) {
            if (suppressLocationCompletion)
                return;
            locationCompletionGeneration++;
            locationCompleteTimer.stop();
            locationCompletionQuery = text || "";
            locationSuggestions = [];
            locationSuggestionsList.currentIndex = -1;
            if (locationCompletionQuery.length === 0)
                return;
            locationCompleteTimer.restart();
        }

        function loadLocationSuggestions() {
            var query = locationCompletionQuery;
            var generation = locationCompletionGeneration;
            if (!locationEditing || query.length === 0)
                return;
            Helper.exec(["complete", query, Fs.path, "12"], function (res) {
                if (!bar.locationEditing || query !== bar.editText
                        || generation !== bar.locationCompletionGeneration)
                    return;
                bar.locationSuggestions = res && res.ok && res.suggestions
                    ? res.suggestions : [];
                locationSuggestionsList.currentIndex = -1;
            }, true);
        }

        // The layer the panel and the catcher float in.
        readonly property var overlay: bar.Window && bar.Window.contentItem ? bar.Window.contentItem : null

        implicitHeight: 36

    readonly property var segments: {
        var parts = [];
        var p = Fs.path;
        if (!p)
            return parts;

        // The home folder is shown as a little house, the path that leads
        // to it is not spelled out.
        var home = Fs.homeDir();
        if (home && (p === home || p.indexOf(home + "/") === 0)) {
            parts.push({ "label": home, "path": home, "dir": true, "icon": "home" });
            bar.addFolders(parts, home, p.substring(home.length));
            return parts;
        }

        // A folder on a disk shows the name of the volume, not the path of
        // the place where the disk is mounted.
        var volume = bar.volumeOf(p);
        if (volume) {
            var mount = String(volume.path);
            var label = String(volume.label || "");
            if (label.length === 0)
                label = mount.replace(/\/+$/, "");
            if (label.length === 0)
                label = "/";
            parts.push({ "label": label, "path": mount, "dir": true });
            bar.addFolders(parts, mount, p.substring(mount.length));
            return parts;
        }

        // The list of the disks is not known yet, the root is shown.
        parts.push({ "label": "/", "path": "/", "dir": true });
        bar.addFolders(parts, "", p);
        return parts;
    }

    // The disk that holds the folder.
    function volumeOf(p) {
        var found = null;
        var list = Fs.mounts || [];
        for (var i = 0; i < list.length; i++) {
            var m = list[i];
            var mount = String(m.path || "");
            var device = String(m.device || "");
            // Only real disks are worth showing.
            if (device.indexOf("/dev/") !== 0 || mount.length === 0)
                continue;
            if (mount === "/") {
                if (p !== "/" && p.indexOf("/") !== 0)
                    continue;
            } else if (p !== mount && p.indexOf(mount + "/") !== 0) {
                continue;
            }
            if (!found || mount.length > String(found.path).length)
                found = m;
        }
        return found;
    }

    // The folders that are left of the path.
    function addFolders(parts, base, rest) {
        var acc = String(base || "");
        if (acc === "/")
            acc = "";
        var names = String(rest || "").split("/");
        for (var i = 0; i < names.length; i++) {
            if (names[i] === "")
                continue;
            acc = acc + "/" + names[i];
            parts.push({ "label": names[i], "path": acc, "dir": true });
        }
    }

    FontMetrics {
        id: metrics
        // The same font as the crumbs write with, so the width that is
        // measured for a name is the width it takes on screen.
        font.pixelSize: Theme.fontSize
    }

    // Breadcrumbs ----------------------------------------------------------
    // The side panel is shown or hidden here, the button of the toolbar is
    // gone.
    AppButton {
        id: sidebarButton
        x: I18n.rtl ? bar.width - Theme.toolbarIconSize : 2
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.toolbarIconSize
        height: Theme.toolbarIconSize
        buttonSize: Theme.toolbarIconSize
        icon: "sidebar"
        checked: Config.showMainPanel
        tooltip: I18n.t("nav.sidebar")
        visible: !bar.locationEditing
        onClicked: Config.showMainPanel = !Config.showMainPanel
    }

    // The tree of the folders is shown or hidden beside the switch of the
    // side panel, next to the house of the home folder.
    AppButton {
        id: treeButton
        anchors.left: I18n.rtl ? undefined : sidebarButton.right
        anchors.right: I18n.rtl ? sidebarButton.left : undefined
        anchors.leftMargin: I18n.rtl ? 0 : 2
        anchors.rightMargin: I18n.rtl ? 2 : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.toolbarIconSize
        height: Theme.toolbarIconSize
        buttonSize: Theme.toolbarIconSize
        icon: "tree"
        checked: Config.showTree
        tooltip: I18n.t("nav.viewTree")
        visible: !bar.locationEditing
        onClicked: {
            if (!Config.showTree)
                Config.viewMode = "list";
            Config.showTree = !Config.showTree;
        }
    }

    // The photo viewer stands at the right end of the bar, behind the field
    // of the search. The one button walks through its three places: the side
    // panel, the whole view and hidden. The picture on the button tells the
    // place that is shown now.
    AppButton {
        id: photoButton
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.rightMargin: I18n.rtl ? 0 : 6
        anchors.leftMargin: I18n.rtl ? 6 : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.toolbarIconSize
        height: Theme.toolbarIconSize
        buttonSize: Theme.toolbarIconSize
        icon: Config.photoViewerMode === "panel" ? "sidebar"
            : (Config.photoViewerMode === "view" ? "fullscreen"
            : (Config.photoViewerMode === "window" ? "window" : "image"))
        checked: Config.photoViewerMode !== "off"
        tooltip: Config.photoViewerMode === "off" ? I18n.t("photos.panel")
            : (Config.photoViewerMode === "panel" ? I18n.t("photos.fullView")
            : I18n.t("photos.close"))
        visible: !bar.locationEditing
        onClicked: Photos.cycle()
    }

    ListView {
        id: crumbs
        anchors.left: I18n.rtl ? (customChip.visible ? customChip.right : search.right) : treeButton.right
        anchors.right: I18n.rtl ? treeButton.left : (customChip.visible ? customChip.left : search.left)
        anchors.leftMargin: I18n.rtl ? 12 : 4
        anchors.rightMargin: I18n.rtl ? 0 : 12
        anchors.verticalCenter: parent.verticalCenter
        height: 30
        orientation: ListView.Horizontal
        spacing: 0
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: bar.segments
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
        visible: !bar.locationEditing
        onCountChanged: {
            if (count > 0)
                positionViewAtIndex(count - 1, ListView.Contain);
        }

        delegate: Item {
            required property int index
            required property var modelData
            readonly property bool last: modelData.path === Fs.path
            // Some parts of the path are shown as a picture, the home
            // folder is a little house.
            readonly property bool hasIcon: modelData.icon !== undefined
                && String(modelData.icon).length > 0
            // The room around a name, on both sides. The arrow between two
            // crumbs sits in its own slot and takes the same room on both
            // sides, so every name is equally far from the arrows and the
            // names do not stick to each other.
            readonly property int crumbInset: 10
            readonly property int separatorSlot: 16
            readonly property int iconSlot: Math.round(Theme.toolbarIconSize * 0.58)
            readonly property int buttonWidth: hasIcon
                ? iconSlot + crumbInset * 2
                : Math.max(40, metrics.advanceWidth(modelData.label) + crumbInset * 2)
            width: buttonWidth + (index > 0 ? separatorSlot : 0)
            height: crumbs.height

            Icon {
                id: sepIcon
                visible: index > 0
                anchors.left: I18n.rtl ? undefined : parent.left
                anchors.right: I18n.rtl ? parent.right : undefined
                anchors.verticalCenter: parent.verticalCenter
                width: parent.separatorSlot
                height: parent.separatorSlot
                iconSize: parent.separatorSlot
                source: Icons.file("chevright")
                mirrored: I18n.rtl
                opacity: 0.55
            }

            // The house of the home folder.
            Icon {
                id: crumbIcon
                visible: parent.hasIcon
                anchors.left: I18n.rtl ? undefined : (sepIcon.visible ? sepIcon.right : parent.left)
                anchors.right: I18n.rtl ? (sepIcon.visible ? sepIcon.left : parent.right) : undefined
                anchors.leftMargin: parent.crumbInset
                anchors.rightMargin: parent.crumbInset
                anchors.verticalCenter: parent.verticalCenter
                // The size of the pictures of the toolbar.
                width: parent.iconSlot
                height: width
                iconSize: width
                source: parent.hasIcon ? Icons.file(parent.modelData.icon) : ""
            }

            Text {
                id: crumbText
                visible: !parent.hasIcon
                anchors.left: I18n.rtl ? parent.left : (sepIcon.visible ? sepIcon.right : parent.left)
                anchors.right: I18n.rtl ? (sepIcon.visible ? sepIcon.left : parent.right) : parent.right
                anchors.leftMargin: parent.crumbInset
                anchors.rightMargin: parent.crumbInset
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.label
                color: crumbMouse.containsMouse ? Theme.accent : (parent.last ? Theme.text : Theme.textDim)
                font.pixelSize: Theme.fontSize
                font.bold: parent.last
                elide: Text.ElideNone
                horizontalAlignment: I18n.alignment
            }

            // Is the given place of the bar on the name of the folder? The
            // place is given in the coordinates of the bar.
            function onName(x, y) {
                var target = hasIcon ? crumbIcon : crumbText;
                if (!target)
                    return false;
                var p = target.mapToItem(bar, 0, 0);
                return x >= p.x && x < p.x + target.width
                    && y >= p.y && y < p.y + target.height;
            }

            // The mouse area of the name. It keeps the colour of the name
            // when the mouse is on it; the click itself is taken by the
            // mouse area of the bar.
            MouseArea {
                id: crumbMouse
                anchors.fill: parent.hasIcon ? crumbIcon : crumbText
                acceptedButtons: Qt.RightButton
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: (mouse) => {
                    var p = mapToItem(bar, mouse.x, mouse.y);
                    bar.openLocationMenu(p.x, p.y);
                }
            }
        }
    }

    // The click on the bar of the path. The crumbs are looked up in it, so
    // that a single click walks to the folder and a double click makes the
    // location editable, also on the empty space of the bar.
    // It lies above the crumbs: the click belongs to it, and the mouse that
    // hovers over a name still reaches the name itself.
    MouseArea {
        anchors.left: crumbs.left
        anchors.right: crumbs.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        acceptedButtons: Qt.LeftButton
        hoverEnabled: false
        visible: !bar.locationEditing
        onClicked: (mouse) => {
            // The place of the click, in the coordinates of the bar.
            var p = mapToItem(bar, mouse.x, mouse.y);
            var item = bar.crumbAt(p.x, p.y);
            if (item)
                Fs.navigate(item.modelData.path);
        }
        onDoubleClicked: bar.beginLocationEdit()
    }

    // Escape closes the menu, or cancels location editing.
    Keys.onEscapePressed: {
        if (bar.locationMenuOpen)
            bar.closeLocationMenu();
        else
            bar.cancelLocationEdit();
    }

    // Escape closes the menu, also when the bar does not have the focus.
    Shortcut {
        sequence: "Escape"
        enabled: bar.locationMenuOpen && !bar.locationEditing
        context: Qt.WindowShortcut
        onActivated: bar.closeLocationMenu()
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.RightButton
        hoverEnabled: false
        visible: !bar.locationEditing
        onClicked: (mouse) => {
            if (mouse.button !== Qt.RightButton)
                return;
            // A right click on the field of the search belongs to the field,
            // it must not open the menu of the bar.
            if (bar.rightClickHitsSearch(mouse.x, mouse.y))
                return;
            var p = mapToItem(bar, mouse.x, mouse.y);
            bar.openLocationMenu(p.x, p.y);
        }
    }

    // Editable location bar --------------------------------------------------
    Timer {
        id: locationCompleteTimer
        interval: 100
        repeat: false
        onTriggered: bar.loadLocationSuggestions()
    }

    AppInput {
        id: locationInput
        x: I18n.rtl ? 68 : 6
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(0, bar.width - 80)
        height: 30
        placeholder: I18n.t("address.pathPlaceholder")
        showClear: false
        visible: bar.locationEditing
        onEdited: (value) => {
            bar.editText = value;
            bar.updateLocationSuggestions(value);
        }
        onAccepted: bar.acceptLocationEdit()
        Keys.onEscapePressed: bar.cancelLocationEdit()
    }

    // Up and Down walk through the suggestions while the path is written.
    // They stand here because the focus stays in the field of the path.
    Shortcut {
        sequence: "Up"
        enabled: bar.locationEditing && bar.locationSuggestions.length > 0
        context: Qt.WindowShortcut
        onActivated: {
            var count = bar.locationSuggestions.length;
            var at = locationSuggestionsList.currentIndex;
            locationSuggestionsList.currentIndex = at <= 0 ? count - 1 : at - 1;
        }
    }
    Shortcut {
        sequence: "Down"
        enabled: bar.locationEditing && bar.locationSuggestions.length > 0
        context: Qt.WindowShortcut
        onActivated: {
            var count = bar.locationSuggestions.length;
            var at = locationSuggestionsList.currentIndex;
            locationSuggestionsList.currentIndex = at < 0 || at >= count - 1 ? 0 : at + 1;
        }
    }

    // The right click in the field of the path opens the menu of the text.
    // It takes the right button only, the text can still be marked with
    // the left button.
    MouseArea {
        anchors.fill: locationInput
        acceptedButtons: Qt.RightButton
        hoverEnabled: false
        visible: bar.locationEditing
        onClicked: (mouse) => {
            var p = mapToItem(bar, mouse.x, mouse.y);
            bar.openLocationMenu(p.x, p.y);
        }
    }

    // Clicking away (focus loss) cancels location editing and hides the
    // suggestion popup.
    Connections {
        target: locationInput.input
        function onFocusChanged(focus) {
            if (!focus && bar.locationEditing)
                bar.cancelLocationEdit();
        }
    }

    AppButton {
        x: I18n.rtl ? 4 : bar.width - 64
        anchors.verticalCenter: parent.verticalCenter
        width: 28
        height: 28
        buttonSize: 24
        icon: "close"
        closeButton: true
        tooltip: I18n.t("common.cancel")
        visible: bar.locationEditing
        onClicked: bar.cancelLocationEdit()
    }

    AppButton {
        x: I18n.rtl ? 36 : bar.width - 32
        anchors.verticalCenter: parent.verticalCenter
        width: 28
        height: 28
        buttonSize: 24
        icon: "check"
        tooltip: I18n.t("common.ok")
        visible: bar.locationEditing
        onClicked: bar.acceptLocationEdit()
    }
    // Keep the location text in sync with the current path when not editing.
    Connections {
        target: Fs
        function onLocationChanged() {
            bar.closeLocationMenu();
            if (!bar.locationEditing) {
                // The field of the path is not bound to the path, it is
                // filled by hand, otherwise a path that was written by
                // hand would stay in the field for good.
                locationInput.setValue(Fs.path);
            }
            Qt.callLater(function () {
                if (crumbs.count > 0)
                    crumbs.positionViewAtIndex(crumbs.count - 1, ListView.Contain);
            });
        }
    }

    // Another tab is shown, the writing of a path is over: the field shows
    // the path of the tab that is shown now and not the one of the tab
    // that was left.
    Connections {
        target: Config
        function onActiveTabIndexChanged() {
            bar.cancelLocationEdit();
            bar.closeSearchOptions();
        }
    }

    // The menu of the right click on the bar ------------------------------
    Rectangle {
        id: locationMenu
        parent: bar.overlay ? bar.overlay : bar
        visible: bar.locationMenuOpen
        width: 220
        height: locationMenuColumn.implicitHeight + 10
        z: 760
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        // The place of the menu, in the coordinates of the layer it floats
        // in. It stays inside the window.
        function place(px, py) {
            if (!parent || parent === bar)
                return;
            x = Math.max(4, Math.min(parent.width - width - 4, px));
            y = Math.max(4, Math.min(parent.height - height - 4, py));
        }

        Column {
            id: locationMenuColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 1

            Repeater {
                model: bar.locationMenuItems
                delegate: Rectangle {
                    required property var modelData
                    width: locationMenuColumn.width
                    height: 30
                    radius: Theme.radiusSmall
                    color: itemMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        id: menuIcon
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        iconSize: 16
                        source: Icons.file(modelData.icon)
                    }

                    Text {
                        anchors.left: I18n.rtl ? parent.left : menuIcon.right
                        anchors.leftMargin: 8
                        anchors.right: I18n.rtl ? menuIcon.left : parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: Theme.text
                        font.pixelSize: Theme.fontSize
                        horizontalAlignment: I18n.alignment
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            bar.locationMenuAction(modelData.id);
                            bar.closeLocationMenu();
                        }
                    }
                }
            }
        }
    }

    // A click beside the menu closes it.
    MouseArea {
        parent: bar.overlay ? bar.overlay : bar
        anchors.fill: parent
        visible: bar.locationMenuOpen
        z: 759
        acceptedButtons: Qt.LeftButton
        hoverEnabled: false
        onClicked: bar.closeLocationMenu()
    }

    // The box of the search options ---------------------------------------
    Rectangle {
        id: searchOptions
        parent: bar.overlay ? bar.overlay : bar
        visible: bar.searchOptionsOpen
        width: searchOptionsRow.implicitWidth + 12
        height: 38
        z: 760
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        function place() {
            if (!parent || parent === bar || !bar.searchOptionsOpen)
                return;
            var point = searchOptionsButton.mapToItem(parent, 0, 0);
            var below = point.y + searchOptionsButton.height + 3;
            var above = point.y - height - 3;
            x = Math.max(4, Math.min(parent.width - width - 4, point.x));
            y = below + height <= parent.height - 4 || above < 4
                ? Math.max(4, Math.min(parent.height - height - 4, below))
                : above;
        }

        onVisibleChanged: Qt.callLater(place)
        onWidthChanged: Qt.callLater(place)
        onHeightChanged: Qt.callLater(place)

        Connections {
            target: searchOptionsButton
            function onXChanged() { Qt.callLater(searchOptions.place); }
            function onYChanged() { Qt.callLater(searchOptions.place); }
            function onWidthChanged() { Qt.callLater(searchOptions.place); }
        }

        Row {
            id: searchOptionsRow
            anchors.centerIn: parent
            spacing: 2

            AppButton {
                width: 28
                height: 28
                buttonSize: 28
                icon: "folder"
                checked: Config.searchFolders
                tooltip: I18n.t("search.folders")
                onClicked: Config.searchFolders = !Config.searchFolders
            }

            AppButton {
                width: 28
                height: 28
                buttonSize: 28
                icon: "file"
                checked: Config.searchFiles
                tooltip: I18n.t("search.files")
                onClicked: Config.searchFiles = !Config.searchFiles
            }

            AppButton {
                width: 28
                height: 28
                buttonSize: 28
                icon: "regex"
                checked: Config.searchRegex
                tooltip: I18n.t("search.regex")
                onClicked: Config.searchRegex = !Config.searchRegex
            }

            AppButton {
                width: 28
                height: 28
                buttonSize: 28
                icon: "tree"
                checked: Config.searchSubfolders
                tooltip: I18n.t("search.subfolders")
                onClicked: Config.searchSubfolders = !Config.searchSubfolders
            }
        }
    }

    // A click beside the box of the search options closes it.
    MouseArea {
        parent: bar.overlay ? bar.overlay : bar
        anchors.fill: parent
        visible: bar.searchOptionsOpen
        z: 759
        acceptedButtons: Qt.LeftButton
        hoverEnabled: false
        onClicked: bar.closeSearchOptions()
    }

    // Auto-complete popup ----------------------------------------------------
    Rectangle {
        id: locationSuggestionsPopup
        parent: bar.overlay ? bar.overlay : bar
        visible: bar.locationEditing && bar.locationSuggestions.length > 0
            && !bar.locationMenuOpen
        width: locationInput.width
        z: 750
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        height: Math.min(150, bar.locationSuggestions.length * 26 + 4)

        function place() {
            if (!parent || parent === bar || !visible)
                return;
            var point = locationInput.mapToItem(parent, 0, 0);
            var below = point.y + locationInput.height + 3;
            var above = point.y - height - 3;
            x = Math.max(4, Math.min(parent.width - width - 4, point.x));
            y = below + height <= parent.height - 4 || above < 4
                ? Math.max(4, Math.min(parent.height - height - 4, below))
                : above;
        }

        onVisibleChanged: Qt.callLater(place)
        onWidthChanged: Qt.callLater(place)
        onHeightChanged: Qt.callLater(place)

        Connections {
            target: locationInput
            function onXChanged() { Qt.callLater(locationSuggestionsPopup.place); }
            function onYChanged() { Qt.callLater(locationSuggestionsPopup.place); }
            function onWidthChanged() { Qt.callLater(locationSuggestionsPopup.place); }
        }

        ListView {
            id: locationSuggestionsList
            anchors.fill: parent
            model: bar.locationSuggestions
            clip: true
            currentIndex: -1
            delegate: Rectangle {
                width: parent.width
                height: 26
                color: ListView.isCurrentItem ? Theme.accent : "transparent"

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData
                    color: ListView.isCurrentItem ? Theme.accentText : Theme.text
                    font.pixelSize: Theme.fontSize
                    elide: Text.ElideLeft
                    horizontalAlignment: I18n.alignment
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        Fs.navigate(modelData);
                        bar.cancelLocationEdit();
                    }
                }
            }
        }
    }

    // Search ---------------------------------------------------------------
    AppInput {
        id: search
        anchors.right: I18n.rtl ? undefined : photoButton.left
        anchors.left: I18n.rtl ? photoButton.right : undefined
        anchors.rightMargin: 6
        anchors.leftMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(100, Math.min(280, bar.width * 0.35))
        height: 30
        // Room for the two buttons at the leading edge.
        leadingSpace: 54
        placeholder: I18n.t("search.placeholder")
        visible: !bar.locationEditing
        onEdited: (value) => {
            Fs.searchText = value;
        }
        Keys.onPressed: (event) => {
            if (event.key !== Qt.Key_Escape)
                return;
            if (bar.searchOptionsOpen) {
                bar.closeSearchOptions();
                event.accepted = true;
            } else if (Fs.searchText.length > 0) {
                search.setValue("");
                Fs.searchText = "";
                event.accepted = true;
            }
        }
    }

    // The button at the left of the search field opens the box of the
    // search options.
    AppButton {
        id: searchOptionsButton
        anchors.left: I18n.rtl ? undefined : search.left
        anchors.right: I18n.rtl ? search.right : undefined
        anchors.leftMargin: I18n.rtl ? 0 : 2
        anchors.rightMargin: I18n.rtl ? 2 : 0
        anchors.verticalCenter: search.verticalCenter
        width: 24
        height: 24
        buttonSize: 24
        icon: "filter"
        // The mark stays lit while the options are open or while one of
        // them is not in its usual place.
        checked: bar.searchOptionsOpen || !Config.searchFolders
            || !Config.searchFiles || Config.searchRegex
            || !Config.searchSubfolders
        tooltip: I18n.t("search.options")
        visible: search.visible
        z: 1
        onClicked: bar.toggleSearchOptions()
    }

    // Beside the options button: find the files that are similar to the
    // one that is picked out (size and change time; for pictures also
    // width and height, for videos also the bitrate).
    AppButton {
        id: similarButton
        anchors.left: I18n.rtl ? undefined : search.left
        anchors.right: I18n.rtl ? search.right : undefined
        anchors.leftMargin: I18n.rtl ? 0 : 28
        anchors.rightMargin: I18n.rtl ? 28 : 0
        anchors.verticalCenter: search.verticalCenter
        width: 24
        height: 24
        buttonSize: 24
        icon: "copy"
        checked: Fs.similarSearch
        tooltip: I18n.t("search.findSimilar")
        visible: search.visible
        z: 1
        onClicked: Fs.setSimilarSearch(!Fs.similarSearch)
    }

    Connections {
        target: Fs
        function onSearchTextChanged() {
            // The field also has to follow searches that are restored from a
            // tab and searches that navigation mode clears.
            if (search.text !== Fs.searchText)
                search.setValue(Fs.searchText);
        }
    }

    Rectangle {
        id: customChip
        readonly property string summary: Config.customDateFilterStatus()
        visible: summary.length > 0 && !bar.locationEditing
        anchors.right: I18n.rtl ? undefined : search.left
        anchors.left: I18n.rtl ? search.right : undefined
        anchors.rightMargin: I18n.rtl ? 0 : 6
        anchors.leftMargin: I18n.rtl ? 6 : 0
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(150, customSummary.implicitWidth + 26)
        height: 26
        radius: Theme.radiusSmall
        color: Theme.accentSoft

        Text {
            id: customSummary
            anchors.left: I18n.rtl ? clearCustom.right : parent.left
            anchors.right: I18n.rtl ? parent.right : clearCustom.left
            anchors.leftMargin: I18n.rtl ? 7 : 7
            anchors.rightMargin: I18n.rtl ? 7 : 4
            anchors.verticalCenter: parent.verticalCenter
            text: customChip.summary
            color: Theme.text
            font.pixelSize: Theme.fontSizeSmall
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
            horizontalAlignment: I18n.alignment
        }

        Icon {
            id: clearCustom
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.rightMargin: 4
            anchors.leftMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            height: 16
            iconSize: 12
            source: Icons.file("close")

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    Config.clearCustomDateFiltersForView();
                    Fs.applyFilter();
                }
            }
        }
    }



    }
