import QtQuick
import "../lib"

// Editor for the file types listed in the sidebar. Every category owns a
// list of file extensions. The list is edited on a copy and written back
// when the dialog is saved.
Item {
    id: editor

    property bool open: false
    readonly property bool active: open

    property int pickerIndex: -1
    property int idCounter: 0

    visible: opacity > 0
    opacity: active ? 1 : 0
    Behavior on opacity {
        NumberAnimation {
            duration: 130
        }
    }

    // Escape closes the editor.
    Keys.onEscapePressed: {
        if (active) {
            editor.close();
            event.accepted = true;
        }
    }

    ListModel {
        id: draft
    }

    readonly property var iconChoices: [
        "image", "video", "audio", "document", "archive", "code", "file", "pdf",
        "presentation", "spreadsheet", "font", "config", "disk", "app"
    ]

    function show() {
        draft.clear();
        // The names of the types the user made are counted, a new one does
        // not get the name of an old one.
        idCounter = 0;
        for (var i = 0; i < Config.categories.length; i++) {
            var id = String(Config.categories[i].id);
            if (id.indexOf("type-") !== 0)
                continue;
            var number = Number(id.substring(5));
            if (!isNaN(number) && number > idCounter)
                idCounter = number;
        }
        for (var j = 0; j < Config.categories.length; j++) {
            var c = Config.categories[j];
            draft.append({
                "id": c.id,
                "label": Config.categoryLabel(c),
                "icon": c.icon,
                "fallback": c.fallback === true,
                "extensions": Config.formatExtensions(c.extensions)
            });
        }
        pickerIndex = -1;
        open = true;
    }

    function close() {
        open = false;
        pickerIndex = -1;
    }

    function addType() {
        idCounter = idCounter + 1;
        draft.append({
            "id": "type-" + idCounter,
            "label": I18n.t("types.newTypeDefault"),
            "icon": "file",
            "fallback": false,
            "extensions": ""
        });
    }

    function removeType(index) {
        // The type that catches the files that no other type claims stays,
        // without it the files of these extensions would be lost.
        if (index < 0 || index >= draft.count)
            return;
        if (draft.get(index).fallback === true)
            return;
        draft.remove(index);
        if (pickerIndex === index)
            pickerIndex = -1;
        else if (pickerIndex > index)
            pickerIndex = pickerIndex - 1;
    }

    function moveType(index, delta) {
        var to = index + delta;
        if (to < 0 || to >= draft.count)
            return;
        var item = draft.get(index);
        draft.move(index, to, 1);
        // The picked row moves with the draft: if the picked item was moved,
        // pickerIndex follows it. If a neighbour was swapped with the picked
        // item, pickerIndex follows the swap too.
        if (pickerIndex === index)
            pickerIndex = to;
        else if (pickerIndex === to)
            pickerIndex = index;
    }

    function save() {
        var list = [];
        for (var i = 0; i < draft.count; i++) {
            var item = draft.get(i);
            var label = item.label.length > 0 ? item.label : I18n.t("sort.type") + " " + (i + 1);
            // Built in types keep their translated name.
            var translated = I18n.t("type." + item.id);
            if (translated !== "type." + item.id && translated === label)
                label = "";
            list.push({
                "id": item.id,
                "label": label,
                "icon": item.icon,
                "fallback": item.fallback,
                "extensions": Config.parseExtensions(item.extensions)
            });
        }
        Config.setCategories(list);
        Fs.applyFilter();
        close();
    }

    // Scrim -----------------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.45
    }

    MouseArea {
        anchors.fill: parent
        onClicked: editor.close()
    }

    // Card ------------------------------------------------------------------
    Rectangle {
        id: card
        anchors.centerIn: parent
        width: 520
        height: Math.min(parent.height - 80, cardBody.implicitHeight + 40)
        radius: Theme.radiusLarge
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Column {
            id: cardBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: Theme.spacing

            Text {
                text: I18n.t("types.title")
                color: Theme.text
                font.pixelSize: Theme.fontSize + 3
                font.bold: true
                horizontalAlignment: I18n.alignment
            }

            Text {
                width: parent.width
                text: I18n.t("types.hint")
                color: Theme.textDim
                font.pixelSize: Theme.fontSize
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            // Types ------------------------------------------------------------
            Flickable {
                id: typeList
                width: parent.width
                height: Math.min(320, Math.max(120, listColumn.implicitHeight))
                contentHeight: listColumn.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: listColumn
                    width: typeList.width
                    spacing: 8

                    Repeater {
                        model: draft

                        delegate: Rectangle {
                            id: row
                            required property int index
                            required property string id
                            required property string label
                            required property string icon
                            required property bool fallback
                            required property string extensions

                            // When the delegate is recycled for a different
                            // row (e.g. after moveType/removeType), refresh
                            // the input fields so they show the new row's
                            // data instead of stale values.
                            onIndexChanged: {
                                labelInput.setValue(row.label);
                                extInput.setValue(row.extensions);
                            }

                            width: listColumn.width
                            height: 74
                            radius: Theme.radiusSmall
                            color: Theme.surfaceAlt
                            border.width: 1
                            border.color: Theme.borderSoft

                            // Icon --------------------------------------------------------
                            Rectangle {
                                id: iconButton
                                anchors.left: I18n.rtl ? undefined : parent.left
                                anchors.right: I18n.rtl ? parent.right : undefined
                                anchors.leftMargin: I18n.rtl ? 0 : 8
                                anchors.rightMargin: I18n.rtl ? 8 : 0
                                anchors.top: parent.top
                                anchors.topMargin: 8
                                width: 26
                                height: 26
                                radius: Theme.radiusSmall
                                color: iconMouse.containsMouse ? Theme.surfaceHover : "transparent"

                                Icon {
                                    anchors.centerIn: parent
                                    width: 16
                                    height: 16
                                    iconSize: 16
                                    source: Icons.type(row.icon)
                                }

                                MouseArea {
                                    id: iconMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (editor.pickerIndex === row.index) {
                                            editor.pickerIndex = -1;
                                            return;
                                        }
                                        editor.pickerIndex = row.index;
                                        var p = iconButton.mapToItem(editor, 0, iconButton.height + 4);
                                        iconPicker.x = Math.max(4, Math.min(editor.width - iconPicker.width - 4, p.x));
                                        iconPicker.y = p.y;
                                    }
                                }
                            }

                            // Label -------------------------------------------------------
                            AppInput {
                                id: labelInput
                                anchors.left: I18n.rtl ? reorderButtons.right : iconButton.right
                                anchors.right: I18n.rtl ? iconButton.left : reorderButtons.left
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                anchors.top: parent.top
                                anchors.topMargin: 8
                                height: 26
                                showClear: false
                                onEdited: (value) => draft.setProperty(row.index, "label", value)
                                Component.onCompleted: {
                                    labelInput.setValue(row.label);
                                    labelInput.input.cursorPosition = 0;
                                }
                            }

                            // Reorder ----------------------------------------------------
                            Column {
                                id: reorderButtons
                                anchors.right: I18n.rtl ? undefined : removeButton.left
                                anchors.left: I18n.rtl ? removeButton.left : undefined
                                anchors.rightMargin: 4
                                anchors.leftMargin: 4
                                anchors.top: parent.top
                                anchors.topMargin: 8
                                spacing: 2

                                Rectangle {
                                    width: 20
                                    height: 12
                                    radius: 3
                                    color: upMouse.containsMouse ? Theme.surfaceHover : "transparent"
                                    Text { anchors.centerIn: parent; text: "▲"; font.pixelSize: 8; color: Theme.textDim }
                                    MouseArea { id: upMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.moveType(row.index, -1) }
                                }
                                Rectangle {
                                    width: 20
                                    height: 12
                                    radius: 3
                                    color: downMouse.containsMouse ? Theme.surfaceHover : "transparent"
                                    Text { anchors.centerIn: parent; text: "▼"; font.pixelSize: 8; color: Theme.textDim }
                                    MouseArea { id: downMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: editor.moveType(row.index, 1) }
                                }
                            }
                            Rectangle {
                                id: removeButton
                                anchors.left: I18n.rtl ? parent.left : undefined
                                anchors.right: I18n.rtl ? undefined : parent.right
                                anchors.leftMargin: I18n.rtl ? 8 : 0
                                anchors.rightMargin: I18n.rtl ? 0 : 8
                                anchors.top: parent.top
                                anchors.topMargin: 8
                                width: 26
                                height: 26
                                radius: Theme.radiusSmall
                                color: removeMouse.containsMouse ? Theme.danger : "transparent"

                                Icon {
                                    anchors.centerIn: parent
                                    width: 14
                                    height: 14
                                    iconSize: 14
                                    source: Icons.file("trash")
                                }

                                MouseArea {
                                    id: removeMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: editor.removeType(row.index)
                                }
                            }

                            // Extensions ------------------------------------------------
                            AppInput {
                                id: extInput
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: I18n.rtl && row.fallback ? 92 : 8
                                anchors.rightMargin: !I18n.rtl && row.fallback ? 92 : 8
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 8
                                height: 26
                                showClear: false
                                placeholder: I18n.t("types.extensionsHint")
                                onEdited: (value) => draft.setProperty(row.index, "extensions", value)
                                Component.onCompleted: {
                                    extInput.setValue(row.extensions);
                                    extInput.input.cursorPosition = 0;
                                }
                            }

                            Text {
                                anchors.left: I18n.rtl ? parent.left : undefined
                                anchors.right: I18n.rtl ? undefined : parent.right
                                anchors.leftMargin: I18n.rtl ? 10 : 0
                                anchors.rightMargin: I18n.rtl ? 0 : 10
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 12
                                text: I18n.t("types.catchAll")
                                color: Theme.textFaint
                                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                                visible: row.fallback
                            }
                        }
                    }
                }
            }

            // Add type ------------------------------------------------------------
            Item {
                width: cardBody.width
                height: 30
                Rectangle {
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.right: I18n.rtl ? parent.right : undefined
                    width: 132
                    height: 30
                    radius: Theme.radiusSmall
                    color: addMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("types.addType")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: addMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.addType()
                    }
                }
            }

            // Buttons --------------------------------------------------------------
            Row {
                anchors.left: I18n.rtl ? parent.left : undefined
                anchors.right: I18n.rtl ? undefined : parent.right
                spacing: 8
                LayoutMirroring.enabled: I18n.rtl

                Rectangle {
                    width: 88
                    height: 32
                    radius: Theme.radiusSmall
                    color: cancelMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("common.cancel")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: cancelMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.close()
                    }
                }

                Rectangle {
                    width: 88
                    height: 32
                    radius: Theme.radiusSmall
                    color: Theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("common.save")
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSize
                        font.bold: true
                    }

                    MouseArea {
                        id: saveMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.save()
                    }
                }
            }
        }
    }

    // Icon picker -----------------------------------------------------------
    MouseArea {
        anchors.fill: parent
        z: 40
        visible: editor.pickerIndex >= 0
        onClicked: editor.pickerIndex = -1
    }

    Rectangle {
        id: iconPicker
        z: 50
        visible: editor.pickerIndex >= 0
        width: 7 * 34 + 12
        height: 2 * 34 + 12
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Grid {
            anchors.centerIn: parent
            columns: 7
            spacing: 0
            LayoutMirroring.enabled: I18n.rtl

            Repeater {
                model: editor.iconChoices

                delegate: Item {
                    required property var modelData
                    width: 34
                    height: 34

                    Icon {
                        anchors.centerIn: parent
                        width: 18
                        height: 18
                        iconSize: 18
                        source: Icons.type(modelData)
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (editor.pickerIndex >= 0)
                                draft.setProperty(editor.pickerIndex, "icon", modelData);
                            editor.pickerIndex = -1;
                        }
                    }
                }
            }
        }
    }
}
