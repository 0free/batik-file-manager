import QtQuick
import "../lib"

// Compact dropdown. The list of the options is drawn over the window, the
// panel the dropdown stands in would cut it off.
Item {
    id: control

    property string label: ""
    property var model: []
    property string currentValue: ""
    property string display: ""

    signal activated(string value)

    // The list stands over the window, a higher z keeps it above the
    // elements that follow the dropdown.
    z: 500

    implicitHeight: 34
    implicitWidth: 160
    opacity: enabled ? 1 : 0.45

    property bool open: false

    function currentLabel() {
        if (display.length > 0)
            return display;
        for (var i = 0; i < model.length; i++) {
            var item = model[i];
            var v = (typeof item === "object") ? item.value : item;
            var l = (typeof item === "object") ? item.label : item;
            // Values can be numbers or strings depending on the model, compare
            // them as text so a numeric option still matches.
            if (String(v) === String(currentValue))
                return l;
        }
        return model.length > 0 ? ((typeof model[0] === "object") ? model[0].label : model[0]) : "";
    }

    // Close the list.
    function closeDropdown() {
        open = false;
    }

    // Put the list under the field it belongs to. The list is as tall as its
    // options, when there is not enough room it opens above the field and
    // is scrolled with the wheel.
    function place() {
        if (!list.parent || list.parent === control)
            return;
        var p = control.mapToItem(list.parent, 0, 0);
        var targetX = I18n.rtl ? p.x + control.width - list.width : p.x;
        list.x = Math.max(4, Math.min(list.parent.width - list.width - 4, targetX));
        var needed = options.count * 30 + 10;
        var below = list.parent.height - (p.y + control.height) - 8;
        var above = p.y - 8;
        list.height = Math.max(40, Math.min(needed, below >= above ? below : above));
        if (below >= above)
            list.y = p.y + control.height + 4;
        else
            list.y = p.y - list.height - 4;
    }

    Rectangle {
        id: box
        anchors.fill: parent
        radius: Theme.radiusSmall
        color: mouse.containsMouse ? Theme.surfaceHover : Theme.surface
        border.width: 1
        border.color: open ? Theme.accent : Theme.border

        Text {
            anchors.left: I18n.rtl ? chevron.right : parent.left
            anchors.right: I18n.rtl ? parent.right : chevron.left
            anchors.leftMargin: I18n.rtl ? 6 : 10
            anchors.rightMargin: I18n.rtl ? 6 : 6
            anchors.verticalCenter: parent.verticalCenter
            text: control.currentLabel()
            color: Theme.text
            font.pixelSize: Theme.fontSize
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
            horizontalAlignment: I18n.alignment
        }

        Icon {
            id: chevron
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.leftMargin: I18n.rtl ? 8 : 0
            anchors.rightMargin: I18n.rtl ? 0 : 8
            anchors.verticalCenter: parent.verticalCenter
            width: 14
            height: 14
            iconSize: 14
            source: Icons.file("chevdown")
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            enabled: control.enabled
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: control.open = !control.open
        }
    }

    // Click-away catcher so the dropdown behaves like a real menu. It covers
    // the window while the list is open, the list itself stands above it.
    // Clicks are passed through after closing the dropdown so that a single
    // click can close both the dropdown and whatever stands beneath it (for
    // example the settings panel's close button).
    MouseArea {
        parent: (control.Window && control.Window.contentItem)
            ? control.Window.contentItem : control
        anchors.fill: parent
        z: 990
        visible: control.open
        onClicked: {
            control.open = false
            mouse.accepted = false
        }
    }

    // The list of the options, it is drawn over the window so that it is
    // neither cut off by the panel nor covered by it.
    Rectangle {
        id: list
        parent: (control.Window && control.Window.contentItem)
            ? control.Window.contentItem : control
        visible: control.open
        z: 1000
        width: Math.max(0, Math.min(control.width, parent ? parent.width - 8 : control.width))
        height: Math.min(240, options.count * 30 + 10)
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        ListView {
            id: options
            anchors.fill: parent
            anchors.margins: 5
            clip: true
            // The wheel scrolls the list, the options take the clicks.
            interactive: false
            model: control.model
            delegate: Item {
                required property int index
                required property var modelData
                width: options.width
                height: 30

                readonly property string value: (typeof modelData === "object") ? modelData.value : modelData
                readonly property string text: (typeof modelData === "object") ? modelData.label : modelData

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 1
                    radius: Theme.radiusSmall
                    color: optionMouse.containsMouse ? Theme.surfaceHover : "transparent"
                }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: parent.text
                    color: String(parent.value) === String(control.currentValue)
                        ? Theme.accent : Theme.text
                    font.pixelSize: Theme.fontSize
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    horizontalAlignment: I18n.alignment
                }

                MouseArea {
                    id: optionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        // The value belongs to whoever set currentValue, it
                        // is not written here so that the binding stays.
                        control.activated(parent.value);
                        control.open = false;
                    }
                }
            }
        }

        // The list is scrolled with the wheel when it does not fit.
        WheelHandler {
            target: null
            acceptedModifiers: Qt.NoModifier
            onWheel: (event) => {
                var delta = event.pixelDelta.y !== 0 ? event.pixelDelta.y
                    : event.angleDelta.y;
                if (delta === 0) {
                    event.accepted = false;
                    return;
                }
                var max = Math.max(0, options.contentHeight - options.height);
                var next = Math.max(0, Math.min(max, options.contentY + delta));
                if (next !== options.contentY) {
                    options.contentY = next;
                    event.accepted = true;
                } else {
                    event.accepted = false;
                }
            }
        }
    }

    onOpenChanged: {
        if (open)
            place();
    }

    onEnabledChanged: {
        if (!enabled)
            open = false;
    }

    // The list is gone when the window loses the focus.
    Connections {
        target: control.Window
        function onActiveChanged() {
            if (control.Window && !control.Window.active)
                control.open = false;
        }
    }

    // The list follows the field when the panel is scrolled or when it
    // slides in.
    onXChanged: {
        if (open)
            place();
    }
    onYChanged: {
        if (open)
            place();
    }
    onModelChanged: {
        if (open)
            place();
    }

    Timer {
        id: placeTimer
        interval: 100
        repeat: true
        running: control.open
        onTriggered: control.place()
    }
}
