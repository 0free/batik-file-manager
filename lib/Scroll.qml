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
    readonly property int lines: Math.max(10, Math.min(50, Config.scrollRows))

    // The distance one notch of the wheel moves on one axis, in pixels. The
    // size is the height of a row or the width of a column.
    function step(size) {
        return Math.max(1, size) * lines;
    }

    // The step of the wheel on one axis, in pixels. A positive step moves the
    // content up or to the left, a negative step moves it down or to the
    // right, so that a wheel that is rotated up shows what is above.
    // The angle of a wheel is given in eighths of a degree, one notch is 15
    // degrees and so 120 units, which moves the content by the distance of
    // one step. A touchpad tells the distance of its movement in pixels,
    // that one is used as it is.
    function axisDelta(event, axis, distance) {
        if (!event)
            return 0;
        var pixels = 0;
        var angle = 0;
        if (event.pixelDelta)
            pixels = axis === "x" ? event.pixelDelta.x : event.pixelDelta.y;
        if (event.angleDelta)
            angle = axis === "x" ? event.angleDelta.x : event.angleDelta.y;
        var delta = 0;
        if (pixels !== 0)
            delta = pixels;
        else if (angle !== 0)
            delta = angle / 120 * (distance > 0 ? distance : 1);
        else
            return 0;
        // Natural scrolling turns the wheel the other way round.
        if (event.inverted)
            delta = -delta;
        return delta;
    }

    function clamp(value, low, high) {
        return Math.max(low, Math.min(high, value));
    }

    // The distance of a movement, moved to another step size: the same
    // number of lines on the other axis. A wheel that is turned up moves as
    // many rows as it moves columns.
    function scaleDelta(delta, from, to) {
        if (!delta || !from || !to || from === to)
            return delta;
        return delta / from * to;
    }

    // Scroll a flickable with the wheel. The horizontal axis is the wanted
    // one for a view that shows its columns next to each other, the vertical
    // axis for the other views. When the wanted axis cannot scroll, the
    // other one is tried, so that the wheel never gets stuck.
    // The distance of one notch comes from the view: stepY is a row, stepX
    // is a column.
    // Returns true when the content was moved.
    function flick(flickable, horizontal, event, stepY, stepX) {
        if (!flickable || !event)
            return false;
        var maxX = Math.max(0, flickable.contentWidth - flickable.width);
        var maxY = Math.max(0, flickable.contentHeight - flickable.height);
        var deltaX = axisDelta(event, "x", stepX);
        var deltaY = axisDelta(event, "y", stepY);
        var moved = false;

        if (horizontal) {
            // The wheel scrolls to the side, a wheel that is tilted sideways
            // is used for that, a plain wheel uses its vertical movement.
            // A plain wheel moves as many columns as it would move rows.
            var dx = deltaX !== 0 ? deltaX : scaleDelta(deltaY, stepY, stepX);
            if (maxX > 0 && dx !== 0) {
                var x = clamp(flickable.contentX - dx, 0, maxX);
                if (x !== flickable.contentX) {
                    flickable.contentX = x;
                    moved = true;
                }
            }
            if (!moved && maxY > 0 && deltaY !== 0) {
                var y = clamp(flickable.contentY - deltaY, 0, maxY);
                if (y !== flickable.contentY) {
                    flickable.contentY = y;
                    moved = true;
                }
            }
        } else {
            // A wheel that is tilted sideways scrolls down, it moves as many
            // rows as it would move columns.
            var dy = deltaY !== 0 ? deltaY : scaleDelta(deltaX, stepX, stepY);
            if (maxY > 0 && dy !== 0) {
                var y2 = clamp(flickable.contentY - dy, 0, maxY);
                if (y2 !== flickable.contentY) {
                    flickable.contentY = y2;
                    moved = true;
                }
            }
            if (!moved && maxX > 0 && deltaX !== 0) {
                var x2 = clamp(flickable.contentX - deltaX, 0, maxX);
                if (x2 !== flickable.contentX) {
                    flickable.contentX = x2;
                    moved = true;
                }
            }
        }
        return moved;
    }
}
