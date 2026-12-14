import QtQuick
import "../lib"

// The edge that changes the width ----------------------------------------
// A slide-in panel stands against the edge of the window, its inner edge
// is taken with the mouse to make the panel wider or narrower. The width
// belongs to the settings, so every panel that slides in from the edge
// keeps the same width. A double click puts the width back.
Rectangle {
    id: handle
    width: 7
    height: parent ? parent.height : 0
    // The edge that lies next to the rest of the window. In a right to
    // left language the panel stands on the other side.
    x: I18n.rtl ? (parent ? parent.width - width : 0) : 0
    color: resizeMouse.containsMouse || resizeMouse.pressed
        ? Theme.accent : "transparent"
    z: 20

    // The width and the place of the mouse when the drag began.
    property real startWidth: 0
    property real startX: 0

    MouseArea {
        id: resizeMouse
        anchors.fill: parent
        // The area of the mouse is a little bigger than the edge, it is
        // easier to find.
        anchors.margins: -3
        hoverEnabled: true
        cursorShape: Qt.SplitHCursor
        onPressed: (m) => {
            handle.startWidth = Config.settingsPanelWidth;
            // The place of the mouse is taken in the scene, the edge
            // moves while the drag goes on and the mouse would keep
            // its place inside it.
            handle.startX = resizeMouse.mapToItem(null, m.x, m.y).x;
        }
        onPositionChanged: (m) => {
            if (!pressed)
                return;
            // Moving the edge away from the rest of the window makes
            // the panel wider.
            var x = resizeMouse.mapToItem(null, m.x, m.y).x;
            var delta = x - handle.startX;
            if (!I18n.rtl)
                delta = -delta;
            Config.settingsPanelWidth = Math.round(
                Math.max(240, Math.min(1200, handle.startWidth + delta)));
        }
        onDoubleClicked: Config.settingsPanelWidth = 340
    }
}
