import QtQuick
import "../lib"

// Labelled slider used throughout the settings panel.
Item {
    id: control

    property string label: ""
    property real from: 0
    property real to: 100
    property real value: 50
    // The value that is shown. It follows value, but it can also be moved
    // by the mouse without touching the binding of value.
    property real current: value
    property string suffix: ""
    property bool integer: true
    // The number of the value is shown above the bar. A slider that stands
    // in a row of buttons has no room for it.
    property bool showValue: true
    // The size of the steps the value moves by. The value snaps to it.
    property real step: 1

    signal moved(real value)

    onValueChanged: current = value

    // How much of the range is filled. A range without a width would give a
    // number that is not a number.
    readonly property real span: to - from
    readonly property real ratio: span !== 0 ? (current - from) / span : 0

    implicitHeight: label.length > 0 ? 46 : (showValue ? 30 : 28)

    Text {
        id: title
        visible: control.label.length > 0
        text: control.label
        color: Theme.textDim
        font.pixelSize: Theme.fontSize
        anchors.left: I18n.rtl ? undefined : parent.left
        anchors.right: I18n.rtl ? parent.right : undefined
        anchors.top: parent.top
        horizontalAlignment: I18n.alignment
    }

    Text {
        id: readout
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.top: parent.top
        visible: control.showValue
        text: (control.integer ? Math.round(control.current) : control.current.toFixed(1)) + control.suffix
        color: Theme.text
        font.pixelSize: Theme.fontSize
        font.family: Theme.monoFamily
    }

    Item {
        id: track
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 6
        height: 22

        Rectangle {
            id: groove
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.right: parent.right
            height: 5
            radius: 2.5
            color: Theme.surfaceAlt
            border.width: 1
            border.color: Theme.borderSoft
        }

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            x: I18n.rtl ? knob.x + knob.width / 2 : 0
            width: I18n.rtl ? parent.width - x : knob.x + knob.width / 2
            height: 5
            radius: 2.5
            color: Theme.accent
        }

        Rectangle {
            id: knob
            width: 15
            height: 15
            radius: 7.5
            anchors.verticalCenter: parent.verticalCenter
            x: Math.max(0, Math.min(parent.width - width,
                (I18n.rtl ? 1 - control.ratio : control.ratio) * (parent.width - width)))
            color: Theme.text
            border.width: 2
            border.color: Theme.accent
            Behavior on x {
                NumberAnimation {
                    duration: 90
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            function setFromX(mx) {
                var ratio = track.width > 0 ? Math.max(0, Math.min(1, mx / track.width)) : 0;
                if (I18n.rtl)
                    ratio = 1 - ratio;
                var raw = control.from + ratio * control.span;
                var snapped = control.integer && control.step > 0
                    ? Math.round(raw / control.step) * control.step
                    : raw;
                if (snapped !== control.current) {
                    control.current = snapped;
                    control.moved(snapped);
                }
            }
            onPressed: (m) => setFromX(m.x)
            onPositionChanged: (m) => {
                if (pressed)
                    setFromX(m.x);
            }
        }
    }
}
