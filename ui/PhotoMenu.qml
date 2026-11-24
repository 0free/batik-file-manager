import QtQuick
import "../lib"

// The menu of a picture. It is a piece of its own, so that the window can
// draw it above the menu of the files: the menu of the files belongs to the
// window and lies above everything the window shows.
Item {
    id: root

    // The items the menu holds, the picture they work on and the place of
    // the mouse when it was opened.
    property var items: []
    property var entry: null
    property point menuPoint: Qt.point(0, 0)
    property bool open: false

    // The item that was chosen.
    signal chosen(string id)

    function show(items, entry, point) {
        root.items = items ? items : [];
        root.entry = entry ? entry : null;
        root.menuPoint = point ? point : Qt.point(0, 0);
        root.open = true;
    }

    function close() {
        root.open = false;
        root.items = [];
        root.entry = null;
    }

    Rectangle {
        id: panel
        visible: root.open && root.items.length > 0
        width: 220
        height: menuColumn.implicitHeight + 10
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        // The menu stands where the mouse was, but it never leaves the area
        // it is drawn in.
        x: {
            var place = I18n.rtl ? root.menuPoint.x - width : root.menuPoint.x;
            return Math.max(0, Math.min(root.width - width, place));
        }
        y: Math.max(0, Math.min(root.height - height, root.menuPoint.y))

        Column {
            id: menuColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 1

            Repeater {
                model: root.items

                delegate: Rectangle {
                    required property var modelData
                    width: menuColumn.width
                    height: 30
                    radius: Theme.radiusSmall
                    color: itemMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        id: itemIcon
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        iconSize: 16
                        source: Icons.file(modelData.icon)
                    }

                    Text {
                        anchors.left: I18n.rtl ? undefined : itemIcon.right
                        anchors.right: I18n.rtl ? itemIcon.left : parent.right
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: modelData.id === "delete" ? Theme.danger : Theme.text
                        font.pixelSize: Theme.fontSize
                        horizontalAlignment: I18n.alignment
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: itemMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.chosen(modelData.id)
                    }
                }
            }
        }
    }
}
