import QtQuick
import "../lib"

// The bar that stands above the status bar while files are copied, moved or
// deleted. It tells what is done and how much of it is done.
Rectangle {
    id: bar

    color: Theme.bgAlt

    // The room the bar takes.
    implicitHeight: 26

    // The name of the work.
    Text {
        id: label
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Theme.spacing
        text: Fs.progressOperation
        color: Theme.textDim
        font.pixelSize: Theme.fontSizeSmall
    }

    // The number of the files that are done.
    Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.rightMargin: Theme.spacing
        text: I18n.t("progress.current", Fs.progressCurrent, Fs.progressTotal)
        color: Theme.textDim
        font.pixelSize: Theme.fontSizeSmall
    }

    // The line that grows with the work.
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 3
        color: Theme.borderSoft

        Rectangle {
            width: parent.width * (Fs.progressTotal > 0
                ? Math.min(1, Fs.progressCurrent / Fs.progressTotal) : 0)
            height: parent.height
            color: Theme.accent
            // In a right to left language the line grows to the left.
            x: I18n.rtl ? parent.width - width : 0
        }
    }
}
