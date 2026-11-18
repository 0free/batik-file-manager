pragma Singleton

import QtQuick

// Shared helpers for the wheel handling of the views.
//
// The views do not leave the scrolling to the Flickable itself: a horizontal
// layout (the columns stand next to each other) has to be scrolled sideways
// with the wheel, which a Flickable does not do on its own. The helpers below
// turn a wheel event into a step in pixels and apply that step to a
// flickable, with a fallback to the other axis when the wanted one cannot
// scroll.
//
// The distance of one notch is not a fixed number of pixels, the view gives
// it: it knows how tall a row is and how wide a column is. The setting tells
// how many rows or columns one notch of the wheel moves.
QtObject {
    id: scroll

    // How many rows or columns one notch of the wheel moves.
    readonly property int lines: Math.max(1, Math.min(15, Config.scrollRows))

    // The number of rows that a movement of a touchpad moves, when it moves
    // as many pixels as a row is tall. It is the value of the setting that
    // moves the touchpad at its own pace, the setting makes it faster or
    // slower around it.
    readonly property int referenceLines: 3

    // How many rows (or columns) the wheel moves on one axis.
    //
    // The angle of a wheel is given in eighths of a degree, one notch is 15
    // degrees and so 120 units. A notch moves as many rows as the setting
    // says.
    //
    // A device that sends the movement in pixels as well (a touchpad or a
    // wheel with a high resolution) sends the pixels of the same movement.
    // The angle is used then, it tells how many notches it was, the pixels
    // are the finer movement of a touchpad.
    //
    // A device that sends only pixels moves the rows that its pixels are
    // worth. The setting makes it faster or slower around the value of the
    // reference.
    //
    // A positive step moves the content up or to the left, a negative step
    // moves it down or to the right, so that a wheel that is rotated up
    // shows what is above.
    function axisSteps(event, axis, size) {
        if (!event)
            return 0;
        var unit = size > 0 ? size : 1;
        var pixels = 0;
        var angle = 0;
        if (event.pixelDelta)
            pixels = axis === "x" ? event.pixelDelta.x : event.pixelDelta.y;
        if (event.angleDelta)
            angle = axis === "x" ? event.angleDelta.x : event.angleDelta.y;
        var steps = 0;
        if (angle !== 0)
            steps = angle / 120 * lines;
        else if (pixels !== 0)
            steps = pixels / unit * (lines / referenceLines);
        else
            return 0;
        // Natural scrolling turns the wheel the other way round.
        if (event.inverted)
            steps = -steps;
        return steps;
    }

    // The distance of the wheel on one axis, in pixels. The size is the
    // height of a row or the width of a column.
    function axisDelta(event, axis, size) {
        var unit = size > 0 ? size : 1;
        return axisSteps(event, axis, unit) * unit;
    }

    // True when the event carries a movement of the wheel.
    function hasWheel(event) {
        if (!event)
            return false;
        if (event.angleDelta && (event.angleDelta.x !== 0 || event.angleDelta.y !== 0))
            return true;
        if (event.pixelDelta && (event.pixelDelta.x !== 0 || event.pixelDelta.y !== 0))
            return true;
        return false;
    }

    function clamp(value, low, high) {
        return Math.max(low, Math.min(high, value));
    }

    // Scroll a flickable with the wheel. The horizontal axis is the wanted
    // one for a view that shows its columns next to each other, the vertical
    // axis for the other views. When the wanted axis cannot scroll, the
    // other one is tried, so that the wheel never gets stuck.
    // The size of a row and of a column comes from the view: sizeY is the
    // height of a row, sizeX the width of a column.
    // Returns true when the content was moved.
    function flick(flickable, horizontal, event, sizeY, sizeX) {
        if (!flickable || !event)
            return false;
        var unitY = sizeY > 0 ? sizeY : 1;
        var unitX = sizeX > 0 ? sizeX : 1;
        var maxX = Math.max(0, flickable.contentWidth - flickable.width);
        var maxY = Math.max(0, flickable.contentHeight - flickable.height);
        var stepsX = axisSteps(event, "x", unitX);
        var stepsY = axisSteps(event, "y", unitY);
        var moved = false;

        if (horizontal) {
            // The wheel scrolls to the side, a wheel that is tilted sideways
            // is used for that, a plain wheel uses its vertical movement.
            // A plain wheel moves as many columns as it would move rows.
            var sx = stepsX !== 0 ? stepsX : stepsY;
            // A column of the page can be wide, a turn of the wheel must not
            // jump over the whole page with it. One notch of the wheel moves
            // one column at most, a touchpad moves as fast as it likes.
            if (sx > 1)
                sx = 1;
            else if (sx < -1)
                sx = -1;
            if (maxX > 0 && sx !== 0) {
                var x = clamp(flickable.contentX - sx * unitX, 0, maxX);
                if (x !== flickable.contentX) {
                    flickable.contentX = x;
                    moved = true;
                }
            }
            if (!moved && maxY > 0 && stepsY !== 0) {
                var y = clamp(flickable.contentY - stepsY * unitY, 0, maxY);
                if (y !== flickable.contentY) {
                    flickable.contentY = y;
                    moved = true;
                }
            }
        } else {
            // A wheel that is tilted sideways scrolls down, it moves as many
            // rows as it would move columns.
            var sy = stepsY !== 0 ? stepsY : stepsX;
            if (maxY > 0 && sy !== 0) {
                var y2 = clamp(flickable.contentY - sy * unitY, 0, maxY);
                if (y2 !== flickable.contentY) {
                    flickable.contentY = y2;
                    moved = true;
                }
            }
            if (!moved && maxX > 0) {
                // The content is wider than the view. A wheel that is
                // tilted sideways scrolls to the side, and a plain wheel
                // does the same when the view cannot scroll down any more.
                var sx2 = stepsX !== 0 ? stepsX : stepsY;
                if (sx2 !== 0) {
                    var x2 = clamp(flickable.contentX - sx2 * unitX, 0, maxX);
                    if (x2 !== flickable.contentX) {
                        flickable.contentX = x2;
                        moved = true;
                    }
                }
            }
        }
        return moved;
    }
}
