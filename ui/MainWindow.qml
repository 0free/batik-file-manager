import QtQuick
import QtQuick.Layouts
import Quickshell
import "../lib"

// The batik window.
FloatingWindow {
    id: window

    visible: true
    implicitWidth: 1240
    implicitHeight: 800
    minimumSize: Qt.size(720, 460)
    color: Theme.bg
    title: Fs.path.length > 0 ? Fs.path + " - Batik" : "Batik"

    property var contextEntry: null

    // True while a text field or editor has focus. File actions must not fire
    // then, otherwise typing Delete/Ctrl+C would act on the file selection
    // instead of editing the text.
    readonly property bool textEditing: {
        var item = window.activeFocusItem;
        return !!(item && (typeof item.cursorPosition !== "undefined"
                           || typeof item.selectedText !== "undefined"));
    }

    readonly property bool settingsShown: settings.shown

    function requestClose() {
        window.visible = false;
    }

    function saveActiveTab() {
        Config.updateTab(Config.activeTabIndex, Fs.path, Fs.searchText, Config.filters);
    }

    function activateTab(index, saveCurrent) {
        if (index < 0 || index >= Config.openTabs.length)
            return;
        if (saveCurrent !== false)
            saveActiveTab();
        Config.activeTabIndex = index;
        var tab = Config.openTabs[index];
        // Load the tab's filters explicitly: if the active index does not
        // change (for example on startup), Config's change handler does not
        // fire and the saved filters would be lost.
        Config.setFilters(tab.filters ? tab.filters.slice() : []);
        var target = tab.path || Quickshell.env("HOME");
        if (target.length > 0)
            Fs.navigate(target, false, tab.search || "");
    }

    // A new tab shows the home folder.
    function addTab() {
        if (Config.openTabs.length >= Config.maxTabs) {
            Fs.notice(I18n.t("tabs.maxReached", Config.maxTabs));
            return;
        }
        saveActiveTab();
        var tabs = Config.openTabs.slice();
        tabs.push({ "id": "tab-" + Date.now(), "path": Fs.homeDir(), "search": "", "filters": [] });
        Config.openTabs = tabs;
        Config.activeTabIndex = tabs.length - 1;
        Fs.navigate(tabs[tabs.length - 1].path, false, "");
        // A new tab starts with the side panel and the tree, whatever the
        // folder of the tab or the tab before it says.
        Config.newTabView();
    }

    function closeTab(index) {
        if (index < 0 || index >= Config.openTabs.length || Config.openTabs.length < 2)
            return;
        saveActiveTab();
        var tabs = Config.openTabs.slice();
        tabs.splice(index, 1);
        Config.openTabs = tabs;
        var next = Config.activeTabIndex;
        if (index < next)
            next--;
        else if (index === next)
            next = Math.min(next, tabs.length - 1);
        Config.activeTabIndex = next;
        var tab = tabs[next];
        // The index can stay the same when the active tab itself is closed;
        // load the surviving tab's filters explicitly in that case.
        Config.setFilters(tab.filters ? tab.filters.slice() : []);
        Fs.navigate(tab.path || Quickshell.env("HOME"), false, tab.search || "");
    }

    function openInitialTabs() {
        var useStartup = Config.startupTabsMode !== "restore"
            && Config.startupTabs.length > 0
            && (Config.startupTabsMode === "every" || Config.startupTabsPending);

        if (useStartup) {
            var initialTabs = [];
            for (var i = 0; i < Config.startupTabs.length && initialTabs.length < Config.maxTabs; i++) {
                var path = String(Config.startupTabs[i] || "").trim();
                if (path.length > 0 && initialTabs.every(function (tab) { return tab.path !== path; })) {
                    initialTabs.push({ "id": "tab-" + Date.now() + "-" + i, "path": path, "search": "", "filters": [] });
                }
            }
            if (initialTabs.length > 0) {
                Config.openTabs = initialTabs;
                Config.activeTabIndex = 0;
                if (Config.startupTabsMode === "once")
                    Config.startupTabsPending = false;
            }
        }

        if (!Config.openTabs || Config.openTabs.length === 0) {
            Config.openTabs = [{
                "id": "tab-" + Date.now(),
                "path": Config.lastPath || Quickshell.env("HOME"),
                "search": "",
                "filters": []
            }];
            Config.activeTabIndex = 0;
        }
        Config.activeTabIndex = Math.max(0, Math.min(Config.activeTabIndex, Config.openTabs.length - 1));
    }

    function toggleSettings() {
        Config.showSettings = !Config.showSettings;
        titleBar.closeMenus();
    }

    function showNewFolder() {
        dialogs.inputValue = "";
        dialogs.type = "newfolder";
    }

    function showRename(entry) {
        if (!entry)
            return;
        dialogs.target = entry;
        dialogs.inputValue = entry.name;
        dialogs.type = "rename";
    }

    function showDelete() {
        if (Fs.selectedCount === 0)
            return;
        dialogs.type = "delete";
    }

    function showMove() {
        if (Fs.selectedCount === 0)
            return;
        dialogs.inputValue = Fs.path;
        dialogs.type = "move";
    }

    function showCopy() {
        if (Fs.selectedCount === 0)
            return;
        dialogs.inputValue = Fs.path;
        dialogs.type = "copy";
    }

    function showAbout() {
        dialogs.type = "about";
    }

    function showCategoryEditor() {
        categoryEditor.show();
    }

    function showDetailColumnsEditor() {
        detailColumnsEditor.show();
    }

    function showPeriodEditor() {
        settings.togglePeriodPanel();
    }

    function showPeriodsPanel() {
        Config.showSettings = true;
        settings.showPeriodManager();
    }

    function showShortcutSettings() {
        shortcutSettings.shown = true;
    }

    // The entries of the context menu. "Open with" is only offered for files,
    // a folder is opened by navigating to it.
    function contextMenuModel() {
        var items = [
            { "id": "open", "label": I18n.t("menu.open"), "icon": "external" },
            { "id": "edit", "label": I18n.t("menu.edit"), "icon": "pencil" }
        ];
        if (!contextEntry || !contextEntry.dir)
            items.push({ "id": "openwith", "label": I18n.t("menu.openWith"), "icon": "openwith" });
        // The photo viewer shows the images of the folder.
        if (Photos.isImage(contextEntry))
            items.push({ "id": "photoViewer", "label": I18n.t("menu.photoViewer"), "icon": "image" });
        items.push(
            { "id": "copypath", "label": I18n.t("menu.copyPath"), "icon": "copy" },
            { "id": "rename", "label": I18n.t("menu.rename"), "icon": "pencil" },
            { "id": "copy", "label": I18n.t("menu.copyTo"), "icon": "copy" },
            { "id": "move", "label": I18n.t("menu.moveTo"), "icon": "move" },
            { "id": "compress", "label": I18n.t("menu.compress"), "icon": "compress" },
            { "id": "extract-here", "label": I18n.t("menu.extractHere"), "icon": "extract" },
            { "id": "extract-to", "label": I18n.t("menu.extractTo"), "icon": "extract" },
            { "id": "trash", "label": I18n.t("menu.trash"), "icon": "trash" },
            { "id": "delete", "label": I18n.t("menu.deletePermanently"), "icon": "trash" }
        );
        return items;
    }

    function editPeriod(scope, id) {
        settings.editPeriod(scope, id);
    }

    function addPeriod(scope) {
        settings.addPeriod(scope);
    }

    // Toast -----------------------------------------------------------------
    Rectangle {
        id: toast
        property string message: ""
        property bool isError: false

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 52
        width: toastText.implicitWidth + 36
        height: 38
        radius: Theme.radiusSmall
        color: isError ? Theme.danger : Theme.surface
        border.width: 1
        border.color: isError ? Theme.danger : Theme.border
        opacity: message.length > 0 ? 1 : 0
        visible: opacity > 0
        z: 900

        Behavior on opacity {
            NumberAnimation {
                duration: 180
            }
        }

        Text {
            id: toastText
            anchors.centerIn: parent
            text: toast.message
            color: toast.isError ? Theme.accentText : Theme.text
            font.pixelSize: Theme.fontSize
        }

        Timer {
            id: toastTimer
            interval: 3200
            onTriggered: toast.message = ""
        }

        function show(text, error) {
            toast.message = text;
            toast.isError = error === true;
            toastTimer.restart();
        }
    }

    // Window ----------------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: Theme.bg
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        LayoutMirroring.enabled: I18n.rtl

        TitleBar {
            id: titleBar
            Layout.fillWidth: true
            Layout.preferredHeight: Math.max(34, Theme.toolbarSize)
            // Above the content so that button tooltips are not covered by
            // the file list.
            z: 50
            onCloseRequested: window.requestClose()
        }

        AddressBar {
            id: addressBar
            Layout.fillWidth: true
            Layout.preferredHeight: 36
        }

        // Toolbar above the location bar.
        Toolbar {
            id: aboveLocationBarToolbar
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.toolbarSize
            visible: Config.toolbarPosition === "aboveLocationBar"
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: Theme.spacingSmall
            spacing: 0
            LayoutMirroring.enabled: I18n.rtl

            // The buttons of the strip can stand beside the places.
            Toolbar {
                id: sideToolbar
                vertical: true
                visible: Config.toolbarPosition === "sidebar"
                Layout.preferredWidth: visible ? sideToolbar.contentWidth : 0
                Layout.fillHeight: true
                Layout.leftMargin: visible && I18n.rtl ? Theme.spacingSmall : 0
                Layout.rightMargin: visible && !I18n.rtl ? Theme.spacingSmall : 0
            }

            Sidebar {
                id: mainPanel
                Layout.preferredWidth: Config.showMainPanel ? Config.mainPanelWidth : 0
                Layout.fillHeight: true
                visible: Config.showMainPanel
            }

            ViewArea {
                id: viewArea
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Theme.spacing
                Layout.rightMargin: Theme.spacing
                Layout.bottomMargin: Theme.spacing
                onContextMenuRequested: (entry, point) => {
                    contextEntry = entry;
                    // Menus open from the pointer towards the reading
                    // direction: the right edge sits at the cursor in RTL.
                    var menuX = I18n.rtl ? point.x - contextMenu.width : point.x;
                    contextMenu.x = Math.max(4, Math.min(window.width - contextMenu.width - 8, menuX));
                    contextMenu.y = Math.max(4, Math.min(window.height - contextMenu.height - 8, point.y));
                    contextMenu.visible = true;
                }
            }

            // The photo viewer as a panel beside the files.
            PhotoViewer {
                id: photoPanel
                Layout.preferredWidth: Config.photoPanelWidth
                Layout.minimumWidth: Config.photoPanelWidth
                Layout.maximumWidth: Config.photoPanelWidth
                Layout.fillHeight: true
                visible: Config.photoViewerMode === "panel" && Photos.current.length > 0
            }

            // Toolbar on the right side of the folders/files view window.
            Toolbar {
                id: rightViewToolbar
                vertical: true
                visible: Config.toolbarPosition === "rightView"
                Layout.preferredWidth: visible ? rightViewToolbar.contentWidth : 0
                Layout.fillHeight: true
                Layout.leftMargin: visible && !I18n.rtl ? Theme.spacingSmall : 0
                Layout.rightMargin: visible && I18n.rtl ? Theme.spacingSmall : 0
            }
        }

        // Toolbar above the status bar.
        Toolbar {
            id: aboveStatusBarToolbar
            Layout.fillWidth: true
            Layout.preferredHeight: Theme.toolbarSize
            visible: Config.toolbarPosition === "aboveStatusBar"
        }

        StatusBar {
            id: statusBar
            Layout.fillWidth: true
            Layout.preferredHeight: Config.statusBarHeight
            visible: Config.showStatusBar
        }
    }

    // Context menu ----------------------------------------------------------
    MouseArea {
        anchors.fill: parent
        visible: contextMenu.visible
        z: 690
        acceptedButtons: Qt.LeftButton
        onClicked: contextMenu.visible = false
    }

    Rectangle {
        id: contextMenu
        width: 220
        height: menuColumn.implicitHeight + 10
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        visible: false
        z: 700

        Column {
            id: menuColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 1

            Repeater {
                model: contextMenuModel()

                delegate: Rectangle {
                    required property var modelData
                    width: menuColumn.width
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
                        anchors.leftMargin: I18n.rtl ? 8 : 8
                        anchors.right: I18n.rtl ? menuIcon.left : parent.right
                        anchors.rightMargin: I18n.rtl ? 8 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: modelData.id === "delete" ? Theme.danger : Theme.text
                        font.pixelSize: Theme.fontSize
                        horizontalAlignment: I18n.alignment
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            contextMenu.visible = false;
                            var entry = contextEntry;
                            switch (modelData.id) {
                            case "open":
                                Fs.openEntry(entry);
                                break;
                            case "edit":
                                Fs.editEntry(contextEntry);
                                break;
                            case "openwith":
                                dialogs.showOpenWith(contextEntry);
                                break;
                            case "photoViewer":
                                Photos.open(entry);
                                break;
                            case "copypath":
                                Helper.exec(["clipboard", entry.path], function (res) {
                                    if (res && res.ok)
                                        toast.show(I18n.t("menu.copiedPath"));
                                    else
                                        toast.show(I18n.t("menu.copyFailed"));
                                });
                                break;
                            case "rename":
                                window.showRename(entry);
                                break;
                            case "copy":
                                // A folder of the tree that was clicked is
                                // not part of the selection of the files.
                                if (Fs.selectedCount === 0)
                                    Fs.selectOnly(entry.path);
                                window.showCopy();
                                break;
                            case "move":
                                if (Fs.selectedCount === 0)
                                    Fs.selectOnly(entry.path);
                                window.showMove();
                                break;
                            case "compress":
                                dialogs.showCompress(entry);
                                break;
                            case "extract-here":
                                Helper.exec(["extract-here", entry.path], function (res) {
                                    if (res && res.ok)
                                        toast.show(I18n.t("menu.extracted"));
                                    else
                                        toast.show(I18n.t("menu.extractFailed"));
                                });
                                break;
                            case "extract-to":
                                if (Fs.selectedCount === 0)
                                    Fs.selectOnly(entry.path);
                                dialogs.inputValue = Fs.path;
                                dialogs.extractSource = entry.path;
                                dialogs.type = "extract-to";
                                break;
                            case "trash":
                                Fs.trashEntries(Fs.selected.length > 0 ? Fs.selected : [entry.path]);
                                break;
                            case "delete":
                                window.showDelete();
                                break;
                            }
                        }
                    }
                }
            }
        }
    }

    // Overlays --------------------------------------------------------------
    // A click beside the settings closes them. The title bar stays open so
    // that the buttons of the strip can still be used.
    MouseArea {
        id: clickAway
        anchors.top: parent.top
        anchors.topMargin: Math.max(34, Theme.toolbarSize)
        anchors.bottom: parent.bottom
        anchors.left: I18n.rtl ? settings.right : parent.left
        anchors.right: I18n.rtl ? parent.right : settings.left
        z: 590
        visible: Config.showSettings
        onClicked: {
            Config.showSettings = false;
            settings.closeDropdowns();
            titleBar.closeMenus();
        }
    }

    SettingsPanel {
        id: settings
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        z: 600
        onAboutRequested: window.showAbout()
        onDetailColumnsRequested: window.showDetailColumnsEditor()
    }

    Dialogs {
        id: dialogs
        anchors.fill: parent
        z: 800
    }

    CategoryEditor {
        id: categoryEditor
        anchors.fill: parent
        z: 820
    }

    DetailsColumnsEditor {
        id: detailColumnsEditor
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        onOpenChanged: {
            if (open)
                Config.showSettings = false;
        }
    }

    PeriodEditorWindow {
        id: periodEditorWindow
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        onOpenChanged: {
            if (open)
                Config.showSettings = false;
        }
    }

    ShortcutSettingsPanel {
        id: shortcutSettings
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        onShownChanged: {
            if (shown)
                Config.showSettings = false;
        }
    }

    // Window-scoped shortcuts stay active while a search or path input owns
    // focus. The keys can be changed in the settings, they are off while a
    // new key is waited for.
    Shortcut { id: escapeShortcut; sequence: Config.shortcutSequence("escape"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: {
        if (dialogs.active) dialogs.close();
        else if (contextMenu.visible) contextMenu.visible = false;
        else if (titleBar.menuOpen) titleBar.closeMenus();
        else if (settings.shown) Config.showSettings = false;
        else Fs.clearSelection();
    } }
    Shortcut { sequence: Config.shortcutSequence("delete"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: if (Fs.selectedCount > 0) window.showDelete() }
    Shortcut { sequence: Config.shortcutSequence("trash"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: if (Fs.selectedCount > 0) Fs.trashEntries(Fs.selected) }
    Shortcut { sequence: Config.shortcutSequence("rename"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: if (Fs.selectedCount === 1) window.showRename(Fs.selectedEntries()[0]) }
    Shortcut { sequence: Config.shortcutSequence("refresh"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.refresh() }
    Shortcut { sequence: Config.shortcutSequence("viewList"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Config.viewMode = "list" }
    Shortcut { sequence: Config.shortcutSequence("viewDetails"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Config.viewMode = "details" }
    Shortcut { sequence: Config.shortcutSequence("viewGrid"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Config.viewMode = "grid" }
    Shortcut { sequence: Config.shortcutSequence("viewCompact"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Config.viewMode = "compact" }
    Shortcut { sequence: Config.shortcutSequence("newFolder"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: window.showNewFolder() }
    Shortcut { sequence: Config.shortcutSequence("newTab"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: window.addTab() }
    Shortcut { sequence: Config.shortcutSequence("closeTab"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: window.closeTab(Config.activeTabIndex) }
    Shortcut { sequence: Config.shortcutSequence("search"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: addressBar.focusSearch() }
    Shortcut { sequence: Config.shortcutSequence("copy"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.copySelection() }
    Shortcut { sequence: Config.shortcutSequence("cut"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.cutSelection() }
    Shortcut { sequence: Config.shortcutSequence("paste"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.paste() }
    Shortcut { sequence: Config.shortcutSequence("copyTo"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: window.showCopy() }
    Shortcut { sequence: Config.shortcutSequence("moveTo"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: window.showMove() }
    Shortcut { sequence: Config.shortcutSequence("selectAll"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.selectAll() }
    Shortcut { sequence: Config.shortcutSequence("showHidden"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: {
        Config.showHidden = !Config.showHidden;
        Fs.applyFilter();
    } }
    Shortcut { sequence: Config.shortcutSequence("settings"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: window.toggleSettings() }
    Shortcut { sequence: Config.shortcutSequence("quit"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: window.requestClose() }
    Shortcut { sequence: Config.shortcutSequence("back"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Fs.goBack() }
    Shortcut { sequence: Config.shortcutSequence("forward"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Fs.goForward() }
    Shortcut { sequence: Config.shortcutSequence("up"); enabled: !Config.capturingShortcut && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.goUp() }
    Shortcut { sequence: Config.shortcutSequence("home"); enabled: !Config.capturingShortcut; context: Qt.WindowShortcut; onActivated: Fs.goHome() }

    // The tabs of the window, alt + 1 to 9 and alt + 0 for the tenth.
    Repeater {
        model: Config.maxTabs
        delegate: Item {
            required property int index
            // The shortcut itself is not an item, it lives in the window.
            Shortcut {
                sequence: Config.shortcutSequence("tab" + (parent.index + 1))
                enabled: !Config.capturingShortcut
                context: Qt.WindowShortcut
                onActivated: window.activateTab(parent.index)
            }
        }
    }

    Connections {
        target: Fs
        function onOverwriteConfirmationRequested(operation, paths, destination, conflicts) {
            dialogs.showOverwrite(operation, paths, destination, conflicts);
        }
        function onPathChanged() {
            Config.updateTab(Config.activeTabIndex, Fs.path, undefined);
        }
        function onSearchTextChanged() {
            // Keep the tab in sync while the user types so switching away and
            // back restores the current search even without a navigation.
            Config.updateTab(Config.activeTabIndex, undefined, Fs.searchText);
        }
        function onNotice(text) {
            toast.show(text, false);
        }
        function onError(text) {
            toast.show(text, true);
        }
    }

    Connections {
        target: Helper
        function onFailed(message) {
            toast.show(message, true);
        }
    }

    Component.onCompleted: {
        Config.load();
        Fs.loadPlaces();
        System.start();
    }

    Connections {
        target: Config
        function onSettingsLoaded() {
            window.openInitialTabs();
            window.activateTab(Config.activeTabIndex, false);
            // Give the file view keyboard focus on startup so arrow keys,
            // type-ahead and Escape work without clicking first.
            viewArea.forceActiveFocus();
        }
    }
}
