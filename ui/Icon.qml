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
        transform: Scale { xScale: root.mirrored ? -1 : 1; origin.x: root.iconSize / 2 }
    }
}
