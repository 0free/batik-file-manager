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
    // The tabs that were closed, the newest last, so that the last one can
    // be brought back.
    property var closedTabs: []
    // The column of the details view the menu belongs to.
    property string contextColumn: ""
    // The dialogs of the window of the photo viewer. A question that comes
    // from there is asked in that window and not in this one.
    property var photoDialogs: null
    // The picture whose menu is open. The menu is drawn by this window, so
    // that it lies above the menu of the files.
    property var photoMenuTarget: null
    // The entry under the mouse. Its information is shown when the mouse has
    // rested a moment on it.
    property var hoverEntry: null
    // Where the mouse was the last time it moved over an entry.
    property point hoverPoint: Qt.point(0, 0)
    // The items of the open context menu. The menu of an entry and the menu
    // of the empty space of the view use the same list.
    property var menuItems: []
    // The items of the list beside the menu, for the items that have their
    // own list.
    property var subMenuItems: []

    // True while a text field or editor has focus. File actions must not fire
    // then, otherwise typing Delete/Ctrl+C would act on the file selection
    // instead of editing the text.
    // Nothing behind a modal dialog may be reached by the keyboard:
    // while a dialog is up the window shortcuts sleep, Escape alone
    // goes through (the dialog answers it first itself).
    readonly property bool dialogOpen: dialogs.active
        || (photoDialogs !== null && photoDialogs.active)
        || diskManager.open

    readonly property bool textEditing: {
        // The window of the shell is not the window of Qt, the item that has
        // the focus is asked of the window that holds the contents.
        var item = window.contentItem.Window.activeFocusItem;
        return !!(item && (typeof item.cursorPosition !== "undefined"
                           || typeof item.selectedText !== "undefined"));
    }

    readonly property bool settingsShown: settings.shown

    // The photo viewer stands over the whole view. The picture it shows is
    // then the only thing that is seen, so the keys that throw files away
    // work on that picture and not on the files of the list behind it.
    readonly property bool photoCoversView: Config.photoViewerMode === "view"
        && Photos.current.length > 0

    // The window has been in use, so the strip of icons may go away when the
    // window loses the focus.
    property bool windowUsed: false

    function requestClose() {
        // Closing the window ends the program. A window that is only hidden
        // keeps the instance lock, so a new launch would wait behind a window
        // that is not there. The settings are written first: quitting at
        // once would drop the changes of the last moment.
        window.visible = false;
        saveActiveTab();
        Config.saveTimer.stop();
        Config.foldersTimer.stop();
        if (!Config.loaded || !Config.settingsReadable) {
            Qt.quit();
            return;
        }
        Config.flush(function (settingsOk) {
            if (settingsOk === false) {
                // The settings could not be written. Staying lets the
                // save be tried again instead of losing the changes.
                window.visible = true;
                return;
            }
            Config.saveFolderSettings(function (foldersOk) {
                if (foldersOk === false) {
                    window.visible = true;
                    return;
                }
                Qt.quit();
            });
        });
    }

    function saveActiveTab() {
        Config.updateTab(Config.activeTabIndex, Fs.path, Fs.searchText, Config.filters);
        // The files that are picked out belong to the tab they were picked
        // out in, so that the tab shows them again when it is shown.
        var tab = Config.openTabs[Config.activeTabIndex];
        if (tab && tab.id) {
            Config.setTabSelection(tab.id, Fs.selected, Fs.anchorPath);
            // Keep the place the view stands at, so that the tab comes back
            // to it when it is shown again.
            Config.setTabPosition(tab.id, viewArea.viewPosition());
            // Keep the way back and forward of the tab, so that going back
            // stays in the folders of this tab.
            Config.setTabHistory(tab.id, Fs.history, Fs.historyIndex);
            // The search for similar files belongs to the tab too, so that
            // it runs again when the tab is shown again.
            Config.setTabSimilar(tab.id,
                Fs.similarSearch ? Fs.similarReference : null);
        }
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
        Config.applyTabView(tab);
        openTabFolder(tab);
    }

    // Open the folder of a tab and pick out the files that were picked out
    // in it, so that a tab shows the same files when it is shown again.
    function openTabFolder(tab) {
        if (!tab)
            return;
        var target = tab.path || Quickshell.env("HOME");
        var saved = Config.tabSelection(tab.id);
        // The files of the tab that is left are not picked out in the tab
        // that is shown.
        Fs.forgetSelection();
        // The files are picked out when the folder has been read, so that
        // only the files that are still there are picked out.
        Fs.pickOutAfterLoad(saved.paths, saved.anchor);
        // The view returns to the place it was left at, after the entries
        // of the tab have been read.
        viewArea.restoreViewPosition(Config.tabPosition(tab.id));
        // The tab goes back in its own folders, not in the folders of the
        // tab that was shown before it.
        var savedHistory = Config.tabHistory(tab.id);
        Fs.history = savedHistory.paths;
        Fs.historyIndex = Math.max(-1,
            Math.min(savedHistory.index, savedHistory.paths.length - 1));
        // The similar search of the tab that was shown is told before the
        // navigation, so that it does not leak into this tab when the
        // folder stays the same and the navigation stands still.
        var savedSimilar = Config.tabSimilarEntry(tab.id);
        Fs.similarSearch = false;
        Fs.similarReference = null;
        if (target.length > 0)
            Fs.navigate(target, false, tab.search || "");
        // A search for similar files that ran in this tab runs again. It
        // is told after the navigation, which clears it on the way into
        // the folder.
        if (savedSimilar) {
            Fs.similarReference = savedSimilar;
            Fs.similarSearch = true;
            Fs.refresh();
        }
    }

    // A new tab shows the home folder.
    function addTab() {
        if (Config.openTabs.length >= Config.maxTabs) {
            Fs.notice(I18n.t("tabs.maxReached", Config.maxTabs));
            return;
        }
        saveActiveTab();
        var tabs = Config.openTabs.slice();
        tabs.push({ "id": Config.newTabId(), "path": Fs.homeDir(), "search": "", "filters": [] });
        Config.openTabs = tabs;
        Config.activeTabIndex = tabs.length - 1;
        openTabFolder(tabs[tabs.length - 1]);
    }

    // A folder of the context menu opens in a tab of its own. The tab is
    // made like a new tab, only that it starts in the folder of the entry.
    function openInTab(entry) {
        if (!entry || !entry.dir)
            return;
        if (Config.openTabs.length >= Config.maxTabs) {
            Fs.notice(I18n.t("tabs.maxReached", Config.maxTabs));
            return;
        }
        saveActiveTab();
        var tabs = Config.openTabs.slice();
        tabs.push({ "id": Config.newTabId(), "path": entry.path, "search": "", "filters": [] });
        Config.openTabs = tabs;
        Config.activeTabIndex = tabs.length - 1;
        openTabFolder(tabs[tabs.length - 1]);
    }

    function closeTab(index) {
        if (index < 0 || index >= Config.openTabs.length || Config.openTabs.length < 2)
            return;
        saveActiveTab();
        var tabs = Config.openTabs.slice();
        var closed = tabs[index];
        // Remember the tab and what was picked out in it before it is
        // forgotten, so that it can be brought back afterwards.
        if (closed) {
            var remembered = {
                "index": index,
                "path": closed.path || "",
                "search": closed.search || "",
                "filters": closed.filters ? closed.filters.slice() : [],
                "selection": Config.tabSelection(closed.id),
                "position": Config.tabPosition(closed.id),
                "history": Config.tabHistory(closed.id),
                "similar": Config.tabSimilarEntry(closed.id)
            };
            if (closed.showTree !== undefined)
                remembered.showTree = closed.showTree;
            if (closed.showMainPanel !== undefined)
                remembered.showMainPanel = closed.showMainPanel;
            var history = closedTabs.slice();
            history.push(remembered);
            // Only the newest few are kept, an older tab is soon of no
            // account.
            if (history.length > 20)
                history = history.slice(history.length - 20);
            closedTabs = history;
        }
        tabs.splice(index, 1);
        // A tab that is closed takes the files that were picked out in it
        // with it.
        if (closed && closed.id) {
            Config.forgetTabSelection(closed.id);
            Config.forgetTabPosition(closed.id);
            Config.forgetTabHistory(closed.id);
            Config.forgetTabSimilar(closed.id);
        }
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
        Config.applyTabView(tab);
        openTabFolder(tab);
    }

    // Bring back the tab that was closed last. It comes back at the place
    // it stood in and picks out the files that were picked out in it.
    function restoreClosedTab() {
        if (closedTabs.length === 0)
            return;
        if (Config.openTabs.length >= Config.maxTabs) {
            Fs.notice(I18n.t("tabs.maxReached", Config.maxTabs));
            return;
        }
        var saved = closedTabs[closedTabs.length - 1];
        // The tab that is shown now keeps its place and its files before
        // the older one is put beside it.
        saveActiveTab();
        var tab = {
            "id": Config.newTabId(),
            "path": saved.path || Quickshell.env("HOME"),
            "search": saved.search || "",
            "filters": saved.filters ? saved.filters.slice() : []
        };
        if (saved.showTree !== undefined)
            tab.showTree = saved.showTree;
        if (saved.showMainPanel !== undefined)
            tab.showMainPanel = saved.showMainPanel;
        var tabs = Config.openTabs.slice();
        var at = saved.index !== undefined ? saved.index : tabs.length;
        at = Math.max(0, Math.min(at, tabs.length));
        tabs.splice(at, 0, tab);
        Config.openTabs = tabs;
        Config.activeTabIndex = at;
        // The files are put back before the folder is shown, so that the
        // tab picks them out as it loads.
        if (saved.selection)
            Config.setTabSelection(tab.id, saved.selection.paths, saved.selection.anchor);
        if (saved.position)
            Config.setTabPosition(tab.id, saved.position);
        if (saved.history)
            Config.setTabHistory(tab.id, saved.history.paths, saved.history.index);
        if (saved.similar)
            Config.setTabSimilar(tab.id, saved.similar);
        closedTabs = closedTabs.slice(0, closedTabs.length - 1);
        Config.setFilters(tab.filters.slice());
        Config.applyTabView(tab);
        openTabFolder(tab);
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
                    initialTabs.push({ "id": Config.newTabId(), "path": path, "search": "", "filters": [] });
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
                "id": Config.newTabId(),
                "path": Config.lastPath || Quickshell.env("HOME"),
                "search": "",
                "filters": []
            }];
            Config.activeTabIndex = 0;
        }
        Config.activeTabIndex = Math.max(0, Math.min(Config.activeTabIndex, Config.openTabs.length - 1));
    }

    // A launch that named a file or a folder (the batik launchers of the
    // desktop pass them in the environment, see the start script): open
    // what was asked for, in the window that belongs to it.
    function handleLaunchRequest() {
        var mode = Quickshell.env("BATIK_OPEN_MODE") || "";
        if (mode.length === 0)
            return false;
        var raw = Quickshell.env("BATIK_OPEN_PATHS") || "";
        // The start script joins the paths with the unit separator
        // (a name cannot hold it); old newline joins still work.
        var paths = raw.split("\u001f").filter(function (p) { return p.length > 0; });
        if (paths.length === 1 && paths[0].indexOf("\n") >= 0)
            paths = paths[0].split("\n").filter(function (p) { return p.length > 0; });
        if (paths.length === 0)
            return false;
        var path = paths[0];
        Helper.exec(["stat", path], function (res) {
            if (!res || !res.ok || !res.entry)
                return;
            var entry = res.entry;
            var parent = Fs.parentDirOf(path);
            var goToParent = function () {
                if (parent.length > 0 && parent !== Fs.path)
                    Fs.navigate(parent);
            };
            if (mode === "photo") {
                goToParent();
                Photos.open(entry, "window");
            } else if (mode === "video") {
                goToParent();
                Videos.open(entry);
            } else if (mode === "audio") {
                goToParent();
                Audios.open(entry);
            } else if (mode === "archive") {
                goToParent();
                Archive.open(entry);
            } else if (entry.dir) {
                Fs.navigate(path);
            } else if (Photos.isImage(entry)) {
                goToParent();
                Photos.open(entry, "window");
            } else if (Videos.isVideo(entry)) {
                goToParent();
                Videos.open(entry);
            } else if (Audios.isAudio(entry)) {
                goToParent();
                Audios.open(entry);
            } else if (Fs.isArchive(entry)) {
                goToParent();
                Archive.open(entry);
            } else {
                goToParent();
                Fs.openEntry(entry);
            }
        }, true);
        return true;
    }

    function toggleSettings() {
        Config.showSettings = !Config.showSettings;
        titleBar.closeMenus();
    }

    function showNewFolder() {
        titleBar.closeMenus();
        dialogs.inputValue = "";
        dialogs.type = "newfolder";
    }

    function showRename(entry) {
        dialogs.showRename(entry);
    }

    // The paths the menu of an entry works on. A folder of the tree is not
    // part of the selection of the files, so the menu of it works on that
    // folder alone. In the view the entry is selected by the right click and
    // a selection of several files stays whole.
    function contextPaths() {
        if (!contextEntry)
            return Fs.selected.slice();
        if (contextEntry.tree)
            return [contextEntry.path];
        if (Fs.selected.length > 0 && Fs.isSelected(contextEntry.path))
            return Fs.selected.slice();
        return [contextEntry.path];
    }

    function showDelete(paths) {
        var list = (paths && paths.length > 0) ? paths.slice() : Fs.selected.slice();
        if (list.length === 0)
            return;
        dialogs.showDelete(list);
    }

    function showMove(paths) {
        var list = (paths && paths.length > 0) ? paths.slice() : Fs.selected.slice();
        if (list.length === 0)
            return;
        dialogs.showMove(list);
    }

    function showCopy(paths) {
        var list = (paths && paths.length > 0) ? paths.slice() : Fs.selected.slice();
        if (list.length === 0)
            return;
        dialogs.showCopy(list);
    }

    function showAbout() {
        titleBar.closeMenus();
        dialogs.type = "about";
    }

    function showCategoryEditor() {
        categoryEditor.show();
    }

    function showDetailColumnsEditor() {
        detailColumnsEditor.show();
    }

    function showDevicesPanel() {
        devicesPanel.show();
    }

    function showDiskManager() {
        titleBar.closeMenus();
        devicesPanel.close();
        Config.showSettings = false;
        diskManager.show();
    }

    function showPeriodsPanel() {
        titleBar.closeMenus();
        Config.showSettings = true;
        settings.showPeriodManager();
    }

    function showShortcutSettings() {
        titleBar.closeMenus();
        shortcutSettings.shown = true;
    }

    // The entries of the context menu. "Open with" is only offered for files,
    // a folder is opened by navigating to it.
    // The columns of the details view that can be moved: the date columns
    // always stand at the end.
    function movableColumns() {
        var columns = Config.columnsForFilter();
        var keys = [];
        for (var i = 0; i < columns.length; i++) {
            if (columns[i].key !== "modified" && columns[i].key !== "created")
                keys.push(columns[i].key);
        }
        return keys;
    }

    // The menu of the title of a column of the details view: the order of
    // the files, the column itself and the place of the column.
    function columnMenuModel(key) {
        var sortKey = Config.detailSortKey(key);
        var sorted = Config.sortKey === sortKey;
        var items = [
            { "id": "columnasc", "label": I18n.t("sort.ascending"),
              "icon": "up", "checked": sorted && Config.sortOrder !== "desc" },
            { "id": "columndesc", "label": I18n.t("sort.descending"),
              "icon": "down", "checked": sorted && Config.sortOrder === "desc" },
            { "id": "sep" }
        ];
        // The name of the files is always there, it cannot be hidden and it
        // cannot be moved. The date columns stand at the end of the view,
        // they cannot be moved either. A column that is not in the settings
        // (the place of the files while searching) cannot be hidden either.
        var columns = Config.columnsForFilter();
        var known = false;
        for (var c = 0; c < columns.length; c++) {
            if (columns[c].key === key)
                known = true;
        }
        var middle = [];
        if (known && key !== "modified" && key !== "created") {
            middle.push({ "id": "columnhide", "label": I18n.t("menu.hideColumn"),
                         "icon": "minus" });
            // The place of the column among the columns that can be moved.
            var movable = movableColumns();
            var index = movable.indexOf(key);
            // The columns stand in the reading order: in a right to left
            // language the column that comes earlier stands at the right.
            var earlier = I18n.rtl ? "menu.moveColumnRight" : "menu.moveColumnLeft";
            var later = I18n.rtl ? "menu.moveColumnLeft" : "menu.moveColumnRight";
            if (index > 0)
                middle.push({ "id": "columnprev", "label": I18n.t(earlier),
                             "icon": "back", "mirrored": I18n.rtl });
            if (index >= 0 && index < movable.length - 1)
                middle.push({ "id": "columnnext", "label": I18n.t(later),
                             "icon": "forward", "mirrored": I18n.rtl });
        }
        for (var m = 0; m < middle.length; m++)
            items.push(middle[m]);
        // The line between the parts of the menu comes only when there is
        // something between them.
        if (middle.length > 0)
            items.push({ "id": "sep" });
        // The columns that can still be added to the view. They stand in a
        // list beside the menu.
        var addable = Config.addableDetailColumns();
        if (addable.length > 0) {
            var addItems = [];
            for (var a = 0; a < addable.length; a++)
                addItems.push({ "id": "addcolumn:" + addable[a].key,
                                "label": I18n.t(addable[a].label) });
            items.push({ "id": "columnadd", "label": I18n.t("menu.addColumn"),
                         "icon": "plus", "items": addItems });
        }
        items.push({ "id": "columneditor", "label": I18n.t("settings.detailColumns"),
                     "icon": "sidebar" });
        return items;
    }

    function contextMenuModel() {
        // The work at hand comes first, the same five actions as the strip
        // of icons over the files.
        var items = [
            { "id": "clipcopy", "label": I18n.t("address.copy"), "icon": "copy" },
            { "id": "clippaste", "label": I18n.t("address.paste"), "icon": "paste" },
            { "id": "clipcut", "label": I18n.t("address.cut"), "icon": "cut" },
            { "id": "rename", "label": I18n.t("menu.rename"), "icon": "pencil" },
            { "id": "delete", "label": I18n.t("menu.deletePermanently"), "icon": "trash" },
            { "id": "sep" },
            { "id": "open", "label": I18n.t("menu.open"), "icon": "external" }
        ];
        // While searching, the file may lie in another folder than the one
        // that is shown: the menu offers to go to the folder that holds it.
        if (Fs.searchText.trim().length > 0 && contextEntry && !contextEntry.dir)
            items.push({ "id": "openfolder", "label": I18n.t("menu.openFolder"), "icon": "folderopen" });
        // A folder can be opened in a new tab of its own, a file has no use
        // for it.
        if (contextEntry && contextEntry.dir)
            items.push({ "id": "openintab", "label": I18n.t("menu.openInTab"), "icon": "foldernew" });
        if (!contextEntry || !contextEntry.dir) {
            // A picture that the built-in editor can write says so, so that
            // "Edit" is not mistaken for the text editor.
            items.push({ "id": "edit",
                "label": PhotoEditor.canEdit(contextEntry)
                    ? I18n.t("imageEdit.open") : I18n.t("menu.edit"),
                "icon": "pencil" });
            items.push({ "id": "openwith", "label": I18n.t("menu.openWith"), "icon": "openwith" });
        }
        // The photo viewer shows the images of the folder.
        if (Photos.isImage(contextEntry))
            items.push({ "id": "photoViewer", "label": I18n.t("menu.photoViewer"), "icon": "image" });
        // The player of the file manager shows the video.
        if (Videos.isVideo(contextEntry))
            items.push({ "id": "videoPlayer", "label": I18n.t("menu.videoPlayer"), "icon": "play" });
        // The player of the file manager shows the sound.
        if (Audios.isAudio(contextEntry))
            items.push({ "id": "audioPlayer", "label": I18n.t("menu.audioPlayer"), "icon": "volume" });
        items.push(
            { "id": "copypath", "label": I18n.t("menu.copyPath"), "icon": "copy" },
            { "id": "copy", "label": I18n.t("menu.copyTo"), "icon": "copy" },
            { "id": "move", "label": I18n.t("menu.moveTo"), "icon": "move" },
            { "id": "compress", "label": I18n.t("menu.compress"), "icon": "compress" }
        );
        // Only a file that is an archive can be unpacked, the other files
        // have nothing to extract.
        if (Fs.isArchive(contextEntry)) {
            items.push(
                { "id": "extract-to-folder", "label": I18n.t("menu.extractToFolder"), "icon": "foldernew" },
                { "id": "extract-here", "label": I18n.t("menu.extractHere"), "icon": "extract" },
                { "id": "extract-to", "label": I18n.t("menu.extractTo"), "icon": "extract" }
            );
        }
        items.push(
            { "id": "details", "label": I18n.t("menu.details"), "icon": "info" },
            { "id": "trash", "label": I18n.t("menu.trash"), "icon": "trash" }
        );
        return items;
    }

    // The entries of the menu that opens on the empty space of the view: the
    // views of the files, the order of them and the other things of the
    // folder.
    function backgroundMenuModel() {
        var items = [
            { "id": "clippaste", "label": I18n.t("address.paste"), "icon": "paste" },
            {
                "id": "view", "label": I18n.t("menu.view"), "icon": "grid",
                "items": [
                    { "id": "viewlist", "label": I18n.t("nav.viewList"), "icon": "list",
                        "checked": Config.viewMode === "list" },
                    { "id": "viewdetails", "label": I18n.t("nav.viewDetails"), "icon": "details",
                        "checked": Config.viewMode === "details" },
                    { "id": "viewgrid", "label": I18n.t("nav.viewGrid"), "icon": "grid",
                        "checked": Config.viewMode === "grid" },
                    { "id": "viewcompact", "label": I18n.t("nav.viewCompact"), "icon": "compact",
                        "checked": Config.viewMode === "compact" }
                ]
            },
            {
                "id": "sort", "label": I18n.t("sort.by"), "icon": "sort",
                "items": [
                    { "id": "sortname", "label": I18n.t("sort.name"),
                        "checked": Config.sortKey === "name" },
                    { "id": "sortsize", "label": I18n.t("sort.size"),
                        "checked": Config.sortKey === "size" },
                    { "id": "sortmtime", "label": I18n.t("sort.mtime"),
                        "checked": Config.sortKey === "mtime" },
                    { "id": "sorttype", "label": I18n.t("sort.type"),
                        "checked": Config.sortKey === "type" },
                    { "id": "sortext", "label": I18n.t("sort.ext"),
                        "checked": Config.sortKey === "ext" }
                ]
            },
            {
                "id": "sortother", "label": I18n.t("sort.other"), "icon": "sort",
                "items": [
                    { "id": "sortctime", "label": I18n.t("column.created"),
                        "checked": Config.sortKey === "ctime" },
                    { "id": "sortlocation", "label": I18n.t("column.location"),
                        "checked": Config.sortKey === "location" },
                    { "id": "sortdimensions", "label": I18n.t("column.dimensions"),
                        "checked": Config.sortKey === "dimensions" },
                    { "id": "sortwidth", "label": I18n.t("sort.frameWidth"),
                        "checked": Config.sortKey === "width" },
                    { "id": "sortheight", "label": I18n.t("sort.frameHeight"),
                        "checked": Config.sortKey === "height" },
                    { "id": "sortbitrate", "label": I18n.t("column.bitrate"),
                        "checked": Config.sortKey === "bitrate" },
                    { "id": "sortduration", "label": I18n.t("column.duration"),
                        "checked": Config.sortKey === "duration" },
                    { "id": "sortperms", "label": I18n.t("column.permissions"),
                        "checked": Config.sortKey === "perms" },
                ]
            },
            {
                "id": "order", "label": I18n.t("menu.order"), "icon": "sort",
                "items": [
                    { "id": "ascending", "label": I18n.t("sort.ascending"),
                        "checked": Config.sortOrder === "asc" },
                    { "id": "descending", "label": I18n.t("sort.descending"),
                        "checked": Config.sortOrder === "desc" }
                ]
            }
        ];
        items.push(
            { "id": "showHidden", "label": I18n.t("nav.showHidden"), "icon": "file",
                "checked": Config.showHidden },
            { "id": "showExtensions", "label": I18n.t("nav.showExtensions"), "icon": "tag",
                "checked": Config.showExtensions },
            { "id": "foldersFirst", "label": I18n.t("nav.foldersFirst"), "icon": "foldernew",
                "checked": Config.foldersFirst },
            { "id": "showTree", "label": I18n.t("nav.viewTree"), "icon": "tree",
                "checked": Config.showTree }
        );
        // The photo viewer shows the images of the folder.
        if (Photos.images.length > 0)
            items.push({ "id": "photos", "label": I18n.t("menu.photoViewer"), "icon": "image" });
        items.push(
            { "id": "refresh", "label": I18n.t("nav.refresh"), "icon": "refresh" },
            { "id": "newfolder", "label": I18n.t("nav.newFolder"), "icon": "foldernew" }
        );
        return items;
    }

    // What an item of a context menu does. The ids of the two menus do not
    // collide.
    function menuAction(id) {
        // A column that is added carries its name in its own id.
        if (id.indexOf("addcolumn:") === 0) {
            var added = id.substring("addcolumn:".length);
            var addScopes = Config.detailColumnScopes();
            for (var a = 0; a < addScopes.length; a++)
                Config.addDetailColumnForScope(addScopes[a], added);
            return;
        }
        switch (id) {
        case "open":
            Fs.openEntry(contextEntry);
            break;
        case "openfolder": {
            // The folder that holds the file is opened, the search is left
            // and the file is picked out, so that the user sees where it was.
            var holder = Fs.parentOf(contextEntry.path);
            if (holder.length > 0) {
                Fs.selectAfterLoad = contextEntry.path;
                Fs.navigate(holder);
            }
            break;
        }
        case "openintab":
            window.openInTab(contextEntry);
            break;
        case "devicemount":
            mainPanel.deviceMount();
            break;
        case "deviceunmount":
            mainPanel.deviceUnmount();
            break;
        case "deviceeject":
            mainPanel.deviceEject();
            break;
        case "edit":
            if (PhotoEditor.canEdit(contextEntry))
                PhotoEditor.open(contextEntry);
            else if (Editor.canOpen(contextEntry))
                Editor.open(contextEntry);
            else
                Fs.editEntry(contextEntry);
            break;
        case "openwith":
            dialogs.showOpenWith(contextEntry);
            break;
        case "editor":
            Editor.open(contextEntry);
            break;
        case "photoViewer":
            Photos.open(contextEntry);
            break;
        case "videoPlayer":
            Videos.open(contextEntry);
            break;
        case "audioPlayer":
            Audios.open(contextEntry);
            break;
        case "columnasc":
            Config.sortKey = Config.detailSortKey(window.contextColumn);
            Config.sortOrder = "asc";
            Fs.applyFilter();
            break;
        case "columndesc":
            Config.sortKey = Config.detailSortKey(window.contextColumn);
            Config.sortOrder = "desc";
            Fs.applyFilter();
            break;
        case "columnhide": {
            var hideScopes = Config.detailColumnScopes();
            for (var h = 0; h < hideScopes.length; h++)
                Config.setDetailColumnVisibleForScope(hideScopes[h],
                    window.contextColumn, false);
            break;
        }
        case "columnprev":
        case "columnnext": {
            var delta = id === "columnprev" ? -1 : 1;
            var scopes = Config.detailColumnScopes();
            for (var s = 0; s < scopes.length; s++) {
                // The order the view shows, the date columns stand at the
                // end and do not move.
                var list = Config.detailColumnOrderForScope(scopes[s]);
                var movable = [];
                for (var m = 0; m < list.length; m++) {
                    if (list[m] !== "modified" && list[m] !== "created")
                        movable.push(list[m]);
                }
                var at = movable.indexOf(window.contextColumn);
                if (at === -1)
                    continue;
                var to = at + delta;
                if (to < 0 || to >= movable.length)
                    continue;
                movable.splice(at, 1);
                movable.splice(to, 0, window.contextColumn);
                // The columns that moved take the places of the others, the
                // date columns keep theirs.
                var out = [];
                var next = 0;
                for (var l = 0; l < list.length; l++) {
                    if (list[l] === "modified" || list[l] === "created")
                        out.push(list[l]);
                    else
                        out.push(movable[next++]);
                }
                Config.setDetailColumnOrderForScope(scopes[s], out);
            }
            break;
        }
        case "columneditor":
            window.showDetailColumnsEditor();
            break;
        case "clipcopy":
            Fs.copyPaths(window.contextPaths());
            break;
        case "clipcut":
            Fs.cutPaths(window.contextPaths());
            break;
        case "clippaste":
            Fs.paste();
            break;
        case "copypath":
            Helper.exec(["clipboard", contextEntry.path], function (res) {
                if (res && res.ok)
                    toast.show(I18n.t("menu.copiedPath"));
                else
                    toast.show(I18n.t("menu.copyFailed"));
            });
            break;
        case "rename":
            window.showRename(contextEntry);
            break;
        case "copy":
            window.showCopy(window.contextPaths());
            break;
        case "move":
            window.showMove(window.contextPaths());
            break;
        case "compress":
            dialogs.showCompress(contextEntry);
            break;
        case "extract-to-folder":
            Archive.extractToFolder(contextEntry.path, "main");
            break;
        case "extract-here":
            Archive.extractHere(contextEntry.path, "main");
            break;
        case "extract-to":
            dialogs.inputValue = Fs.path;
            dialogs.extractSource = contextEntry.path;
            dialogs.type = "extract-to";
            break;
        case "details":
            dialogs.showDetails(contextEntry);
            break;
        case "trash":
            Fs.trashEntries(window.contextPaths());
            break;
        case "delete":
            window.showDelete(window.contextPaths());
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
        case "sortname":
            Config.sortKey = "name";
            break;
        case "sortsize":
            Config.sortKey = "size";
            break;
        case "sortmtime":
            Config.sortKey = "mtime";
            break;
        case "sorttype":
            Config.sortKey = "type";
            break;
        case "sortext":
            Config.sortKey = "ext";
            break;
        case "sortctime":
            Config.sortKey = "ctime";
            break;
        case "sortlocation":
            Config.sortKey = "location";
            break;
        case "sortdimensions":
            Config.sortKey = "dimensions";
            break;
        case "sortwidth":
            Config.sortKey = "width";
            break;
        case "sortheight":
            Config.sortKey = "height";
            break;
        case "sortbitrate":
            Config.sortKey = "bitrate";
            break;
        case "sortduration":
            Config.sortKey = "duration";
            break;
        case "sortperms":
            Config.sortKey = "perms";
            break;
        case "ascending":
            Config.sortOrder = "asc";
            break;
        case "descending":
            Config.sortOrder = "desc";
            break;
        case "showHidden":
            Config.showHidden = !Config.showHidden;
            break;
        case "showExtensions":
            Config.showExtensions = !Config.showExtensions;
            break;
        case "foldersFirst":
            Config.foldersFirst = !Config.foldersFirst;
            break;
        case "showTree":
            Config.showTree = !Config.showTree;
            break;
        case "photos":
            if (Photos.images.length > 0)
                Photos.open(Photos.images[0]);
            break;
        case "refresh":
            Fs.refresh();
            break;
        case "newfolder":
            window.showNewFolder();
            break;
        }
    }

    // Open a context menu at the given place of the window.
    function openContextMenu(items, point) {
        // The menu of a picture goes away, the two of them would lie over
        // one another.
        closePhotoMenu();
        // An open window of toolbar icons goes away when a menu opens, the
        // two of them would lie over one another.
        titleBar.closeMenus();
        menuItems = items;
        closeSubMenu();
        menuPoint = point;
        // The information of the entry goes away when the menu of the entry
        // opens, the two of them would lie over one another.
        hideEntryInfo();
        // The items of the menu are made in the next round, the menu is shown
        // when they are there.
        menuShowTimer.restart();
    }

    // Where the menu of the last open stands.
    property point menuPoint: Qt.point(0, 0)

    Timer {
        id: menuShowTimer
        interval: 0
        repeat: false
        onTriggered: {
            contextMenu.visible = true;
            // Menus open from the pointer towards the reading direction: the
            // right edge sits at the cursor in RTL.
            var menuX = I18n.rtl ? menuPoint.x - contextMenu.width : menuPoint.x;
            contextMenu.x = Math.max(4, Math.min(window.width - contextMenu.width - 8, menuX));
            contextMenu.y = Math.max(4, Math.min(window.height - contextMenu.height - 8, menuPoint.y));
        }
    }

    // Show the list of an item beside the menu. The list stands at the place
    // of the item.
    function openSubMenu(items, y) {
        subMenuItems = items;
        subMenuPoint = y;
        // The items of the list are made in the next round, the list is shown
        // when they are there.
        subMenuShowTimer.restart();
    }

    // Where the list of an item stands in the menu.
    property real subMenuPoint: 0

    Timer {
        id: subMenuShowTimer
        interval: 0
        repeat: false
        onTriggered: {
            subMenu.visible = true;
            subMenu.y = Math.max(4, Math.min(window.height - subMenu.height - 8,
                contextMenu.y + subMenuPoint));
            var x = I18n.rtl ? contextMenu.x - subMenu.width : contextMenu.x + contextMenu.width;
            // When there is no room beside the menu, the list opens over it.
            if (x < 4)
                x = contextMenu.x + contextMenu.width;
            else if (x + subMenu.width > window.width - 4)
                x = Math.max(4, contextMenu.x - subMenu.width);
            subMenu.x = x;
        }
    }

    function closeSubMenu() {
        subMenu.visible = false;
        subMenuItems = [];
    }

    function closeContextMenus() {
        contextMenu.visible = false;
        closeSubMenu();
        closePhotoMenu();
    }

    // The menu of a picture is drawn by this window: the menu of the files
    // belongs to the window and lies above everything the window shows.
    function showPhotoMenu(items, entry, point, viewer) {
        // The menu of the files goes away, also the one that is about to
        // open.
        menuShowTimer.stop();
        contextMenu.visible = false;
        closeSubMenu();
        window.photoMenuTarget = viewer;
        photoMenu.show(items, entry, point);
    }

    function closePhotoMenu() {
        photoMenu.close();
        var target = window.photoMenuTarget;
        window.photoMenuTarget = null;
        if (target && target.closeMenu)
            target.closeMenu();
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

        // Holding Alt shows the number of the switching key on the tabs.
        // The keys are only watched here, never taken: every key goes on
        // to the item that has it and to the shortcuts as before.
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_Alt || (event.modifiers & Qt.AltModifier)) {
                Fs.altKeyHeld = true;
                altHeldTimer.restart();
            }
        }
        Keys.onReleased: (event) => {
            if (event.key === Qt.Key_Alt || !(event.modifiers & Qt.AltModifier)) {
                Fs.altKeyHeld = false;
                altHeldTimer.stop();
            }
        }

        TitleBar {
            id: titleBar
            Layout.fillWidth: true
            Layout.preferredHeight: titleBar.implicitHeight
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
            wanted: Config.toolbarPosition === "aboveLocationBar"
            away: Config.toolbarAway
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
                wanted: Config.toolbarPosition === "sidebar"
                away: Config.toolbarAway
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
                menuHost: window
                onDevicesPanelRequested: window.showDevicesPanel()
            }

            ViewArea {
                id: viewArea
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.leftMargin: Theme.spacing
                Layout.rightMargin: Theme.spacing
                Layout.bottomMargin: Theme.spacing
                dialogsHost: dialogs
                toastHost: toast
                menuHost: window
                onContextMenuRequested: (entry, point) => {
                    contextEntry = entry;
                    window.openContextMenu(contextMenuModel(), point);
                }
                onColumnMenuRequested: (key, point) => {
                    window.contextColumn = key;
                    window.openContextMenu(window.columnMenuModel(key), point);
                }
                onBackgroundContextMenuRequested: (point) => {
                    contextEntry = null;
                    window.openContextMenu(backgroundMenuModel(), point);
                }
                onHoverRequested: (entry, point) => window.showEntryInfo(entry, point)
                onHoverMoved: (point) => window.moveEntryInfo(point)
                onHoverEnded: window.hideEntryInfo()
            }

            // The photo viewer as a panel beside the files. Its width can be
            // changed with the edge that lies next to the files.
            PhotoViewer {
                id: photoPanel
                Layout.preferredWidth: Config.photoPanelWidth
                Layout.minimumWidth: 240
                Layout.maximumWidth: 1200
                Layout.fillHeight: true
                visible: Config.photoViewerMode === "panel" && Photos.current.length > 0
                // The viewer reads its pictures only when it stands on the screen.
                wantsPictures: visible
                dialogsHost: dialogs
                toastHost: toast
                menuHost: window
            }

            // Toolbar on the right side of the folders/files view window.
            Toolbar {
                id: rightViewToolbar
                vertical: true
                wanted: Config.toolbarPosition === "rightView"
                away: Config.toolbarAway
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
            wanted: Config.toolbarPosition === "aboveStatusBar"
            away: Config.toolbarAway
        }

        StatusBar {
            id: statusBar
            Layout.fillWidth: true
            Layout.preferredHeight: Config.statusBarHeight
            visible: Config.showStatusBar
        }
    }

    // The picture of a work floats over the files, so that it takes no room
    // from them. The words of the work come when the mouse rests on it.
    Row {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: Theme.spacing
        anchors.bottomMargin: (Config.showStatusBar ? Config.statusBarHeight : 0)
            + (Config.toolbarPosition === "aboveStatusBar" && !Config.toolbarAway
                ? Theme.toolbarSize : 0)
            + Theme.spacingSmall
        spacing: Theme.spacingSmall

        // One picture for the work of this window, one for the work that
        // the helper does in the background.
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

    // The strip of icons goes away when the window is not used any more. It
    // waits a moment first, so that a short trip to another window does not
    // take the buttons away.
    Timer {
        id: toolbarTimer
        interval: 2000
        repeat: false
        onTriggered: Config.toolbarAway = true
    }

    Connections {
        target: titleBar.Window
        function onActiveChanged() {
            if (!titleBar.Window)
                return;
            if (titleBar.Window.active) {
                // The window is used again, the buttons come back.
                toolbarTimer.stop();
                Config.toolbarAway = false;
                window.windowUsed = true;
            } else if (Config.toolbarAutoHide && window.windowUsed) {
                // The window has been in use, it may go out of the focus now.
                toolbarTimer.restart();
            }
        }
    }

    // Context menu ----------------------------------------------------------
    MouseArea {
        anchors.fill: parent
        visible: contextMenu.visible || photoMenu.open
        z: 690
        acceptedButtons: Qt.LeftButton
        onClicked: window.closeContextMenus()
    }

    // The menu of a picture. It lies above the menu of the files, so that a
    // menu that is already open cannot hide it.
    PhotoMenu {
        id: photoMenu
        anchors.fill: parent
        z: 701
        onChosen: (id) => {
            var target = window.photoMenuTarget;
            window.closePhotoMenu();
            if (target)
                target.menuAction(id);
        }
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
        // The menu grows with its items, it must stay inside the window.
        onHeightChanged: {
            if (visible)
                y = Math.max(4, Math.min(window.height - height - 8, y));
        }

        Column {
            id: menuColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 1

            Repeater {
                model: window.menuItems

                delegate: Rectangle {
                    id: menuItem
                    required property var modelData
                    readonly property bool separator: modelData.id === "sep"
                    width: menuColumn.width
                    height: separator ? 9 : 30
                    radius: Theme.radiusSmall
                    color: !separator && itemMouse.containsMouse
                        ? Theme.surfaceHover : "transparent"

                    // A thin line between the parts of the menu.
                    Rectangle {
                        visible: modelData.id === "sep"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        height: 1
                        color: Theme.border
                    }

                    Icon {
                        id: menuIcon
                        visible: !menuItem.separator
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        iconSize: 16
                        source: modelData.icon ? Icons.file(modelData.icon) : ""
                        mirrored: modelData.mirrored === true
                    }

                    // A mark at the other side: a tick for the item that is
                    // active, a chevron for the item that has its own list.
                    Icon {
                        id: menuMark
                        readonly property bool hasList: !!(modelData.items
                            && modelData.items.length > 0)
                        anchors.left: I18n.rtl ? parent.left : undefined
                        anchors.right: I18n.rtl ? undefined : parent.right
                        anchors.leftMargin: I18n.rtl ? 6 : 0
                        anchors.rightMargin: I18n.rtl ? 0 : 6
                        anchors.verticalCenter: parent.verticalCenter
                        width: (modelData.checked === true || hasList) ? 16 : 0
                        height: 16
                        iconSize: 16
                        visible: width > 0
                        source: modelData.checked === true
                            ? Icons.file("check") : Icons.file("chevright")
                        mirrored: I18n.rtl
                    }

                    Text {
                        visible: !menuItem.separator
                        anchors.left: I18n.rtl ? menuMark.right : menuIcon.right
                        anchors.leftMargin: 8
                        anchors.right: I18n.rtl ? menuIcon.left : menuMark.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label !== undefined ? modelData.label : ""
                        color: modelData.id === "delete" ? Theme.danger : Theme.text
                        font.pixelSize: Theme.fontSize
                        horizontalAlignment: I18n.alignment
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        enabled: !menuItem.separator
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: {
                            if (menuMark.hasList)
                                window.openSubMenu(modelData.items,
                                    itemMouse.mapToItem(contextMenu, 0, 0).y);
                            else
                                window.closeSubMenu();
                        }
                        onClicked: {
                            // An item with its own list stays open, the list
                            // beside it holds the choices.
                            if (menuMark.hasList)
                                return;
                            // The choice is taken before the menu is closed,
                            // the delegate is gone then.
                            window.menuAction(modelData.id);
                            window.closeContextMenus();
                        }
                    }
                }
            }
        }
    }

    // The list of an item beside the menu.
    Rectangle {
        id: subMenu
        width: 200
        height: subMenuColumn.implicitHeight + 10
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        visible: false
        z: 710
        onHeightChanged: {
            if (visible)
                y = Math.max(4, Math.min(window.height - height - 8, y));
        }

        Column {
            id: subMenuColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 1

            Repeater {
                model: window.subMenuItems

                delegate: Rectangle {
                    required property var modelData
                    width: subMenuColumn.width
                    height: 30
                    radius: Theme.radiusSmall
                    color: subMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.right: subMark.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label !== undefined ? modelData.label : ""
                        color: modelData.checked === true ? Theme.accent : Theme.text
                        font.pixelSize: Theme.fontSize
                        horizontalAlignment: I18n.alignment
                        elide: Text.ElideRight
                    }

                    Icon {
                        id: subMark
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: modelData.checked === true ? 16 : 0
                        height: 16
                        iconSize: 16
                        visible: width > 0
                        source: Icons.file("check")
                    }

                    MouseArea {
                        id: subMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            // The list of the item is emptied when the menu
                            // closes, the delegate and the scope of it are
                            // gone then. The choice is therefore taken first.
                            window.menuAction(modelData.id);
                            window.closeContextMenus();
                        }
                    }
                }
            }
        }
    }

    // The information of the entry under the mouse.
    EntryInfo {
        id: entryInfo
        entry: window.hoverEntry
        visible: false
    }

    // The mouse rests on an entry. The information of the entry comes when
    // the mouse has stayed a moment, a quick move over the files shows
    // nothing.
    Timer {
        id: hoverTimer
        interval: 900
        repeat: false
        onTriggered: {
            if (!window.hoverEntry)
                return;
            entryInfo.visible = true;
            window.placeEntryInfo();
        }
    }

    function showEntryInfo(entry, point) {
        hoverEntry = entry;
        hoverPoint = point;
        hoverTimer.restart();
    }

    function moveEntryInfo(point) {
        hoverPoint = point;
        if (entryInfo.visible)
            placeEntryInfo();
    }

    function hideEntryInfo() {
        hoverTimer.stop();
        hoverEntry = null;
        entryInfo.visible = false;
    }

    // The box of the information follows the mouse and stays inside the
    // window.
    function placeEntryInfo() {
        var x = hoverPoint.x + 16;
        if (I18n.rtl)
            x = hoverPoint.x - entryInfo.width - 16;
        entryInfo.x = Math.max(4, Math.min(window.width - entryInfo.width - 8, x));
        entryInfo.y = Math.max(4, Math.min(window.height - entryInfo.height - 8,
            hoverPoint.y + 20));
    }

    // Overlays --------------------------------------------------------------
    // A click beside the settings closes them. The title bar stays open so
    // that the buttons of the strip can still be used.
    MouseArea {
        id: clickAway
        anchors.top: parent.top
        anchors.topMargin: titleBar.height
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
        focusBack: viewArea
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


    DevicesPanel {
        id: devicesPanel
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        onOpenChanged: {
            if (open)
                Config.showSettings = false;
        }
        onDiskManagerRequested: window.showDiskManager()
    }

    DiskManager {
        id: diskManager
        anchors.fill: parent
        z: 790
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
    // Escape leaves what is open, the editing of the place first of all.
    function handleEscape() {
        if (addressBar.locationEditing) {
            addressBar.cancelLocationEdit();
            viewArea.forceActiveFocus();
        }
        else if (addressBar.locationMenuOpen) addressBar.closeLocationMenu();
        else if (dialogs.active) dialogs.close();
        else if (diskManager.open) diskManager.handleEscape();
        else if (categoryEditor.active) categoryEditor.close();
        else if (detailColumnsEditor.open) detailColumnsEditor.close();
        else if (devicesPanel.open) devicesPanel.close();
        else if (contextMenu.visible) window.closeContextMenus();
        else if (titleBar.menuOpen || aboveLocationBarToolbar.menuOpen
                || sideToolbar.menuOpen || rightViewToolbar.menuOpen
                || aboveStatusBarToolbar.menuOpen) {
            titleBar.closeMenus();
            aboveLocationBarToolbar.closeMenus();
            sideToolbar.closeMenus();
            rightViewToolbar.closeMenus();
            aboveStatusBarToolbar.closeMenus();
        }
        else if (shortcutSettings.shown) shortcutSettings.shown = false;
        else if (settings.shown) {
            // An open dropdown (or the period editor over the panel)
            // takes the escape first; the panel itself comes next.
            if (settings.periodEditorOpen)
                settings.periodEditorOpen = false;
            else if (settings.anyDropdownOpen)
                settings.closeDropdowns();
            else
                Config.showSettings = false;
        }
        else if (addressBar.searchOptionsOpen) addressBar.closeSearchOptions();
        else if (Fs.searchText.length > 0) Fs.searchText = "";
        else if (window.photoCoversView) Photos.close();
        else if (viewArea.typeBuffer.length > 0) viewArea.typeBuffer = "";
        else Fs.clearSelection();
    }

    Shortcut { id: escapeShortcut; sequence: Config.shortcutSequence("escape"); enabled: !Config.capturingShortcut && !(addressBar.locationMenuOpen && !addressBar.locationEditing); context: Qt.WindowShortcut; onActivated: window.handleEscape() }
    Shortcut { sequence: Config.shortcutSequence("delete"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: {
        // The picture of the viewer that stands over the view is the one
        // that goes, not the files of the list behind it.
        if (window.photoCoversView)
            window.showDelete([Photos.current]);
        else if (Fs.selectedCount > 0)
            window.showDelete();
    } }
    Shortcut { sequence: Config.shortcutSequence("trash"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: {
        if (window.photoCoversView)
            Fs.trashEntries([Photos.current]);
        else if (Fs.selectedCount > 0)
            Fs.trashEntries(Fs.selected);
    } }
    Shortcut { sequence: Config.shortcutSequence("rename"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: if (Fs.selectedCount === 1) window.showRename(Fs.selectedEntries()[0]) }
    Shortcut { sequence: Config.shortcutSequence("refresh"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.refresh() }
    Shortcut { sequence: Config.shortcutSequence("viewList"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Config.viewMode = "list" }
    Shortcut { sequence: Config.shortcutSequence("viewDetails"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Config.viewMode = "details" }
    Shortcut { sequence: Config.shortcutSequence("viewGrid"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Config.viewMode = "grid" }
    Shortcut { sequence: Config.shortcutSequence("viewCompact"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Config.viewMode = "compact" }
    Shortcut { sequence: Config.shortcutSequence("newFolder"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: window.showNewFolder() }
    Shortcut { sequence: Config.shortcutSequence("newTab"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: window.addTab() }
    Shortcut { sequence: Config.shortcutSequence("closeTab"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: window.closeTab(Config.activeTabIndex) }
    Shortcut { sequence: Config.shortcutSequence("restoreTab"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: window.restoreClosedTab() }
    Shortcut { sequence: Config.shortcutSequence("search"); enabled: !Config.capturingShortcut && !window.dialogOpen && !(settings.shown && settings.sectionIndex === 10); context: Qt.WindowShortcut; onActivated: addressBar.focusSearch() }
    Shortcut { sequence: Config.shortcutSequence("copy"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.copySelection() }
    Shortcut { sequence: Config.shortcutSequence("cut"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.cutSelection() }
    Shortcut { sequence: Config.shortcutSequence("paste"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.paste() }
    Shortcut { sequence: Config.shortcutSequence("copyTo"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: window.showCopy() }
    Shortcut { sequence: Config.shortcutSequence("moveTo"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: window.showMove() }
    Shortcut { sequence: Config.shortcutSequence("selectAll"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.selectAll() }
    Shortcut { sequence: Config.shortcutSequence("showHidden"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: {
        Config.showHidden = !Config.showHidden;
        Fs.applyFilter();
    } }
    Shortcut { sequence: Config.shortcutSequence("settings"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: window.toggleSettings() }
    Shortcut { sequence: Config.shortcutSequence("quit"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: window.requestClose() }
    Shortcut { sequence: Config.shortcutSequence("back"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Fs.goBack() }
    Shortcut { sequence: Config.shortcutSequence("forward"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Fs.goForward() }
    Shortcut { sequence: Config.shortcutSequence("up"); enabled: !Config.capturingShortcut && !window.dialogOpen && !window.textEditing; context: Qt.WindowShortcut; onActivated: Fs.goUp() }
    Shortcut { sequence: Config.shortcutSequence("home"); enabled: !Config.capturingShortcut && !window.dialogOpen; context: Qt.WindowShortcut; onActivated: Fs.goHome() }

    // The tabs of the window, alt + 1 to 9 and alt + 0 for the tenth.
    // Tabs past the tenth have no key: there are no more free ones.
    Repeater {
        model: Math.min(Config.maxTabs, 10)
        delegate: Item {
            required property int index
            // The shortcut itself is not an item, it lives in the window.
            Shortcut {
                sequence: Config.shortcutSequence("tab" + (index + 1))
                enabled: !Config.capturingShortcut && !window.dialogOpen
                context: Qt.WindowShortcut
                onActivated: window.activateTab(index)
            }
        }
    }

    // If the release of Alt was never seen (the focus went somewhere
    // quiet), the numbers on the tabs do not stay forever.
    Timer {
        id: altHeldTimer
        interval: 6000
        onTriggered: Fs.altKeyHeld = false
    }

    Connections {
        target: Fs
        function onOverwriteConfirmationRequested(operation, paths, destination, conflicts) {
            // The question is asked in the window the work comes from.
            var host = (window.photoDialogs
                && (window.photoDialogs.active
                    || Config.photoViewerMode === "window"))
                ? window.photoDialogs : dialogs;
            host.showOverwrite(operation, paths, destination, conflicts);
        }
        function onPathChanged() {
            Config.updateTab(Config.activeTabIndex, Fs.path, undefined);
            // The entry under the mouse belongs to the folder that is left
            // behind, its information goes away with it.
            window.hideEntryInfo();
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
        target: Archive
        function onPasswordRequired(origin) {
            // The viewer asks in its own window, the work of the file view
            // asks here.
            if (origin === "main")
                dialogs.showPassword(origin);
        }
        function onOverwriteRequired(origin) {
            if (origin === "main") {
                var job = Archive.overwriteJobs[origin];
                if (job)
                    dialogs.showOverwrite("extract", [job.path],
                        job.dest || Fs.parentDirOf(job.path),
                        job.conflicts || [], origin);
            }
        }
    }

    Connections {
        target: Helper
        function onFailed(message) {
            toast.show(message, true);
        }
        function onSudoRequested(label) {
            // The question is asked in the window the work comes from.
            // The disk manager always belongs to this window, even while
            // the photo viewer chooses a window of its own.
            var host = (window.photoDialogs
                && !diskManager.open
                && (window.photoDialogs.active
                    || Config.photoViewerMode === "window"))
                ? window.photoDialogs : dialogs;
            // Another dialog is already in the way: let the held work
            // go with its first refusal instead of asking over it.
            if (host.active)
                Helper.cancelSudo();
            else
                host.showSudo(label);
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
            // A launch that named a file opens it; a plain launch asks
            // once whether Batik is to become the default program.
            var launched = window.handleLaunchRequest();
            if (!launched && Instance.held && !Config.defaultAppsAsked
                    && !dialogs.active) {
                Qt.callLater(function () {
                    if (!Config.defaultAppsAsked && !dialogs.active)
                        dialogs.showDefaults();
                });
            }
            // Give the file view keyboard focus on startup so arrow keys,
            // type-ahead and Escape work without clicking first.
            viewArea.forceActiveFocus();
        }
    }
}
