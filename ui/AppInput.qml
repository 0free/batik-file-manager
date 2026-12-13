import QtQuick
import "../lib"

// Text field with placeholder, optional clear button and focus ring.
Item {
    id: control

    property string placeholder: ""
    property string text: ""
    property bool showClear: true
    // Room at the leading edge for a button or a mark that belongs to the
    // field, such as the options of the search.
    property int leadingSpace: 0
    property alias input: textInput
    property alias echoMode: textInput.echoMode

    signal accepted()
    signal edited(string value)

    implicitHeight: 32
    implicitWidth: 200

    // The width the field needs to show its text whole, without cutting it
    // off. A field that is made to fit its text takes this width.
    readonly property int fittedWidth: Math.ceil(textMetrics.width)
        + (control.text.length > 0 && control.showClear ? 46 : 20)
        + control.leadingSpace

    TextMetrics {
        id: textMetrics
        font: textInput.font
        // The text of the field, or the hint of it when the field is empty.
        text: control.text.length > 0 ? control.text : control.placeholder
    }

    function focusInput() {
        textInput.forceActiveFocus();
        textInput.selectAll();
    }

    function setValue(value) {
        textInput.text = value;
        control.text = value;
    }

    onTextChanged: textInput.text = text

    Component.onCompleted: textInput.text = control.text

    Rectangle {
        anchors.fill: parent
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: textInput.activeFocus ? Theme.accent : Theme.border

        TextInput {
            id: textInput
            anchors.fill: parent
            // The room for a mark at the leading edge sits on the side the
            // text begins: on the left normally, on the right when the
            // interface is written right-to-left. (The clear button takes
            // the room at the other edge.)
            anchors.leftMargin: (I18n.rtl && control.showClear && control.text.length > 0 ? 28 : 10)
                + (!I18n.rtl ? control.leadingSpace : 0)
            anchors.rightMargin: (!I18n.rtl && control.showClear && control.text.length > 0 ? 28 : 10)
                + (I18n.rtl ? control.leadingSpace : 0)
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
            anchors.leftMargin: I18n.rtl ? 0 : 10 + control.leadingSpace
            anchors.rightMargin: I18n.rtl ? 10 + control.leadingSpace : 0
            anchors.verticalCenter: parent.verticalCenter
            visible: textInput.text.length === 0
            text: control.placeholder
            elide: Text.ElideRight
            clip: true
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
                    textInput.text = "";
                    control.text = "";
                }
            }
        }
    }
}
