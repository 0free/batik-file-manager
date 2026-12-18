import QtQuick
import "../lib"

// A short note that stands at the bottom of a window and fades away. It
// tells the user what the last thing he did has brought.
Rectangle {
    id: root

    property string message: ""
    property bool isError: false

    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 52
    width: parent ? Math.min(noteText.implicitWidth + 36, parent.width - 16)
        : noteText.implicitWidth + 36
    height: 38
    radius: Theme.radiusSmall
    color: isError ? Theme.danger : Theme.surface
    border.width: 1
    border.color: isError ? Theme.danger : Theme.border
    opacity: message.length > 0 ? 1 : 0
    visible: opacity > 0
    z: 900

    Behavior on opacity {
        NumberAnimation {
            duration: 180
        }
    }

    Text {
        id: noteText
        anchors.centerIn: parent
        width: parent.width - 24
        horizontalAlignment: Text.AlignHCenter
        text: root.message
        color: root.isError ? Theme.accentText : Theme.text
        font.pixelSize: Theme.fontSize
        elide: Text.ElideRight
    }

    Timer {
        id: noteTimer
        interval: 3200
        onTriggered: root.message = ""
    }

    function show(text, error) {
        root.message = text;
        root.isError = error === true;
        noteTimer.restart();
    }
}
