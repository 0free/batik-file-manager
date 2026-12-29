import QtQuick
import QtQuick.Controls
import Quickshell
import "../lib"

// Slide-in settings panel.
Rectangle {
    id: panel

    readonly property bool shown: Config.showSettings

    signal aboutRequested()
    signal detailColumnsRequested()

    width: Math.min(Config.settingsPanelWidth, parent ? parent.width : Config.settingsPanelWidth)
    x: I18n.rtl ? 0 : (parent ? parent.width - width : 0)
    color: Theme.bgAlt
    visible: Config.showSettings

    // anchors.top + anchors.bottom define the height; do not also set height.
    anchors.top: parent.top
    anchors.bottom: parent.bottom

    // Inner padding of the panel, independent of the global spacing.
    readonly property int padding: 14

    // The sections of the settings. The arrows at the top walk from one
    // section to the next, only the section that is chosen is shown.
    readonly property int sectionCount: 11
    property int sectionIndex: 0
    readonly property string sectionLabel: sectionName(sectionIndex)

    function sectionName(index) {
        var names = [
            I18n.t("settings.sectionGeneral"),
            I18n.t("settings.appearance"),
            I18n.t("settings.sectionSizes"),
            I18n.t("settings.sectionIcons"),
            I18n.t("settings.spacing"),
            I18n.t("settings.sectionLayout"),
            I18n.t("settings.sectionFiles"),
            I18n.t("settings.sectionPeriods"),
            I18n.t("settings.sectionToolbar"),
            I18n.t("settings.about"),
            I18n.t("settings.sectionLanguage")
        ];
        if (index < 0 || index >= names.length)
            return names[0];
        return names[index];
    }

    function nextSection() {
        sectionIndex = (sectionIndex + 1) % sectionCount;
        scroll.contentY = 0;
    }

    function previousSection() {
        sectionIndex = (sectionIndex + sectionCount - 1) % sectionCount;
        scroll.contentY = 0;
    }

    // The strings of the picked language, to be edited in the language
    // section: the keys of the English file in their order, the texts of
    // the language (the English text where a language has none) and the
    // English texts, which stand in the hint of an empty field.
    property var editKeys: []
    property var editValues: ({})
    property var editReference: ({})
    property string editFilter: ""

    function loadEditStrings() {
        var code = Config.language;
        var mine = I18n.stringsOf(code);
        var english = code === "en" ? mine : I18n.stringsOf("en");
        var keys = Object.keys(english);
        var seen = {};
        for (var i = 0; i < keys.length; i++)
            seen[keys[i]] = true;
        var own = Object.keys(mine);
        for (var j = 0; j < own.length; j++) {
            if (!seen[own[j]]) {
                seen[own[j]] = true;
                keys.push(own[j]);
            }
        }
        var values = {};
        for (var k = 0; k < keys.length; k++)
            values[keys[k]] = mine[keys[k]] !== undefined ? mine[keys[k]] : "";
        editReference = english;
        editKeys = keys;
        editValues = values;
    }

    // The keys that pass the search, by their name, their English text
    // or the text of the language itself.
    function filteredKeys() {
        var out = [];
        var needle = editFilter.toLowerCase();
        for (var i = 0; i < editKeys.length; i++) {
            var key = editKeys[i];
            if (!needle || key.toLowerCase().indexOf(needle) >= 0
                    || String(editReference[key] ? editReference[key] : "")
                        .toLowerCase().indexOf(needle) >= 0
                    || String(editValues[key] ? editValues[key] : "")
                        .toLowerCase().indexOf(needle) >= 0)
                out.push(key);
        }
        return out;
    }

    // The first match is brought into sight, for the Enter key of the
    // search field.
    function jumpToFirstString() {
        var item = stringResults.itemAt(0);
        if (!item)
            return;
        var point = item.mapToItem(body, 0, 0);
        var maxY = Math.max(0, scroll.contentHeight - scroll.height);
        scroll.contentY = Math.max(0,
            Math.min(maxY, body.y + point.y - Theme.spacing));
    }

    // Every string is written to the file of the language. The texts
    // that are shown follow at once when the language is the one in use.
    function saveEditStrings() {
        var path = Quickshell.shellPath("lib/lang/" + Config.language + ".qml");
        Helper.exec(["lang-save", path], function (res) {
            if (!res || !res.ok) {
                Fs.error(res && res.error ? res.error : I18n.t("op.cannotCheck"));
                return;
            }
            var saved = typeof res.saved === "number" ? res.saved : panel.editKeys.length;
            if (saved === 0) {
                Fs.error(I18n.t("op.cannotCheck"));
                return;
            }
            Fs.notice(I18n.t("settings.stringsSaved", saved));
            I18n.reloadTranslations();
            panel.loadEditStrings();
        }, true, JSON.stringify(panel.editValues));
    }

    Component.onCompleted: loadEditStrings()

    Connections {
        target: Config
        function onLanguageChanged() { panel.loadEditStrings() }
    }

    // Ctrl+F brings the keyboard to the search of the strings, in the
    // language section where hundreds of them stand. It is the same
    // key as the search of the files (configurable), so while the
    // strings are searched the main window gives ConnF up (see its
    // search shortcut): one Ctrl+F, one answer.
    Shortcut {
        sequence: "Ctrl+F"
        enabled: panel.shown && panel.sectionIndex === 10
        context: Qt.WindowShortcut
        onActivated: stringFilter.focusInput()
    }

    // Whether the period editor that stands over the panel is open.
    property bool periodEditorOpen: periodEditor.open

    // Whether any dropdown of the panel (or of the period editor that
    // stands over it) is open. Escape closes such a dropdown first
    // and only then the panel itself.
    readonly property bool anyDropdownOpen: {
        var found = false;
        (function walk(item) {
            if (!item || found)
                return;
            if (typeof item.closeDropdown === "function" && item.open)
                found = true;
            var kids = item.children;
            for (var i = 0; kids && i < kids.length && !found; i++)
                walk(kids[i]);
        })(periodEditor.open ? periodEditor : panel);
        return found;
    }

    // The panel slides in from the right (LTR) or left (RTL). It is anchored
    // to the corresponding edge so it sits flush against the window edge when
    // visible, and slides out of view when hidden.

    // A dropdown that is open catches the clicks of the whole window, it
    // has to be closed when the panel goes away.
    onShownChanged: {
        if (!shown) {
            closeDropdowns();
            periodEditor.open = false;
        }
    }

    // The escape key closes what is open over the panel first (the
    // period editor, then any open dropdown), and only then the panel
    // itself. The window's own escape path asks anyDropdownOpen too.
    Keys.onEscapePressed: {
        if (periodEditor.open)
            periodEditor.open = false;
        else if (panel.anyDropdownOpen)
            panel.closeDropdowns();
        else
            Config.showSettings = false;
    }

    function closeDropdowns(item) {
        if (!item)
            item = body;
        if (typeof item.closeDropdown === "function")
            item.closeDropdown();
        var children = item.children;
        for (var i = 0; i < children.length; i++)
            closeDropdowns(children[i]);
    }

    transform: Translate {
        id: slide
        x: panel.shown ? 0 : (I18n.rtl ? -panel.width : panel.width)
        Behavior on x {
            NumberAnimation {
                duration: 180
                easing.type: Easing.OutCubic
            }
        }
    }

    Rectangle {
        anchors.left: I18n.rtl ? undefined : parent.left
        anchors.right: I18n.rtl ? parent.right : undefined
        width: 1
        height: parent.height
        color: Theme.border
    }

    PanelResizeHandle {}

    // Header ---------------------------------------------------------------
    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 46

        Text {
            anchors.left: I18n.rtl ? parent.left : closeButton.right
            anchors.leftMargin: I18n.rtl ? panel.padding : 8
            anchors.right: I18n.rtl ? closeButton.left : parent.right
            anchors.rightMargin: I18n.rtl ? 8 : panel.padding
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.t("settings.title")
            color: Theme.text
            font.pixelSize: Theme.fontSize + 2
            font.bold: true
            horizontalAlignment: I18n.alignment
        }

        AppButton {
            id: closeButton
            anchors.left: I18n.rtl ? undefined : parent.left
            anchors.right: I18n.rtl ? parent.right : undefined
            anchors.leftMargin: I18n.rtl ? 0 : panel.padding - 6
            anchors.rightMargin: I18n.rtl ? panel.padding - 6 : 0
            anchors.verticalCenter: parent.verticalCenter
            icon: "close"
            closeButton: true
            tooltip: I18n.t("settings.close")
            buttonSize: 30
            onClicked: Config.showSettings = false
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }
    }

    // The bar of the sections ------------------------------------------------
    Item {
        id: sectionBar
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 38

        AppButton {
            id: previousSectionButton
            anchors.left: I18n.rtl ? undefined : parent.left
            anchors.right: I18n.rtl ? parent.right : undefined
            anchors.leftMargin: I18n.rtl ? 0 : panel.padding - 8
            anchors.rightMargin: I18n.rtl ? panel.padding - 8 : 0
            anchors.verticalCenter: parent.verticalCenter
            icon: "back"
            tooltip: I18n.t("settings.previousSection")
            buttonSize: 26
            onClicked: panel.previousSection()
        }

        Text {
            anchors.centerIn: parent
            width: parent.width - 100
            text: panel.sectionLabel
            color: Theme.text
            font.pixelSize: Theme.fontSize + 1
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }

        AppButton {
            id: nextSectionButton
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.leftMargin: I18n.rtl ? panel.padding - 8 : 0
            anchors.rightMargin: I18n.rtl ? 0 : panel.padding - 8
            anchors.verticalCenter: parent.verticalCenter
            icon: "forward"
            tooltip: I18n.t("settings.nextSection")
            buttonSize: 26
            onClicked: panel.nextSection()
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }
    }

    Flickable {
        id: scroll
        anchors.top: sectionBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: body.implicitHeight + Theme.spacing * 2
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        LayoutMirroring.enabled: I18n.rtl

        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: panel.padding
            spacing: 0

            // The section "general".
            Column {
                id: sectiongeneral
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 0
                LayoutMirroring.enabled: I18n.rtl

                // The language has its own section, at the end.

                // ------------------------------------------------ date and time formats
                Text {
                    width: body.width
                    text: I18n.t("settings.dateTime")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    leftPadding: 4
                    bottomPadding: 2
                    horizontalAlignment: I18n.alignment
                }

                AppSelect {
                    id: timeFormatSelect
                    width: 200
                    height: 30
                    model: [
                        { "value": "24h", "label": I18n.t("settings.time24h") },
                        { "value": "12h", "label": I18n.t("settings.time12h") }
                    ]
                    currentValue: Config.timeFormat
                    onActivated: (v) => Config.timeFormat = v
                }

                AppSelect {
                    id: dateFormatSelect
                    width: 200
                    height: 30
                    model: [
                        { "value": "iso", "label": I18n.t("settings.dateIso") },
                        { "value": "dmy", "label": I18n.t("settings.dateDmy") },
                        { "value": "mdy", "label": I18n.t("settings.dateMdy") },
                        { "value": "ymd", "label": I18n.t("settings.dateYmd") },
                        { "value": "locale", "label": I18n.t("settings.dateLocale") }
                    ]
                    currentValue: Config.dateFormat
                    onActivated: (v) => Config.dateFormat = v
                }

                Text {
                    width: body.width
                    text: I18n.t("tabs.startup")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    leftPadding: 4
                    bottomPadding: 2
                    horizontalAlignment: I18n.alignment
                }

                AppSelect {
                    width: body.width
                    height: 30
                    model: [
                        { "value": "restore", "label": I18n.t("tabs.restoreLast") },
                        { "value": "once", "label": I18n.t("tabs.nextLaunch") },
                        { "value": "every", "label": I18n.t("tabs.everyLaunch") }
                    ]
                    currentValue: Config.startupTabsMode
                    onActivated: (value) => {
                        Config.startupTabsMode = value;
                        if (value === "once")
                            Config.startupTabsPending = true;
                    }
                }

                Row {
                    width: body.width
                    height: 30
                    spacing: 4
                    LayoutMirroring.enabled: I18n.rtl

                    PathInput {
                        id: startupPathInput
                        width: parent.width - addStartupButton.width - 4
                        height: 30
                        placeholder: I18n.t("tabs.pathPlaceholder")
                        basePath: Fs.path
                        directoriesOnly: true
                        onAccepted: {
                            Config.addStartupTab(text);
                            setValue("");
                        }
                    }

                    AppButton {
                        id: addStartupButton
                        width: 30
                        height: 30
                        buttonSize: 28
                        icon: "plus"
                        tooltip: I18n.t("tabs.addStartupPath")
                        onClicked: {
                            Config.addStartupTab(startupPathInput.text);
                            startupPathInput.setValue("");
                        }
                    }
                }

                Rectangle {
                    width: body.width
                    height: 32
                    radius: Theme.radiusSmall
                    color: useOpenTabsMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("tabs.useOpenTabs")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: useOpenTabsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.useOpenTabsAtStartup()
                    }
                }

                Repeater {
                    model: Config.startupTabs

                    delegate: Rectangle {
                        required property int index
                        required property string modelData
                        width: body.width
                        height: 34
                        radius: Theme.radiusSmall
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.borderSoft

                        Text {
                            anchors.left: I18n.rtl ? moveStartupDown.right : parent.left
                            anchors.right: I18n.rtl ? parent.right : moveStartupUp.left
                            anchors.leftMargin: 8
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData
                            color: Theme.textDim
                            font.pixelSize: Theme.fontSizeSmall
                            elide: Text.ElideMiddle
                            horizontalAlignment: I18n.alignment
                        }

                        AppButton {
                            id: moveStartupUp
                            anchors.left: I18n.rtl ? moveStartupDown.right : undefined
                            anchors.right: I18n.rtl ? undefined : moveStartupDown.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 30
                            buttonSize: 22
                            icon: "up"
                            tooltip: I18n.t("tabs.moveUp")
                            enabled: index > 0
                            onClicked: Config.moveStartupTab(index, index - 1)
                        }

                        AppButton {
                            id: moveStartupDown
                            anchors.left: I18n.rtl ? removeStartup.right : undefined
                            anchors.right: I18n.rtl ? undefined : removeStartup.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 30
                            buttonSize: 22
                            icon: "down"
                            tooltip: I18n.t("tabs.moveDown")
                            enabled: index < Config.startupTabs.length - 1
                            onClicked: Config.moveStartupTab(index, index + 1)
                        }

                        AppButton {
                            id: removeStartup
                            anchors.left: I18n.rtl ? parent.left : undefined
                            anchors.right: I18n.rtl ? undefined : parent.right
                            anchors.leftMargin: I18n.rtl ? 2 : 0
                            anchors.rightMargin: I18n.rtl ? 0 : 2
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 30
                            buttonSize: 22
                            icon: "close"
                            closeButton: true
                            tooltip: I18n.t("tabs.removeStartupPath")
                            onClicked: Config.removeStartupTab(index)
                        }
                    }
                }

            }

            // The section "appearance".
            Column {
                id: sectionappearance
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 1
                LayoutMirroring.enabled: I18n.rtl

                Row {
                    spacing: 6
                    height: 30
                    LayoutMirroring.enabled: I18n.rtl

                    Repeater {
                        model: [
                            { "id": "dark", "label": I18n.t("theme.dark") },
                            { "id": "light", "label": I18n.t("theme.light") },
                            { "id": "system", "label": I18n.t("theme.system") }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            width: 84
                            height: 30
                            radius: Theme.radiusSmall
                            color: Config.theme === modelData.id ? Theme.accent : Theme.surface
                            border.width: 1
                            border.color: Config.theme === modelData.id ? Theme.accent : Theme.border

                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: Config.theme === modelData.id ? Theme.accentText : Theme.textDim
                                font.pixelSize: Theme.fontSize
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.theme = modelData.id
                            }
                        }
                    }
                }

                Text {
                    width: body.width
                    text: I18n.t("settings.accent")
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                }

                Row {
                    spacing: 8
                    height: 26
                    LayoutMirroring.enabled: I18n.rtl

                    Repeater {
                        model: Object.keys(Theme.accents)

                        delegate: Rectangle {
                            required property string modelData
                            width: 22
                            height: 22
                            radius: 11
                            color: Theme.accents[modelData]
                            border.width: Config.accentName === modelData ? 3 : 0
                            border.color: Theme.dark ? "#ffffff" : "#1c2128"

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.accentName = modelData
                            }
                        }
                    }

                    // The accent colour of the desktop.
                    Rectangle {
                        width: 22
                        height: 22
                        radius: 11
                        color: System.accent.length > 0 ? System.accent : Theme.surfaceAlt
                        border.width: Config.accentName === "system" ? 3 : 1
                        border.color: Config.accentName === "system"
                            ? (Theme.dark ? "#ffffff" : "#1c2128") : Theme.border

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Config.accentName = "system"
                        }
                    }
                }

                Text {
                    width: body.width
                    text: I18n.t("settings.icons")
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                }

                AppSelect {
                    width: 200
                    height: 30
                    // The marks of batik, the theme of the desktop and every
                    // icon theme that is installed on the system.
                    model: {
                        var items = [
                            { "value": "batik", "label": I18n.t("settings.iconsBatik") },
                            { "value": "system", "label": System.iconTheme.length > 0
                                ? I18n.t("settings.iconsSystem") + " (" + System.iconTheme + ")"
                                : I18n.t("settings.iconsSystem") }
                        ];
                        var list = System.iconThemes || [];
                        for (var i = 0; i < list.length; i++) {
                            var name = list[i];
                            if (name === System.iconTheme)
                                continue;
                            items.push({ "value": name, "label": name });
                        }
                        var known = false;
                        for (var j = 0; j < items.length; j++) {
                            if (items[j].value === Config.iconTheme)
                                known = true;
                        }
                        if (!known && Config.iconTheme !== "batik")
                            items.push({ "value": Config.iconTheme, "label": Config.iconTheme });
                        return items;
                    }
                    currentValue: Config.iconTheme
                    onActivated: (v) => Config.iconTheme = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.cornerRadius")
                    from: 0
                    to: 22
                    value: Config.radius
                    onMoved: (v) => Config.radius = v
                }

            }

            // The section "sizes".
            Column {
                id: sectionsizes
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 2
                LayoutMirroring.enabled: I18n.rtl

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.fontSize")
                    from: 10
                    to: 22
                    value: Config.fontSize
                    onMoved: (v) => Config.fontSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.compactFontSize")
                    from: 10
                    to: 22
                    value: Config.compactFontSize
                    onMoved: (v) => Config.compactFontSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.listFontSize")
                    from: 10
                    to: 22
                    value: Config.listFontSize
                    onMoved: (v) => Config.listFontSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.gridFontSize")
                    from: 10
                    to: 22
                    value: Config.gridFontSize
                    onMoved: (v) => Config.gridFontSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.detailsFontSize")
                    from: 10
                    to: 22
                    value: Config.detailsFontSize
                    onMoved: (v) => Config.detailsFontSize = v
                }

                // The zoom of the views. It makes the icons bigger or smaller,
                // the text always keeps the size from the settings above.
                AppSlider {
                    width: body.width
                    label: I18n.t("settings.viewZoom")
                    from: 50
                    to: 200
                    step: 10
                    suffix: " %"
                    value: Math.round(Config.viewScale * 100)
                    onMoved: (v) => Config.viewScale = v / 100
                }

                // The table of the thumbnails. Every size of a thumbnail comes
                // with the width of the tile that holds it, and the width of
                // every size can be moved on its own.
                Column {
                    id: thumbnailTable
                    width: body.width
                    spacing: 2
                    LayoutMirroring.enabled: I18n.rtl
                    // The width of the column with the sizes, the width of the
                    // column with the numbers and the room between them.
                    // The sizes and the button of the text position take only
                    // the room they need, so the bar of the tile width keeps
                    // the rest.
                    readonly property int sizeColumn: {
                        var widest = 0;
                        for (var i = 0; i < Config.thumbnailSizes.length; i++) {
                            var size = String(Config.thumbnailSizes[i]);
                            widest = Math.max(widest, sizeMetrics.advanceWidth(size));
                        }
                        return Math.max(28, Math.round(widest) + 12);
                    }
                    readonly property int valueColumn: 74
                    readonly property int iconColumn: Math.max(24,
                        Math.round(Theme.fontSize * 1.6))
                    readonly property int columnGap: 8

                    FontMetrics {
                        id: sizeMetrics
                        font.pixelSize: Theme.fontSize
                    }

                    Item {
                        width: thumbnailTable.width
                        height: 24

                        Row {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: thumbnailTable.columnGap

                            // The mark of the grid stands in the place of the
                            // words above the sizes.
                            Item {
                                width: thumbnailTable.sizeColumn
                                height: parent.height

                                Icon {
                                    anchors.left: I18n.rtl ? undefined : parent.left
                                    anchors.right: I18n.rtl ? parent.right : undefined
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 16
                                    height: 16
                                    iconSize: 16
                                    source: Icons.file("grid")
                                    opacity: 0.7
                                }
                            }

                            // The other columns keep their room, so that the
                            // bars and the numbers stand under their sizes.
                            Item {
                                width: parent.width - thumbnailTable.sizeColumn
                                    - thumbnailTable.valueColumn - thumbnailTable.iconColumn
                                    - thumbnailTable.columnGap * 3
                                height: parent.height
                            }

                            Item {
                                width: thumbnailTable.valueColumn
                                height: parent.height
                            }

                            // The column with the button that changes the
                            // place of the name of this size.
                            Item {
                                width: thumbnailTable.iconColumn
                                height: parent.height
                            }
                        }
                    }

                    Repeater {
                        model: Config.thumbnailSizes

                        delegate: Rectangle {
                            required property var modelData
                            width: thumbnailTable.width
                            height: 34
                            radius: Theme.radiusSmall
                            color: Config.defaultThumbnailSize === modelData
                                ? Theme.accentSoft : "transparent"

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: 6
                                anchors.rightMargin: 6
                                spacing: thumbnailTable.columnGap

                                Item {
                                    width: thumbnailTable.sizeColumn
                                    height: parent.height

                                    Text {
                                        anchors.fill: parent
                                        text: modelData
                                        color: Config.defaultThumbnailSize === modelData
                                            ? Theme.accent : Theme.text
                                        font.pixelSize: Theme.fontSize
                                        verticalAlignment: Text.AlignVCenter
                                        horizontalAlignment: I18n.alignment
                                    }

                                    // The size is chosen by a click on it.
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.defaultThumbnailSize = modelData
                                    }
                                }

                                // The bar that moves the width of the tile of
                                // this size.
                                Item {
                                    width: parent.width - thumbnailTable.sizeColumn
                                        - thumbnailTable.valueColumn - thumbnailTable.iconColumn
                                        - thumbnailTable.columnGap * 3
                                    height: parent.height

                                    AppSlider {
                                        id: tileWidthBar
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        showValue: false
                                        from: 100
                                        to: Config.maxTileWidth
                                        // The width grows by fifty pixels.
                                        step: 50
                                        value: Config.tileWidthForThumbnail(modelData)
                                        onMoved: (v) => Config.setTileWidthForThumbnail(modelData, v)
                                    }
                                }

                                Item {
                                    width: thumbnailTable.valueColumn
                                    height: parent.height

                                    Text {
                                        anchors.fill: parent
                                        text: Config.tileWidthForThumbnail(modelData)
                                        color: Config.defaultThumbnailSize === modelData
                                            ? Theme.accent : Theme.textDim
                                        font.pixelSize: Theme.fontSize
                                        font.family: Theme.monoFamily
                                        verticalAlignment: Text.AlignVCenter
                                        horizontalAlignment: I18n.alignment
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Config.defaultThumbnailSize = modelData
                                    }
                                }

                                // The button that changes the place of the name
                                // for this size: beside the picture or below
                                // it. The picture shows the place that is used
                                // now, a click changes it.
                                Item {
                                    width: thumbnailTable.iconColumn
                                    height: parent.height

                                    AppButton {
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: thumbnailTable.iconColumn
                                        height: thumbnailTable.iconColumn
                                        // The button takes no more room than its
                                        // column.
                                        buttonSize: thumbnailTable.iconColumn
                                        mirrorIcon: false
                                        icon: Config.textPositionForThumbnail(modelData) === "below"
                                            ? "textbelow" : "textbeside"
                                        tooltip: Config.textPositionForThumbnail(modelData) === "below"
                                            ? I18n.t("settings.gridTextBelow")
                                            : I18n.t("settings.gridTextRight")
                                        onClicked: {
                                            Config.defaultThumbnailSize = modelData;
                                            Config.toggleTextPositionForThumbnail(modelData);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // The widths of the tiles can be put back to the widths
                    // that belong to the sizes, for when the bars were moved
                    // away from them.
                    AppButton {
                        caption: I18n.t("settings.resetWidths")
                        icon: "undo"
                        onClicked: Config.resetTileWidths()
                    }
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.titleBarHeight")
                    from: 32
                    to: 64
                    value: Config.toolbarSize
                    onMoved: (v) => Config.toolbarSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.rowHeight")
                    from: 30
                    to: 56
                    value: Config.rowHeight
                    onMoved: (v) => Config.rowHeight = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.scrollRows")
                    from: 1
                    to: 15
                    value: Config.scrollRows
                    onMoved: (v) => Config.scrollRows = v
                }

            }

            // The section "icons".
            Column {
                id: sectionicons
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 3
                LayoutMirroring.enabled: I18n.rtl

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.iconSize")
                    from: 28
                    to: 48
                    step: 2
                    value: Config.iconSize
                    onMoved: (v) => Config.iconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.toolbarIconSize")
                    from: 32
                    to: 48
                    value: Config.toolbarIconSize
                    onMoved: (v) => Config.toolbarIconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.treeIconSize")
                    from: 12
                    to: 36
                    step: 2
                    value: Config.treeIconSize
                    onMoved: (v) => Config.treeIconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.listIconSize")
                    from: 12
                    to: 48
                    step: 2
                    value: Config.listIconSize
                    onMoved: (v) => Config.listIconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.compactIconSize")
                    from: 12
                    to: 48
                    step: 2
                    value: Config.compactIconSize
                    onMoved: (v) => Config.compactIconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.videoIconSize")
                    from: 16
                    to: 48
                    step: 2
                    value: Config.videoIconSize
                    onMoved: (v) => Config.videoIconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.photoIconSize")
                    from: 16
                    to: 48
                    step: 2
                    value: Config.photoIconSize
                    onMoved: (v) => Config.photoIconSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.archiveIconSize")
                    from: 12
                    to: 48
                    step: 2
                    value: Config.archiveIconSize
                    onMoved: (v) => Config.archiveIconSize = v
                }

            }

            // The section "spacing".
            Column {
                id: sectionspacing
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 4
                LayoutMirroring.enabled: I18n.rtl

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.generalSpacing")
                    from: 2
                    to: 22
                    // The space grows by two pixels.
                    step: 2
                    value: Config.spacing
                    onMoved: (v) => Config.spacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.detailsSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.detailsSpacing
                    onMoved: (v) => Config.detailsSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.gridSpacing")
                    from: 8
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.gridSpacing
                    onMoved: (v) => Config.gridSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.listSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.listSpacing
                    onMoved: (v) => Config.listSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.compactSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.compactSpacing
                    onMoved: (v) => Config.compactSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.tabsSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.tabsSpacing
                    onMoved: (v) => Config.tabsSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.tilesSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.tilesSpacing
                    onMoved: (v) => Config.tilesSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.treeSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.treeSpacing
                    onMoved: (v) => Config.treeSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.sidebarSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.sidebarSpacing
                    onMoved: (v) => Config.sidebarSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.toolbarSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.toolbarSpacing
                    onMoved: (v) => Config.toolbarSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.dialogSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.dialogSpacing
                    onMoved: (v) => Config.dialogSpacing = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.statusBarSpacing")
                    from: 2
                    to: 32
                    // The space grows by two pixels.
                    step: 2
                    value: Config.statusBarSpacing
                    onMoved: (v) => Config.statusBarSpacing = v
                }

            }

            // The section "layout".
            Column {
                id: sectionlayout
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 5
                LayoutMirroring.enabled: I18n.rtl

                Text {
                    width: body.width
                    text: I18n.t("settings.defaultView")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    leftPadding: 4
                    bottomPadding: 2
                    horizontalAlignment: I18n.alignment
                }

                Row {
                    spacing: 4
                    height: 30
                    LayoutMirroring.enabled: I18n.rtl

                    Repeater {
                        model: [
                            { "id": "list", "label": I18n.t("view.list") },
                            { "id": "details", "label": I18n.t("view.details") },
                            { "id": "grid", "label": I18n.t("view.grid") },
                            { "id": "compact", "label": I18n.t("view.compact") }
                        ]

                        delegate: Rectangle {
                            required property var modelData
                            width: 76
                            height: 30
                            radius: Theme.radiusSmall
                            color: Config.defaultViewMode === modelData.id ? Theme.accent : Theme.surface
                            border.width: 1
                            border.color: Config.defaultViewMode === modelData.id ? Theme.accent : Theme.border

                            Text {
                                anchors.centerIn: parent
                                text: modelData.label
                                color: Config.defaultViewMode === modelData.id ? Theme.accentText : Theme.textDim
                                font.pixelSize: Theme.fontSizeSmall
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Config.defaultViewMode = modelData.id
                            }
                        }
                    }
                }

                AppSwitch {
                    width: body.width
                    label: I18n.t("settings.flowColumns")
                    checked: Config.flowColumns
                    onToggled: (v) => Config.flowColumns = v
                }

                AppSwitch {
                    width: body.width
                    label: I18n.t("settings.showDevices")
                    checked: Config.showDevices
                    onToggled: (v) => Config.showDevices = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.mainPanelWidth")
                    from: 150
                    to: 400
                    // The width moves in steps of fifty pixels.
                    step: 50
                    value: Config.mainPanelWidth
                    onMoved: (v) => Config.mainPanelWidth = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.treeViewWidth")
                    from: 200
                    to: 500
                    // The width moves in steps of fifty pixels.
                    step: 50
                    value: Config.treeViewWidth
                    onMoved: (v) => Config.treeViewWidth = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.treeTextSize")
                    from: 10
                    to: 24
                    value: Config.treeTextSize
                    onMoved: (v) => Config.treeTextSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.treeArrowSize")
                    from: 16
                    to: 48
                    // The arrows of the tree grow by two pixels.
                    step: 2
                    value: Config.treeArrowSize
                    onMoved: (v) => Config.treeArrowSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.treeIndentSize")
                    from: 4
                    to: 20
                    // The rows of the tree step in by two pixels.
                    step: 2
                    value: Config.treeIndentSize
                    onMoved: (v) => Config.treeIndentSize = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.statusBarHeight")
                    from: 20
                    to: 60
                    // The bar grows by two pixels.
                    step: 2
                    value: Config.statusBarHeight
                    onMoved: (v) => Config.statusBarHeight = v
                }

                AppSlider {
                    width: body.width
                    label: I18n.t("settings.statusBarFontSize")
                    from: 8
                    to: 22
                    value: Config.statusBarFontSize
                    onMoved: (v) => Config.statusBarFontSize = v
                }

            }

            // The section "files".
            Column {
                id: sectionfiles
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 6
                LayoutMirroring.enabled: I18n.rtl

                Text {
                    width: body.width
                    text: I18n.t("settings.sorting")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    leftPadding: 4
                    bottomPadding: 2
                    horizontalAlignment: I18n.alignment
                }

                Row {
                    spacing: 10
                    height: 34
                    LayoutMirroring.enabled: I18n.rtl

                    AppSelect {
                        label: I18n.t("settings.defaultSortBy")
                        width: 160
                        height: 30
                        model: [
                            { "value": "name", "label": I18n.t("sort.name") },
                            { "value": "size", "label": I18n.t("sort.size") },
                            { "value": "mtime", "label": I18n.t("sort.mtime") },
                            { "value": "type", "label": I18n.t("sort.type") },
                            { "value": "ext", "label": I18n.t("sort.ext") },
                            { "value": "ctime", "label": I18n.t("column.created") },
                            { "value": "location", "label": I18n.t("column.location") },
                            { "value": "dimensions", "label": I18n.t("column.dimensions") },
                            { "value": "width", "label": I18n.t("column.width") },
                            { "value": "height", "label": I18n.t("column.height") },
                            { "value": "bitrate", "label": I18n.t("column.bitrate") },
                            { "value": "duration", "label": I18n.t("column.duration") },
                            { "value": "perms", "label": I18n.t("column.permissions") },
                        ]
                        currentValue: Config.defaultSortKey
                        onActivated: (v) => {
                            Config.defaultSortKey = v;
                            Fs.applyFilter();
                        }
                    }

                    AppSelect {
                        label: I18n.t("settings.defaultOrder")
                        width: 130
                        height: 30
                        model: [
                            { "value": "asc", "label": I18n.t("sort.ascending") },
                            { "value": "desc", "label": I18n.t("sort.descending") }
                        ]
                        currentValue: Config.defaultSortOrder
                        onActivated: (v) => {
                            Config.defaultSortOrder = v;
                            Fs.applyFilter();
                        }
                    }
                }

                AppSelect {
                    label: I18n.t("settings.defaultFilter")
                    width: 200
                    height: 30
                    model: [{ "value": "all", "label": I18n.t("sidebar.allFiles") }].concat(Config.categories.map(function (c) {
                        return { "value": c.id, "label": Config.categoryLabel(c) };
                    }))
                    currentValue: Config.filters.length > 0 ? Config.filters[0] : "all"
                    onActivated: (v) => {
                        Config.setFilters(v === "all" ? [] : [v]);
                        Fs.applyFilter();
                    }
                }

                Rectangle {
                    width: body.width
                    height: 34
                    radius: Theme.radiusSmall
                    color: detailColumnsMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("settings.configureColumns")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: detailColumnsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.detailColumnsRequested()
                    }
                }

            }

            // The section "periods".
            Column {
                id: sectionperiods
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 7
                LayoutMirroring.enabled: I18n.rtl

                Text {
                    width: body.width
                    text: I18n.t("sidebar.periods")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    leftPadding: 4
                    bottomPadding: 2
                    horizontalAlignment: I18n.alignment
                }

                Repeater {
                    model: Config.dateScopeOptions()

                    delegate: Column {
                        id: periodScopeGroup
                        required property var modelData
                        width: body.width
                        spacing: 4

                        Item {
                            width: parent.width
                            height: 30

                            Text {
                                anchors.fill: parent
                                anchors.leftMargin: I18n.rtl ? 36 : 8
                                anchors.rightMargin: I18n.rtl ? 8 : 36
                                text: periodScopeGroup.modelData.label
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSizeSmall
                                font.bold: true
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                                verticalAlignment: Text.AlignVCenter
                            }

                            AppButton {
                                anchors.left: I18n.rtl ? parent.left : undefined
                                anchors.right: I18n.rtl ? undefined : parent.right
                                anchors.leftMargin: I18n.rtl ? 2 : 0
                                anchors.rightMargin: I18n.rtl ? 0 : 2
                                anchors.verticalCenter: parent.verticalCenter
                                width: 28
                                height: 28
                                buttonSize: 22
                                icon: "plus"
                                tooltip: I18n.t("periods.addPeriod")
                                onClicked: panel.addPeriod(periodScopeGroup.modelData.value)
                            }
                        }

                        Repeater {
                            model: Config.dateFiltersFor(periodScopeGroup.modelData.value)

                            delegate: Rectangle {
                                id: periodRow
                                required property var modelData
                                width: periodScopeGroup.width
                                height: 32
                                radius: Theme.radiusSmall
                                color: periodRowMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                                border.width: 1
                                border.color: Theme.borderSoft

                                Row {
                                    id: periodRowContent
                                    anchors.fill: parent
                                    anchors.margins: 2
                                    z: 1
                                    spacing: 2
                                    layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

                                    Text {
                                        width: Math.max(0, periodRowContent.width - 52)
                                        height: periodRowContent.height
                                        text: periodRow.modelData.name
                                        color: Theme.text
                                        font.pixelSize: Theme.fontSizeSmall
                                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                        horizontalAlignment: I18n.alignment
                                        verticalAlignment: Text.AlignVCenter

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: panel.editPeriod(
                                                periodScopeGroup.modelData.value, periodRow.modelData.id)
                                        }
                                    }

                                    AppButton {
                                        width: 24
                                        height: 28
                                        buttonSize: 20
                                        icon: "pencil"
                                        tooltip: I18n.t("periods.edit")
                                        onClicked: panel.editPeriod(
                                            periodScopeGroup.modelData.value, periodRow.modelData.id)
                                    }

                                    AppButton {
                                        width: 24
                                        height: 28
                                        buttonSize: 20
                                        icon: "trash"
                                        tooltip: I18n.t("periods.remove")
                                        onClicked: {
                                            Config.removeDateFilter(
                                                periodScopeGroup.modelData.value, periodRow.modelData.id);
                                            Fs.applyFilter();
                                        }
                                    }
                                }

                                MouseArea {
                                    id: periodRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    z: 0
                                }
                            }
                        }
                    }
                }

            }

            // The section "toolbar".
            Column {
                id: sectiontoolbar
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 8
                LayoutMirroring.enabled: I18n.rtl

                Text {
                    width: body.width
                    text: I18n.t("settings.toolbarPosition")
                    color: Theme.text
                    font.pixelSize: Theme.fontSize
                    leftPadding: I18n.rtl ? 0 : 4
                    rightPadding: I18n.rtl ? 4 : 0
                    horizontalAlignment: I18n.alignment
                }

                AppSelect {
                    id: toolbarPositionSelect
                    width: 200
                    height: 30
                    model: [
                        { "value": "aboveLocationBar", "label": I18n.t("settings.toolbarAboveLocationBar") },
                        { "value": "sidebar", "label": I18n.t("settings.toolbarBesidePlaces") },
                        { "value": "rightView", "label": I18n.t("settings.toolbarBesideView") },
                        { "value": "aboveStatusBar", "label": I18n.t("settings.toolbarAboveStatusBar") },
                        { "value": "box", "label": I18n.t("settings.toolbarInOneButton") }
                    ]
                    currentValue: Config.toolbarPosition
                    onActivated: (v) => Config.toolbarPosition = v
                }

                AppSwitch {
                    width: body.width
                    label: I18n.t("settings.toolbarAutoHide")
                    checked: Config.toolbarAutoHide
                    onToggled: (v) => {
                        Config.toolbarAutoHide = v;
                        if (!v)
                            Config.toolbarAway = false;
                    }
                }

                Repeater {
                    model: Config.toolbarCatalog

                    delegate: Row {
                        width: body.width
                        spacing: 4

                        AppSwitch {
                            width: body.width - 60
                            label: Config.toolbarLabel(modelData.id)
                            checked: Config.isToolbarVisible(modelData.id)
                            onToggled: (v) => Config.setToolbarVisible(modelData.id, v)
                        }

                        // Index of this item in the toolbar order (-1 when hidden)
                        readonly property int idx: Config.toolbarOrder.indexOf(modelData.id)

                        AppButton {
                            visible: idx !== -1
                            icon: I18n.rtl ? "down" : "up"
                            buttonSize: 22
                            width: 24
                            height: 30
                            enabled: idx > 0
                            onClicked: Config.moveToolbarItem(idx, idx - 1)
                        }

                        AppButton {
                            visible: idx !== -1
                            icon: I18n.rtl ? "up" : "down"
                            buttonSize: 22
                            width: 24
                            height: 30
                            enabled: idx >= 0 && idx < Config.toolbarOrder.length - 1
                            onClicked: Config.moveToolbarItem(idx, idx + 1)
                        }
                    }
                }

                Rectangle {
                    width: body.width
                    height: 32
                    radius: Theme.radiusSmall
                    color: resetMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("settings.resetButtons")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: resetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Config.resetToolbar()
                    }
                }

            }

            // The section "about".
            Column {
                id: sectionabout
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 9
                LayoutMirroring.enabled: I18n.rtl

                Rectangle {
                    width: body.width
                    height: 32
                    radius: Theme.radiusSmall
                    color: aboutMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("settings.about")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: aboutMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.aboutRequested()
                    }
                }

            }

            // The section "language": the language of the interface and
            // every string of it, to be read and changed.
            Column {
                id: sectionlanguage
                width: body.width
                spacing: Math.max(Theme.spacing, 10)
                visible: panel.sectionIndex === 10
                LayoutMirroring.enabled: I18n.rtl

                Text {
                    width: body.width
                    text: I18n.t("settings.language")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    leftPadding: I18n.rtl ? 0 : 4
                    rightPadding: I18n.rtl ? 4 : 0
                    bottomPadding: 2
                    horizontalAlignment: I18n.alignment
                }

                AppSelect {
                    id: languageSelect
                    width: 200
                    height: 30
                    model: I18n.languages.map(function (entry) {
                        return { "value": entry.code, "label": entry.name };
                    })
                    currentValue: Config.language
                    onActivated: (v) => Config.language = v
                }

                Text {
                    width: body.width
                    text: I18n.t("settings.languageStringsHint")
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                    wrapMode: Text.Wrap
                }

                Item {
                    width: body.width
                    height: 32

                    AppInput {
                        id: stringFilter
                        anchors.fill: parent
                        leadingSpace: 30
                        placeholder: I18n.t("settings.filterStrings")
                        showClear: true
                        onEdited: (v) => {
                            panel.editFilter = v;
                            // The matches begin at the top, wherever the
                            // reading had got to.
                            scroll.contentY = 0;
                        }
                        onAccepted: panel.jumpToFirstString()
                    }

                    Icon {
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 18
                        height: 18
                        iconSize: 18
                        source: Icons.file("search")
                    }
                }

                Text {
                    width: body.width
                    visible: panel.editFilter.length > 0
                    text: I18n.t("settings.stringsFound", panel.filteredKeys().length)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                AppButton {
                    caption: I18n.t("settings.saveStrings")
                    icon: "save"
                    onClicked: panel.saveEditStrings()
                }

                Repeater {
                    id: stringResults
                    model: panel.filteredKeys()

                    delegate: Column {
                        width: body.width
                        spacing: 2

                        Text {
                            width: parent.width
                            text: modelData
                            color: Theme.textFaint
                            font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                            horizontalAlignment: I18n.alignment
                            elide: Text.ElideRight
                        }

                        AppInput {
                            width: parent.width
                            showClear: false
                            text: panel.editValues[modelData] !== undefined
                                ? panel.editValues[modelData] : ""
                            placeholder: panel.editReference[modelData]
                                ? panel.editReference[modelData] : ""
                            onEdited: (v) => panel.editValues[modelData] = v
                        }
                    }
                }

                AppButton {
                    caption: I18n.t("settings.saveStrings")
                    icon: "save"
                    onClicked: panel.saveEditStrings()
                }
            }

            Item {
                width: 1
                height: Theme.spacing
            }
        }
    }

    // Period editor panel ---------------------------------------------------
    PeriodEditor {
        id: periodEditor
        anchors.fill: parent
        visible: periodEditor.open
    }

    function togglePeriodPanel() {
        periodEditor.open = !periodEditor.open
    }

    function showPeriodManager() {
        periodEditor.show()
    }

    function editPeriod(scope, id) {
        periodEditor.openPeriod(scope, id)
        periodEditor.open = true
    }

    function addPeriod(scope) {
        periodEditor.createPeriod(scope)
        periodEditor.open = true
    }
}
