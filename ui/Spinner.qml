import QtQuick
import "../lib"

// The mark of work that is going on: a ring that turns while it stands on the
// screen. It is drawn instead of being a picture, so that it takes the colour
// of the theme and stays sharp at every size.
Item {
    id: spinner
    implicitWidth: 32
    implicitHeight: 32

    // The colour of the ring, the accent of the theme until it is set.
    property color color: Theme.accent
    // The thickness of the ring, a twelfth of its size but never thinner than
    // two pixels.
    property real thickness: Math.max(2, Math.round(Math.min(width, height) / 12))

    // The ring turns while it can be seen.
    RotationAnimation on rotation {
        running: spinner.visible
        from: 0
        to: 360
        duration: 900
        loops: Animation.Infinite
    }

    Canvas {
        id: ring
        anchors.fill: parent

        function colour(alpha) {
            var c = spinner.color;
            return "rgba(" + Math.round(c.r * 255) + ", " + Math.round(c.g * 255)
                + ", " + Math.round(c.b * 255) + ", " + alpha + ")";
        }

        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            var middleX = width / 2;
            var middleY = height / 2;
            var radius = Math.max(1, Math.min(width, height) / 2 - spinner.thickness / 2);
            ctx.lineWidth = spinner.thickness;
            ctx.lineCap = "round";
            // The whole way, faintly: where the ring still has to go.
            ctx.strokeStyle = colour(0.18);
            ctx.beginPath();
            ctx.arc(middleX, middleY, radius, 0, Math.PI * 2);
            ctx.stroke();
            // The way that was gone, bright.
            ctx.strokeStyle = colour(1);
            ctx.beginPath();
            ctx.arc(middleX, middleY, radius, -Math.PI / 2, Math.PI * 0.8);
            ctx.stroke();
        }

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        Connections {
            target: spinner
            function onColorChanged() { ring.requestPaint(); }
            function onThicknessChanged() { ring.requestPaint(); }
        }
    }
}
