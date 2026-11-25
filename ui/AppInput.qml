import QtQuick
import "../lib"

// Text field with placeholder, optional clear button and focus ring.
Item {
    id: control

    property string placeholder: ""
    property string text: ""
    property bool showClear: true
    property alias input: input
    property alias echoMode: input.echoMode

    signal accepted()
    signal edited(string value)

    implicitHeight: 32
    implicitWidth: 200

    // The width the field needs to show its text whole, without cutting it
    // off. A field that is made to fit its text takes this width.
    readonly property int fittedWidth: Math.ceil(textMetrics.width)
        + (control.text.length > 0 && control.showClear ? 46 : 20)

    TextMetrics {
        id: textMetrics
        font: input.font
        // The text of the field, or the hint of it when the field is empty.
        text: control.text.length > 0 ? control.text : control.placeholder
    }

    function focusInput() {
        input.forceActiveFocus();
        input.selectAll();
    }

    function setValue(value) {
        input.text = value;
        control.text = value;
    }

    onTextChanged: input.text = text

    Component.onCompleted: input.text = control.text

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: input.activeFocus ? Theme.accent : Theme.border

        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: I18n.rtl && control.showClear && control.text.length > 0 ? 28 : 10
            anchors.rightMargin: !I18n.rtl && control.showClear && control.text.length > 0 ? 28 : 10
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            color: Theme.text
            font.pixelSize: Theme.fontSize
            selectionColor: Theme.accent
            selectedTextColor: Theme.accentText
            horizontalAlignment: I18n.alignment
            onTextChanged: {
                control.text = text;
                control.edited(text);
            }
            onAccepted: control.accepted()
        }

        Text {
            anchors.left: I18n.rtl ? undefined : parent.left
            anchors.right: I18n.rtl ? parent.right : undefined
            anchors.leftMargin: I18n.rtl ? 0 : 10
            anchors.rightMargin: I18n.rtl ? 10 : 0
            anchors.verticalCenter: parent.verticalCenter
            visible: input.text.length === 0
            text: control.placeholder
            color: Theme.textFaint
            font.pixelSize: Theme.fontSize
            horizontalAlignment: I18n.alignment
        }

        Icon {
            id: clearIcon
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.leftMargin: I18n.rtl ? 6 : 0
            anchors.rightMargin: I18n.rtl ? 0 : 6
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            height: 16
            iconSize: 16
            visible: control.showClear && control.text.length > 0
            source: Icons.file("close")

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    input.text = "";
                    control.text = "";
                }
            }
        }
    }
}
