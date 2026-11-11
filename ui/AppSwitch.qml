import QtQuick
import "../lib"

// Labelled toggle switch.
    Item {
        id: control

    property string label: ""
    property bool checked: false
    property string description: ""
    property string icon: ""

    signal toggled(bool value)

    implicitHeight: label.length > 0 ? (description.length > 0 ? 46 : 34) : 26

    Icon {
        id: iconItem
        anchors.left: I18n.rtl ? undefined : parent.left
        anchors.right: I18n.rtl ? parent.right : undefined
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: I18n.rtl ? 0 : 4
        anchors.rightMargin: I18n.rtl ? 4 : 0
        width: 16
        height: 16
        iconSize: 16
        visible: control.icon.length > 0
        source: control.icon.length > 0 ? Icons.file(control.icon) : ""
    }

    Text {
        id: title
        anchors.left: I18n.rtl ? switchTrack.right : iconItem.left
        anchors.leftMargin: I18n.rtl ? 12 : (control.icon.length > 0 ? 24 : 0)
        anchors.right: I18n.rtl ? iconItem.right : switchTrack.left
        anchors.rightMargin: I18n.rtl ? (control.icon.length > 0 ? 24 : 0) : 12
        anchors.top: parent.top
        text: control.label
        color: Theme.text
        font.pixelSize: Theme.fontSize
        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
        horizontalAlignment: I18n.alignment
    }

    Text {
        anchors.left: I18n.rtl ? switchTrack.right : iconItem.left
        anchors.leftMargin: I18n.rtl ? 12 : (control.icon.length > 0 ? 24 : 0)
        anchors.right: I18n.rtl ? iconItem.right : switchTrack.left
        anchors.rightMargin: I18n.rtl ? (control.icon.length > 0 ? 24 : 0) : 12
        anchors.top: title.bottom
        anchors.topMargin: 2
        visible: control.description.length > 0
        text: control.description
        color: Theme.textFaint
        font.pixelSize: Theme.fontSizeSmall
        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
        horizontalAlignment: I18n.alignment
    }

    Rectangle {
        id: switchTrack
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.leftMargin: I18n.rtl ? 0 : 0
        anchors.verticalCenter: parent.verticalCenter
        width: 40
        height: 22
        radius: 11
        color: control.checked ? Theme.accent : Theme.surfaceAlt
        border.width: 1
        border.color: control.checked ? Theme.accent : Theme.border
        Behavior on color {
            ColorAnimation {
                duration: 140
            }
        }

        Rectangle {
            id: knob
            width: 16
            height: 16
            radius: 8
            y: 3
            x: (control.checked == I18n.rtl) ? 3 : switchTrack.width - width - 3
            color: control.checked ? Theme.accentText : Theme.textDim
            Behavior on x {
                NumberAnimation {
                    duration: 140
                    easing.type: Easing.OutCubic
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: control.toggled(!control.checked)
        }
    }

    MouseArea {
        anchors.fill: parent
        anchors.leftMargin: I18n.rtl ? 48 : 0
        anchors.rightMargin: I18n.rtl ? 0 : 48
        cursorShape: Qt.PointingHandCursor
        onClicked: control.toggled(!control.checked)
    }
}
