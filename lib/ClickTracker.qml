import QtQuick

// Remembers the last click of the mouse.
//
// A view that moves its content when an entry is selected pulls the entry
// out from under the cursor: the second click of a double click belongs to
// another entry then. The tracker keeps the entry of the first click, so
// that a double click opens the entry that was clicked, even when the view
// has moved in between.
//
// Every view has a tracker of its own, so that a click in one view does not
// disturb the next one.
QtObject {
    id: tracker

    // The entry of the last click, with the place and the time of it.
    property var lastEntry: null
    property real lastX: 0
    property real lastY: 0
    property double lastTime: 0
    // True when the double click has been opened already.
    property bool opened: false

    // How long two clicks may lie apart to be a double click.
    readonly property int interval: 400
    // How far the two clicks may lie apart, in pixels.
    readonly property int distance: 40

    // A click of the mouse at the given place of the scene.
    function press(x, y, entry) {
        var now = Date.now();
        if (tracker.lastEntry !== null
                && (now - tracker.lastTime) < tracker.interval
                && Math.abs(x - tracker.lastX) < tracker.distance
                && Math.abs(y - tracker.lastY) < tracker.distance) {
            // The second click of a double click: the entry of the first
            // click is kept, the view may have moved in between.
            return;
        }
        tracker.lastEntry = entry;
        tracker.lastX = x;
        tracker.lastY = y;
        tracker.lastTime = now;
        tracker.opened = false;
    }

    // The entry that a double click opens: the one of the first click.
    // Nothing is returned when the double click has been opened already.
    function doubleClick(entry) {
        if (tracker.opened)
            return null;
        tracker.opened = true;
        var now = Date.now();
        if (tracker.lastEntry !== null && (now - tracker.lastTime) < tracker.interval)
            return tracker.lastEntry;
        return entry;
    }
}
