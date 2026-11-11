import QtQuick
import "../lib"

// The date filter. The panel shows the files by the date they were created
// or by the date they were modified, one date or both, and the period of
// time the dates have to be in. It works on the period that is in use and
// is opened next to the search field.
Item {
    id: editor

    property bool open: false
    property string scope: "all"
    property bool temporaryMode: false
    // The panel puts the name of the period into the field, that is not an
    // edit of the user.
    property bool syncing: false
    // The period that is being edited, a copy of the one in the settings.
    property var period: null
    // The period does not exist yet, it is created when it is used.
    property bool isNew: false

    visible: open
    z: 700

    // The height the panel needs for its content.
    readonly property int contentHeight: body.implicitHeight

    // A dropdown that is open catches the clicks of the whole window, it
    // has to be closed when the panel goes away.
    onOpenChanged: {
        if (!open)
            closeDropdowns();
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

    function toggle() {
        if (open) {
            close();
            return;
        }
        show();
    }

    function show() {
        temporaryMode = false;
        scope = Config.periodScopeForSelection();
        Config.dateFilterScope = scope;
        loadActivePeriod();
        open = true;
    }

    function openPeriod(targetScope, id) {
        temporaryMode = false;
        scope = targetScope;
        Config.dateFilterScope = targetScope;
        period = clonePeriod(Config.dateFilterById(id, targetScope));
        isNew = false;
        syncControls();
        open = true;
    }

    function createPeriod(targetScope) {
        temporaryMode = false;
        scope = targetScope;
        Config.dateFilterScope = targetScope;
        period = {
            "id": "",
            "name": I18n.t("periods.newPeriod"),
            "created": newSide(false, "today"),
            "modified": newSide(false, "today")
        };
        isNew = true;
        syncControls();
        open = true;
    }

    function createTemporary(targetScope) {
        temporaryMode = true;
        scope = targetScope;
        Config.dateFilterScope = targetScope;
        loadTemporaryPeriod(targetScope);
        syncControls();
        open = true;
    }

    function loadTemporaryPeriod(targetScope) {
        var existing = Config.customDateFilterFor(targetScope);
        period = existing ? clonePeriod(existing) : {
            "id": "temporary",
            "name": I18n.t("periods.customFilter"),
            "created": newSide(false, "custom"),
            "modified": newSide(false, "custom")
        };
        isNew = false;
    }

    function loadActivePeriod() {
        var activeId = Config.activeDateFilterFor(scope);
        var active = Config.dateFilterById(activeId, scope);
        if (active) {
            period = clonePeriod(active);
            isNew = false;
        } else {
            period = {
                "id": "",
                "name": I18n.t("periods.defaultName"),
                "created": newSide(false, "today"),
                "modified": newSide(false, "today")
            };
            isNew = true;
        }
        syncControls();
    }

    function syncControls() {
        setNameField(period.name);
    }

    // Put a name into the field without it being taken for an edit of the
    // user, opening the panel does not create a period.
    function setNameField(value) {
        syncing = true;
        nameInput.setValue(value);
        syncing = false;
    }

    function changeScope(value) {
        scope = value;
        Config.dateFilterScope = value;
        if (temporaryMode) {
            loadTemporaryPeriod(value);
            syncControls();
        } else {
            loadActivePeriod();
        }
    }

    function close() {
        open = false;
    }

    function newSide(enabled, preset) {
        return {
            "enabled": enabled,
            "preset": preset,
            "hours": 1,
            "range": "between",
            "from": 0,
            "to": 0
        };
    }

    function cloneSide(side) {
        if (!side)
            return newSide(false, "custom");
        return {
            "enabled": side.enabled === true,
            "preset": side.preset ? side.preset : "custom",
            "hours": Math.max(1, Math.floor(Number(side.hours) || 1)),
            "range": side.range ? side.range : "between",
            "from": side.from ? side.from : 0,
            "to": side.to ? side.to : 0,
            "fromHasTime": side.fromHasTime === true,
            "toHasTime": side.toHasTime === true
        };
    }

    function clonePeriod(p) {
        return {
            "id": p.id,
            "name": p.name ? p.name : I18n.t("periods.defaultName"),
            "created": cloneSide(p.created),
            "modified": cloneSide(p.modified)
        };
    }

    // Change one date of the period and use it right away.
    function updateSide(which, values) {
        if (!period)
            return;
        var side = cloneSide(period[which]);
        for (var key in values)
            side[key] = values[key];
        // A new object, the controls of the panel follow it.
        var updated = clonePeriod(period);
        updated[which] = side;
        period = updated;
        apply();
    }

    // The name of the period does not change the files that are shown.
    function updateName(name) {
        if (!period || syncing)
            return;
        var updated = clonePeriod(period);
        updated.name = name;
        period = updated;
        store();
    }

    // Put the period into the settings.
    function store() {
        if (!period)
            return;
        if (temporaryMode) {
            var active = period.created.enabled || period.modified.enabled;
            Config.setCustomDateFilter(scope, active ? clonePeriod(period) : null);
            return;
        }
        if (isNew) {
            period.id = "period-" + Date.now();
            var list = Config.dateFiltersFor(scope).slice();
            list.push(clonePeriod(period));
            Config.setDateFilters(scope, list);
            Config.setActiveDateFilter(scope, period.id);
            isNew = false;
            return;
        }
        Config.updateDateFilter(scope, period.id, clonePeriod(period));
    }

    function apply() {
        store();
        Fs.applyFilter();
    }

    // Start a new period, it holds the settings of the current one.
    function addPeriod() {
        var list = Config.dateFiltersFor(scope).slice();
        var source = period ? clonePeriod(period) : null;
        var fresh = source ? source : {
            "id": "",
            "name": I18n.t("periods.defaultName"),
            "created": newSide(false, "today"),
            "modified": newSide(false, "today")
        };
        if (fresh.created.preset === "custom")
            fresh.created = newSide(fresh.created.enabled, "today");
        if (fresh.modified.preset === "custom")
            fresh.modified = newSide(fresh.modified.enabled, "today");
        fresh.id = "period-" + Date.now() + "-" + list.length;
        fresh.name = I18n.t("periods.newPeriod");
        list.push(fresh);
        Config.setDateFilters(scope, list);
        Config.setActiveDateFilter(scope, fresh.id);
        period = clonePeriod(fresh);
        isNew = false;
        Fs.applyFilter();
    }

    // Throw the period away.
    function remove() {
        if (isNew || !period)
            return;
        Config.removeDateFilter(scope, period.id);
        period = null;
        Fs.applyFilter();
    }

    // Turn both dates off.
    function reset() {
        if (!period)
            return;
        var updated = clonePeriod(period);
        updated.created = newSide(false, updated.created.preset);
        updated.modified = newSide(false, updated.modified.preset);
        period = updated;
        apply();
    }

    function clearTemporary() {
        if (!temporaryMode)
            return;
        Config.clearCustomDateFilter(scope);
        period = {
            "id": "temporary",
            "name": I18n.t("periods.customFilter"),
            "created": newSide(false, "custom"),
            "modified": newSide(false, "custom")
        };
        Fs.applyFilter();
    }

    // The panel ----------------------------------------------------------------
    Rectangle {
        id: card
        anchors.fill: parent
        radius: Theme.radius
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        // Drop shadow so the panel reads as a floating layer.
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

        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: Theme.spacingSmall

            // The header --------------------------------------------------
            Item {
                id: head
                width: parent.width
                height: 24

                Text {
                    anchors.left: I18n.rtl ? closeButton.right : parent.left
                    anchors.right: I18n.rtl ? parent.right : closeButton.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t("periods.title")
                    color: Theme.text
                    font.pixelSize: Theme.fontSize + 2
                    font.bold: true
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    horizontalAlignment: I18n.alignment
                }

                Icon {
                    id: closeButton
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22
                    iconSize: 14
                    source: Icons.file("close")

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.close()
                    }
                }
            }

            Text {
                width: parent.width
                text: I18n.t("periods.hint")
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            AppSelect {
                id: scopePicker
                width: parent.width
                height: 30
                model: Config.dateScopeOptions()
                currentValue: editor.scope
                onActivated: (value) => editor.changeScope(value)
            }

            AppSelect {
                id: periodPicker
                width: parent.width
                height: 30
                model: [{ "value": "", "label": I18n.t("periods.newPeriod") }]
                    .concat(Config.dateFiltersFor(editor.scope).map(function (item) {
                        return { "value": item.id, "label": item.name };
                    }))
                currentValue: editor.isNew || !editor.period ? "" : editor.period.id
                onActivated: (value) => {
                    if (value.length === 0)
                        editor.createPeriod(editor.scope);
                    else
                        editor.openPeriod(editor.scope, value);
                }
                visible: !editor.temporaryMode
            }

            AppInput {
                id: nameInput
                width: parent.width
                height: 28
                showClear: false
                placeholder: I18n.t("periods.name")
                onEdited: (value) => editor.updateName(value)
                Component.onCompleted: editor.setNameField(editor.period ? editor.period.name : "")
                visible: !editor.temporaryMode
            }

            // The dates ------------------------------------------------------
            DateFilterRow {
                id: createdRow
                width: parent.width
                title: I18n.t("periods.byCreated")
                checked: editor.period ? editor.period.created.enabled : false
                preset: editor.period ? editor.period.created.preset : "custom"
                hours: editor.period ? editor.period.created.hours : 1
                range: editor.period ? editor.period.created.range : "between"
                fromDate: editor.period ? editor.period.created.from : 0
                toDate: editor.period ? editor.period.created.to : 0
                fromHasTime: editor.period && editor.period.created.fromHasTime === true
                toHasTime: editor.period && editor.period.created.toHasTime === true
                temporary: editor.temporaryMode
                onToggled: (value) => editor.updateSide("created", { "enabled": value })
                onPresetPicked: (value) => editor.updateSide("created", { "preset": value })
                onHoursPicked: (value) => editor.updateSide("created", { "hours": value })
                onRangePicked: (value) => editor.updateSide("created", { "range": value })
                onFromPicked: (value, hasTime) => editor.updateSide("created", { "from": value, "fromHasTime": hasTime })
                onToPicked: (value, hasTime) => editor.updateSide("created", { "to": value, "toHasTime": hasTime })
            }

            DateFilterRow {
                id: modifiedRow
                width: parent.width
                title: I18n.t("periods.byModified")
                checked: editor.period ? editor.period.modified.enabled : false
                preset: editor.period ? editor.period.modified.preset : "custom"
                hours: editor.period ? editor.period.modified.hours : 1
                range: editor.period ? editor.period.modified.range : "between"
                fromDate: editor.period ? editor.period.modified.from : 0
                toDate: editor.period ? editor.period.modified.to : 0
                fromHasTime: editor.period && editor.period.modified.fromHasTime === true
                toHasTime: editor.period && editor.period.modified.toHasTime === true
                temporary: editor.temporaryMode
                onToggled: (value) => editor.updateSide("modified", { "enabled": value })
                onPresetPicked: (value) => editor.updateSide("modified", { "preset": value })
                onHoursPicked: (value) => editor.updateSide("modified", { "hours": value })
                onRangePicked: (value) => editor.updateSide("modified", { "range": value })
                onFromPicked: (value, hasTime) => editor.updateSide("modified", { "from": value, "fromHasTime": hasTime })
                onToPicked: (value, hasTime) => editor.updateSide("modified", { "to": value, "toHasTime": hasTime })
            }

            // The buttons ------------------------------------------------------
            Row {
                width: parent.width
                height: 30
                spacing: 6
                LayoutMirroring.enabled: I18n.rtl

                Rectangle {
                    width: 92
                    height: 30
                    radius: Theme.radiusSmall
                    color: resetMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("periods.reset")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    MouseArea {
                        id: resetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.reset()
                    }
                }

                Rectangle {
                    width: 92
                    height: 30
                    radius: Theme.radiusSmall
                    visible: editor.temporaryMode
                    color: clearMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("periods.clearCustom")
                        color: Theme.danger
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    MouseArea {
                        id: clearMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.clearTemporary()
                    }
                }

                Rectangle {
                    width: 100
                    height: 30
                    radius: Theme.radiusSmall
                    color: addMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border
                    visible: !editor.temporaryMode

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("periods.addPeriod")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    MouseArea {
                        id: addMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.addPeriod()
                    }
                }

                Rectangle {
                    width: 92
                    height: 30
                    radius: Theme.radiusSmall
                    color: removeMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border
                    visible: !editor.temporaryMode && editor.period !== null && !editor.isNew

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("periods.remove")
                        color: Theme.danger
                        font.pixelSize: Theme.fontSizeSmall
                    }

                    MouseArea {
                        id: removeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.remove()
                    }
                }
            }
        }
    }
}
