import QtQuick
import QtQuick.Layouts
import "../lib"

// The bar that stands above the status bar while files are copied, moved,
// deleted, compressed or unpacked. It tells what is done and how much of it
// is done.
Rectangle {
    id: bar

    color: Theme.bgAlt

    // The room the bar takes. The bar is as high as the words that stand in
    // it, so that a big font is not cut off.
    implicitHeight: Math.max(26, row.implicitHeight + Theme.spacingSmall * 2)

    // The words of the bar: the name of the work and the number of the
    // files that are done.
    RowLayout {
        id: row

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Theme.spacing
        anchors.rightMargin: Theme.spacing
        spacing: Theme.spacing
        // In a right to left language the name of the work stands on the
        // right, the number on the left.
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

        // The name of the work.
        Text {
            id: label

            Layout.fillWidth: true
            text: Fs.progressOperation
            color: Theme.textDim
            font.pixelSize: Theme.fontSizeSmall
            horizontalAlignment: I18n.alignment
            elide: Text.ElideRight
        }

        // The number of the files that are done.
        Text {
            id: count

            text: I18n.t("progress.current", Fs.progressCurrent, Fs.progressTotal)
            color: Theme.textDim
            font.pixelSize: Theme.fontSizeSmall
        }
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
