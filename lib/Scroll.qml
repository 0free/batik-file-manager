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
QtObject {
    id: scroll

    // The distance one notch of the wheel moves the content, in pixels. It can
    // be changed in the settings.
    readonly property int notch: Math.max(200, Config.scrollSpeed)

    // The step of the wheel on one axis, in pixels. A positive step moves the
    // content up or to the left, a negative step moves it down or to the
    // right, so that a wheel that is rotated up shows what is above.
    // The angle of a wheel is given in eighths of a degree, one notch is 15
    // degrees and so 120 units, which gets scaled down to a comfortable step.
    function axisDelta(event, axis) {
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
            delta = angle * notch / 120;
        else
            return 0;
        // Natural scrolling turns the wheel the other way round.
        if (event.inverted)
            delta = -delta;
        return delta;
    }

    // The step of the wheel on the vertical axis.
    function step(event) {
        return axisDelta(event, "y");
    }

    // The step of the wheel on the horizontal axis.
    function stepX(event) {
        return axisDelta(event, "x");
    }

    function clamp(value, low, high) {
        return Math.max(low, Math.min(high, value));
    }

    // Scroll a flickable with the wheel. The horizontal axis is the wanted
    // one for a view that shows its columns next to each other, the vertical
    // axis for the other views. When the wanted axis cannot scroll, the
    // other one is tried, so that the wheel never gets stuck.
    // Returns true when the content was moved.
    function flick(flickable, horizontal, event) {
        if (!flickable || !event)
            return false;
        var maxX = Math.max(0, flickable.contentWidth - flickable.width);
        var maxY = Math.max(0, flickable.contentHeight - flickable.height);
        var deltaX = axisDelta(event, "x");
        var deltaY = axisDelta(event, "y");
        var moved = false;

        if (horizontal) {
            // The wheel scrolls to the side, a wheel that is tilted sideways
            // is used for that, a plain wheel uses its vertical movement.
            var dx = deltaX !== 0 ? deltaX : deltaY;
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
            var dy = deltaY !== 0 ? deltaY : deltaX;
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
