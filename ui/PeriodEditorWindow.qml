import QtQuick
import QtQuick.Controls
import "../lib"

// Slide-in time periods editor window, separate from the inline period
// editor used by search. Opens from the Settings panel.
Rectangle {
    id: editor

    property bool open: false
    property string scope: "all"
    property bool temporaryMode: false
    property bool syncing: false
    property var period: null
    property bool isNew: false

    width: 340
    height: parent ? parent.height : 0
    color: Theme.bgAlt
    z: 880
    visible: editor.open

    transform: Translate {
        x: editor.open ? 0 : (I18n.rtl ? -editor.width : editor.width)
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

    function show() {
        temporaryMode = false;
        scope = "all";
        loadActivePeriod();
        open = true;
    }

    function close() {
        open = false;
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

    // ------------------------------------------------------ period helpers

    function newSide(enabled, preset) {
        return { "enabled": enabled, "preset": preset, "hours": 1,
                 "range": "between", "from": 0, "to": 0,
                 "fromHasTime": false, "toHasTime": false };
    }

    function clonePeriod(p) {
        if (!p)
            return null;
        return {
            "id": p.id,
            "name": p.name,
            "created": p.created ? cloneSide(p.created) : newSide(false, "today"),
            "modified": p.modified ? cloneSide(p.modified) : newSide(false, "today")
        };
    }

    function cloneSide(s) {
        return {
            "enabled": s.enabled,
            "preset": s.preset,
            "hours": s.hours,
            "range": s.range,
            "from": s.from,
            "to": s.to,
            "fromHasTime": s.fromHasTime,
            "toHasTime": s.toHasTime
        };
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
        // Put the name of the period into the field, without it being taken
        // for an edit of the user.
        setNameField(period ? period.name : "");
    }

    // Put a name into the field without it being taken for an edit of the
    // user, opening the panel does not create a period.
    function setNameField(value) {
        syncing = true;
        nameInput.setValue(value);
        syncing = false;
    }

    // Change one date of the period. A new object, the controls of the
    // panel follow it.
    function updateSide(side, changes) {
        if (!period)
            return;
        var updated = clonePeriod(period);
        if (!updated[side])
            updated[side] = cloneSide(updated[side]);
        for (var k in changes)
            updated[side][k] = changes[k];
        period = updated;
    }

    // The name of the period does not change the files that are shown.
    function updateName(name) {
        if (!period || syncing)
            return;
        var updated = clonePeriod(period);
        updated.name = name;
        period = updated;
    }

    // Save the edited period.
    function savePeriod() {
        if (!period)
            return;
        if (temporaryMode) {
            var active = period.created.enabled || period.modified.enabled;
            Config.setCustomDateFilter(scope, active ? clonePeriod(period) : null);
        } else if (isNew || !period.id) {
            var fresh = clonePeriod(period);
            fresh.id = "period-" + Date.now();
            period = fresh;
            isNew = false;
            var list = Config.dateFiltersFor(scope).slice();
            list.push(clonePeriod(fresh));
            Config.setDateFilters(scope, list);
            Config.setActiveDateFilter(scope, fresh.id);
        } else {
            Config.updateDateFilter(scope, period.id, clonePeriod(period));
            Config.setActiveDateFilter(scope, period.id);
        }
        Fs.applyFilter();
        close();
    }

    // Delete the edited period.
    function deletePeriod() {
        if (!period)
            return;
        if (period.id && period.id !== "temporary"
                && Config.dateFilterById(period.id, scope) !== null)
            Config.removeDateFilter(scope, period.id);
        else
            Config.clearCustomDateFilter(scope);
        period = null;
        Fs.applyFilter();
        close();
    }

    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 46

        Text {
            anchors.left: I18n.rtl ? closeButton.right : parent.left
            anchors.leftMargin: I18n.rtl ? 8 : 14
            anchors.right: I18n.rtl ? parent.right : closeButton.left
            anchors.rightMargin: I18n.rtl ? 14 : 8
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.t("periods.title")
            color: Theme.text
            font.pixelSize: Theme.fontSize + 2
            font.bold: true
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
        }

        AppButton {
            id: closeButton
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.leftMargin: I18n.rtl ? 14 - 6 : 0
            anchors.rightMargin: I18n.rtl ? 0 : 14 - 6
            anchors.verticalCenter: parent.verticalCenter
            icon: "close"
            tooltip: I18n.t("settings.close")
            buttonSize: 30
            onClicked: editor.close()
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }
    }

    // Escape closes the panel.
    Keys.onEscapePressed: editor.close()

    Flickable {
        id: scroll
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: body.implicitHeight + Theme.spacing * 2
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: Math.max(Theme.spacing, 10)

            Text {
                text: I18n.t("periods.hint")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                font.letterSpacing: 0.8
                leftPadding: 4
                bottomPadding: 2
                wrapMode: Text.Wrap
                width: body.width
            }

            AppSelect {
                id: scopePicker
                width: body.width
                height: 30
                model: Config.dateScopeOptions()
                currentValue: editor.scope
                onActivated: (value) => {
                    editor.scope = value;
                    Config.dateFilterScope = value;
                    loadActivePeriod();
                }
            }

            AppInput {
                id: nameInput
                width: body.width
                height: 28
                showClear: false
                placeholder: I18n.t("periods.name")
                onEdited: (value) => editor.updateName(value)
                visible: !editor.temporaryMode
            }

            // The name is filled by hand, so that the field keeps what the
            // user types.
            Connections {
                target: editor
                function onPeriodChanged() {
                    var name = editor.period ? editor.period.name : "";
                    if (nameInput.text === name)
                        return;
                    editor.setNameField(name);
                }
            }

            DateFilterRow {
                id: createdRow
                width: body.width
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
                width: body.width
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

            Row {
                width: body.width
                height: 30
                spacing: 6
                LayoutMirroring.enabled: I18n.rtl

                Rectangle {
                    width: 92
                    height: 30
                    radius: Theme.radiusSmall
                    color: saveMouse.containsMouse ? Theme.accent : Theme.surface
                    border.width: 1
                    border.color: Theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("settings.save")
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: saveMouse
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.savePeriod()
                    }
                }

                Rectangle {
                    width: 92
                    height: 30
                    radius: Theme.radiusSmall
                    color: deleteMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: I18n.t("periods.remove")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: deleteMouse
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: editor.deletePeriod()
                    }
                }
            }
        }
    }
}
