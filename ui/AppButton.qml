import QtQuick
import "../lib"

// Chrome button: icon only or icon + caption, with hover, active and
// disabled states plus a delayed tooltip. Buttons can optionally report
// drags so that toolbars can reorder themselves, the position is given on
// both axes so that a strip can stand upright as well.
Item {
    id: control

    property string icon: ""
    property string caption: ""
    property bool checked: false
    property string tooltip: ""
    property bool mirrorIcon: true
    property bool closeButton: false
    property bool draggable: false
    property int buttonSize: Theme.toolbarIconSize
    property bool tipVisible: false

    signal clicked()
    signal dragStarted()
    signal dragMoved(real localX, real localY)
    signal dragEnded()

    function showTooltip() {
        tipVisible = true;
        var host = tip.parent;
        if (!host)
            return;
        var point = control.mapToItem(host, 0, 0);
        tip.x = Math.max(4, Math.min(host.width - tip.width - 4,
                                    point.x + control.width / 2 - tip.width / 2));
        var below = point.y + control.height + 5;
        tip.y = below + tip.height <= host.height - 4
            ? below
            : Math.max(4, point.y - tip.height - 5);
    }

    implicitWidth: caption.length > 0 ? Math.max(buttonSize, captionWidth.implicitWidth + 20) : buttonSize
    implicitHeight: caption.length > 0 ? buttonSize + 20 : buttonSize

    Rectangle {
        id: background
        anchors.centerIn: control
        width: control.closeButton ? Math.min(control.width, control.height) - 4 : control.width - 4
        height: control.closeButton ? width : control.height - 4
        radius: control.closeButton ? width / 2 : Theme.radiusSmall
        color: control.closeButton
            ? (hover.containsMouse && control.enabled ? Qt.lighter(Theme.crimson, 1.15) : Theme.crimson)
            : (control.checked ? Theme.accent : (hover.containsMouse && control.enabled ? Theme.surfaceHover : "transparent"))
        Behavior on color {
            ColorAnimation {
                duration: 110
            }
        }
    }

    Icon {
        id: iconItem
        width: control.buttonSize * 0.58
        height: width
        iconSize: width
        x: (control.width - width) / 2
        y: control.caption.length > 0 ? 6 : (control.height - height) / 2
        // A button without an icon has no picture, the empty address is
        // not looked for.
        source: control.icon.length === 0
            ? ""
            : ((control.checked || control.closeButton)
                ? Icons.white(control.icon) : Icons.file(control.icon))
        mirrored: control.mirrorIcon && I18n.rtl
        opacity: control.enabled ? 1 : 0.4
        Behavior on opacity {
            NumberAnimation {
                duration: 120
            }
        }
    }

    Text {
        id: captionWidth
        visible: false
        text: control.caption
        font.pixelSize: Theme.fontSizeSmall
    }

    Text {
        anchors.top: iconItem.bottom
        anchors.topMargin: 3
        anchors.horizontalCenter: parent.horizontalCenter
        visible: control.caption.length > 0
        text: control.caption
        color: control.checked ? Theme.text : Theme.textDim
        font.pixelSize: Theme.fontSizeSmall
        opacity: control.enabled ? 1 : 0.4
    }

    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: control.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

        property real pressX: 0
        property bool moved: false
        property real pressY: 0

        onClicked: {
            if (moved) {
                moved = false;
                return;
            }
            if (!control.enabled)
                return;
            control.clicked();
        }
        onPressed: (m) => {
            pressX = m.x;
            pressY = m.y;
            moved = false;
            if (control.draggable)
                control.dragStarted();
        }
        onPositionChanged: (m) => {
            if (!pressed)
                return;
            if (Math.abs(m.x - pressX) > 6 || Math.abs(m.y - pressY) > 6) {
                moved = true;
                if (control.draggable)
                    control.dragMoved(m.x, m.y);
            }
        }
        onReleased: {
            if (control.draggable)
                control.dragEnded();
        }
    }

    // Tooltip ---------------------------------------------------------------
    Rectangle {
        id: tip
        parent: control.Window && control.Window.contentItem ? control.Window.contentItem : control
        visible: control.tipVisible && control.tooltip.length > 0
        z: 900
        width: tipText.implicitWidth + 16
        height: tipText.implicitHeight + 10
        radius: Theme.radiusSmall
        color: Theme.dark ? "#0b0e13" : "#2b313b"
        border.width: 1
        border.color: Theme.border

        Text {
            id: tipText
            anchors.centerIn: parent
            text: control.tooltip
            color: Theme.dark ? "#e7edf5" : "#f4f6fa"
            font.pixelSize: Theme.fontSizeSmall
        }
    }

    Timer {
        id: tipTimer
        interval: 550
        onTriggered: control.showTooltip()
    }

    onTooltipChanged: {
        tipTimer.stop();
        tipVisible = false;
    }
    Connections {
        target: hover
        function onEntered() {
            if (control.tooltip.length > 0) {
                control.tipVisible = false;
                tipTimer.restart();
            }
        }
        function onExited() {
            tipTimer.stop();
            control.tipVisible = false;
        }
    }
}
