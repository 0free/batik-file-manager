import QtQuick
import "../lib"

// The band of the mouse: while the left button is held down and dragged
// over the entries, the band is drawn and the entries that lie in it are
// highlighted. When the button is let go, those entries are picked out.
//
// The band begins on an entry that is pressed and held, or at once in the
// empty space of the view, where there is no file to be carried away. On an
// entry a quick drag of the mouse carries the file, as it always did, so the
// two do not fight over the same gesture.
Rectangle {
    id: selection

    // The view that holds the entries. It tells which entries lie in the
    // band with its function entryRects().
    property Item view: null

    // The button has been held long enough, the band may be drawn.
    property bool armed: false
    // The band is being drawn.
    property bool active: false
    // The band has been used: the click that comes after it is ignored.
    property bool used: false

    // The place of the mouse when the button went down.
    property real startX: 0
    property real startY: 0
    // The place of the mouse now.
    property real nowX: 0
    property real nowY: 0

    // The paths of the entries that lie in the band.
    // A map without a prototype, so that a file called "toString" or
    // "__proto__" is not taken for a key of the object itself.
    property var paths: Object.create(null)

    // The keys that were held when the button went down. The control key
    // means that the entries join the ones that are already picked out.
    property int modifiers: 0

    // How long the button must be held down on an entry before the band takes
    // the place of the drag of the file. In the empty space there is no file
    // to be dragged, so the band begins there at once.
    readonly property int holdTime: 250

    // The band is drawn over the entries.
    visible: active
    z: 50
    x: Math.min(startX, nowX)
    y: Math.min(startY, nowY)
    width: Math.abs(nowX - startX)
    height: Math.abs(nowY - startY)
    color: Theme.accentSoft
    border.color: Theme.accent
    border.width: 1
    radius: Theme.radiusSmall

    Timer {
        id: holdTimer
        interval: selection.holdTime
        repeat: false
        onTriggered: selection.armed = true
    }

    // Another folder puts another list under the mouse. The press that began
    // on the old list may never be let go, because the row or the delegate
    // that held it is gone with the old folder; the band must not wake up
    // over the new folder and follow a mouse that holds no button.
    Connections {
        target: Fs
        function onPathChanged() { selection.cancel() }
    }

    // The button went down on an entry, or in the empty space of the view.
    // The band in the empty space may be drawn at once, there is no file to
    // be carried away there.
    function press(point, mods, atOnce) {
        startX = point.x; startY = point.y;
        nowX = point.x; nowY = point.y;
        modifiers = mods;
        active = false;
        used = false;
        paths = Object.create(null);
        holdTimer.stop();
        if (atOnce === true) {
            armed = true;
        } else {
            armed = false;
            holdTimer.start();
        }
    }

    // The mouse moves.
    function move(point) {
        if (!armed) {
            // The mouse moved before the button was held long enough: the
            // file is dragged and the band is given up.
            if (Math.abs(point.x - startX) > 6 || Math.abs(point.y - startY) > 6)
                holdTimer.stop();
            return;
        }
        // A quiver of the hand is not a band yet.
        if (!active && Math.abs(point.x - startX) <= 3
                && Math.abs(point.y - startY) <= 3)
            return;
        nowX = point.x; nowY = point.y;
        active = true;
        updatePaths();
    }

    // The button was let go. The entries that lie in the band are picked
    // out.
    function release() {
        holdTimer.stop();
        if (active) {
            var list = [];
            for (var path in paths)
                list.push(path);
            if (modifiers & Qt.ShiftModifier && Fs.selected.length > 0) {
                // The shift key stretches the selection from the entry that
                // was picked out last to the last entry of the band.
                Fs.selectRange(lastPath());
            } else {
                // The control key keeps the entries that are already picked
                // out, the band joins them.
                Fs.selectPaths(list, modifiers & Qt.ControlModifier);
            }
            used = true;
            if (view)
                view.interacted();
        }
        armed = false;
        active = false;
        paths = Object.create(null);
    }

    // The band is given up: the press was taken away or the mouse left
    // the view.
    function cancel() {
        holdTimer.stop();
        armed = false;
        active = false;
        paths = Object.create(null);
    }

    // Which entries lie in the band.
    function updatePaths() {
        if (!view)
            return;
        var left = Math.min(startX, nowX);
        var right = Math.max(startX, nowX);
        var top = Math.min(startY, nowY);
        var bottom = Math.max(startY, nowY);
        var map = Object.create(null);
        var rects = view.entryRects();
        for (var i = 0; i < rects.length; i++) {
            var r = rects[i];
            // An entry lies in the band when the two touch each other.
            if (r.x < right && r.x + r.w > left && r.y < bottom && r.y + r.h > top)
                map[r.path] = true;
        }
        paths = map;
    }

    // The last entry of the band in the order of the view.
    function lastPath() {
        var last = "";
        var best = -1;
        for (var i = 0; i < Fs.visible.length; i++) {
            if (paths[Fs.visible[i].path] === true && i > best) {
                best = i;
                last = Fs.visible[i].path;
            }
        }
        return last;
    }
}
