import QtQuick
import "../lib"

// One side of a date period: the switch that turns the date on, the period
// of time the date is compared against and the bounds of a custom range.
Item {
    id: control

    property string title: ""
    property bool checked: false
    property string preset: "custom"
    property int hours: 1
    property string range: "between"
    property int fromDate: 0
    property int toDate: 0
    property bool fromHasTime: false
    property bool toHasTime: false
    property bool temporary: false

    signal toggled(bool value)
    signal presetPicked(string value)
    signal hoursPicked(int value)
    signal rangePicked(string value)
    signal fromPicked(int value, bool hasTime)
    signal toPicked(int value, bool hasTime)

    readonly property bool custom: preset === "custom"
    readonly property bool hoursBased: preset === "lastHours"
    // A range between two dates has two bounds, the other kinds have one.
    readonly property bool twoBounds: custom && range === "between"

    implicitHeight: head.height + (control.temporary ? 0 : 6 + presetSelect.height)
        + (hoursBased ? 6 + hoursInput.height + 8 : 0)
        + (custom ? 6 + rangeSelect.height + 6 + bounds.height : 0)

    // The row of an open dropdown is drawn above its neighbours.
    z: presetSelect.open || rangeSelect.open ? 900 : 0

    // The date and the switch ------------------------------------------------
    Item {
        id: head
        anchors.left: parent.left
        anchors.right: parent.right
        height: 30

        Text {
            anchors.left: I18n.rtl ? switchControl.right : parent.left
            anchors.right: I18n.rtl ? parent.right : switchControl.left
            anchors.leftMargin: I18n.rtl ? 10 : 0
            anchors.rightMargin: I18n.rtl ? 0 : 10
            anchors.verticalCenter: parent.verticalCenter
            text: control.title
            color: Theme.text
            font.pixelSize: Theme.fontSize
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
            horizontalAlignment: I18n.alignment
        }

        AppSwitch {
            id: switchControl
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 52
            height: 26
            label: ""
            checked: control.checked
            onToggled: (value) => control.toggled(value)
        }
    }

    // The period of time ------------------------------------------------------
    AppSelect {
        id: presetSelect
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: head.bottom
        anchors.topMargin: control.temporary ? 0 : 6
        height: 30
        visible: !control.temporary
        model: Config.datePresetOptions(control.temporary || control.preset === "custom")
        currentValue: control.preset
        onActivated: (value) => control.presetPicked(value)
    }

    // The kind of the custom range --------------------------------------------
    AppSelect {
        id: rangeSelect
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: control.temporary ? head.bottom : presetSelect.bottom
        anchors.topMargin: control.temporary ? 6 : 6
        height: 30
        visible: control.custom
        model: [
            { "value": "between", "label": I18n.t("periods.rangeBetween") },
            { "value": "after", "label": I18n.t("periods.rangeAfter") },
            { "value": "before", "label": I18n.t("periods.rangeBefore") }
        ]
        currentValue: control.range
        onActivated: (value) => control.rangePicked(value)
    }

    AppInput {
        id: hoursInput
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: presetSelect.bottom
        anchors.topMargin: 6
        height: 28
        visible: control.hoursBased
        showClear: false
        placeholder: I18n.t("periods.hoursPlaceholder")
        input.validator: IntValidator { bottom: 1; top: 1000000000 }
        onEdited: (value) => {
            if (/^[1-9][0-9]*$/.test(value)) {
                var count = Number(value);
                if (count <= 1000000000)
                    control.hoursPicked(count);
            }
        }
        Component.onCompleted: hoursInput.setValue(String(control.hours))
    }

    // The dates of the custom range -------------------------------------------
    Item {
        id: bounds
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: control.custom ? rangeSelect.bottom : hoursInput.bottom
        anchors.topMargin: control.custom || control.hoursBased ? 6 : 0
        height: picker.implicitHeight
        visible: control.custom

        DateTimePicker {
            id: picker
            width: parent.width
            twoBounds: control.twoBounds
            fromDate: control.fromDate
            toDate: control.toDate
            fromHasTime: control.fromHasTime
            toHasTime: control.toHasTime
            onFromPicked: (value, hasTime) => control.fromPicked(value, hasTime)
            onToPicked: (value, hasTime) => control.toPicked(value, hasTime)
        }
    }

    // The switch and the dropdowns keep their own value while they are used,
    // they are read back from the period when it changes. The link to the
    // period is given back with it, so that the control follows it again.
    onCheckedChanged: {
        if (switchControl.checked !== control.checked)
            switchControl.checked = Qt.binding(() => control.checked);
    }

    onPresetChanged: {
        if (presetSelect.currentValue !== control.preset)
            presetSelect.currentValue = Qt.binding(() => control.preset);
    }

    onHoursChanged: {
        if (Number(hoursInput.text) !== control.hours)
            hoursInput.setValue(String(control.hours));
    }

    onRangeChanged: {
        if (rangeSelect.currentValue !== control.range)
            rangeSelect.currentValue = Qt.binding(() => control.range);
    }

}
