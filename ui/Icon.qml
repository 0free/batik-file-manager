import QtQuick
import "../lib"

// Crisp vector icon with a fixed pixel footprint.
Item {
    id: root

    property string source: ""
    property real iconSize: Theme.iconSize
    property bool mirrored: false

    implicitWidth: iconSize
    implicitHeight: iconSize

    Image {
        anchors.fill: parent
        source: root.source
        fillMode: Image.PreserveAspectFit
        sourceSize.width: Math.round(root.iconSize * 2)
        sourceSize.height: Math.round(root.iconSize * 2)
        smooth: true
        mipmap: true
        asynchronous: true
        // A mirrored icon is turned around its own middle, so that it does
        // not wander off its place.
        transform: Scale {
            xScale: root.mirrored ? -1 : 1
            origin.x: root.width / 2
            origin.y: root.height / 2
        }
    }
}
