import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../lib"

// The photo viewer.
//
// It shows the images of the folder that is shown, one after the other, with
// a strip of thumbnails at the bottom that can be moved through. The viewer
// is used in three places: as a panel beside the files, over the whole view
// and in a window of its own.
Rectangle {
    id: viewer

    // A panel is narrow, the view and the window are wide.
    readonly property bool narrow: width < 460

    // How much bigger the image is than the area it stands in.
    property real zoom: 1
    // The images are decoded at this size. A photo of 6000 pixels would take
    // far too much memory otherwise.
    readonly property int decodeSize: 2560

    // The dialogs of the window that holds the viewer. They are needed for
    // the questions of the menu, the renaming for example.
    property var dialogsHost: null
    // The note that tells what has happened. When the window has none, the
    // viewer keeps one of its own.
    property var toastHost: null

    // The menu of a picture: the items it holds, the picture they work on
    // and the place of the mouse when it was opened.
    property var menuItems: []
    property var menuEntry: null
    property bool menuOpen: false
    property point menuPoint: Qt.point(0, 0)

    // The name of the image and its place in the list.
    readonly property string position: Photos.count > 0 && Photos.index >= 0
        ? (Photos.index + 1) + " / " + Photos.count : ""

    // The width of the panel beside the files. It is kept between 240 and
    // 1200 points, so that the panel never vanishes and never takes the
    // whole window.
    function setPanelWidth(width) {
        Config.photoPanelWidth = Math.round(
            Math.max(240, Math.min(1200, Number(width))));
    }

    // The height of the strip of photos under the picture. The strip is never
    // taller than the room that is left for the picture.
    readonly property int stripHeight: Math.max(40, Math.min(
        Config.photoStripHeight,
        Math.max(40, viewer.height - header.height - 20)))

    // The height of the strip is changed with the mouse. The picture gets the
    // room that the strip does not use.
    function setStripHeight(height) {
        Config.photoStripHeight = Math.round(
            Math.max(40, Math.min(400, Number(height))));
    }

    color: Theme.bg

    // The keyboard ----------------------------------------------------------
    // The arrow keys move through the images. In a right to left language
    // the next image lies to the left.
    function handleKey(key) {
        var forward = Qt.Key_Right;
        var backward = Qt.Key_Left;
        if (I18n.rtl) {
            forward = Qt.Key_Left;
            backward = Qt.Key_Right;
        }
        if (key === forward || key === Qt.Key_Down) {
            Photos.next();
            return true;
        }
        if (key === backward || key === Qt.Key_Up) {
            Photos.previous();
            return true;
        }
        if (key === Qt.Key_Home) {
            Photos.goTo(0);
            return true;
        }
        if (key === Qt.Key_End) {
            Photos.goTo(Photos.count - 1);
            return true;
        }
        if (key === Qt.Key_Escape) {
            Photos.close();
            return true;
        }
        return false;
    }

    // The menu of a picture ---------------------------------------------------
    // The menu is made when it is opened, so that it holds only the things
    // that can be done with the picture that was clicked on.
    function openMenu(entry, point) {
        if (!entry)
            return;
        var items = [];
        items.push({ "id": "open", "label": I18n.t("menu.open"), "icon": "external" });
        items.push({ "id": "editimage", "label": I18n.t("photos.editImage"), "icon": "pencil" });
        items.push({ "id": "copyimage", "label": I18n.t("photos.copyImage"), "icon": "copy" });
        items.push({ "id": "copypath", "label": I18n.t("menu.copyPath"), "icon": "copy" });
        // The things that ask a question need the dialogs of the window.
        if (dialogsHost) {
            items.push({ "id": "openwith", "label": I18n.t("menu.openWith"), "icon": "openwith" });
            items.push({ "id": "rename", "label": I18n.t("menu.rename"), "icon": "pencil" });
            items.push({ "id": "copyto", "label": I18n.t("menu.copyTo"), "icon": "copy" });
            items.push({ "id": "moveto", "label": I18n.t("menu.moveTo"), "icon": "move" });
            items.push({ "id": "delete", "label": I18n.t("menu.deletePermanently"), "icon": "trash" });
        }
        items.push({ "id": "trash", "label": I18n.t("menu.trash"), "icon": "trash" });
        menuItems = items;
        menuEntry = entry;
        menuPoint = point;
        menuOpen = true;
    }

    function menuAction(id) {
        var entry = menuEntry;
        menuOpen = false;
        if (!entry)
            return;
        if (id === "open")
            Fs.openEntry(entry);
        else if (id === "editimage")
            editImage(entry);
        else if (id === "copyimage")
            copyImage(entry);
        else if (id === "copypath")
            copyPath(entry);
        else if (id === "trash")
            Fs.trashEntries([entry.path]);
        else if (!dialogsHost)
            return;
        else if (id === "openwith")
            dialogsHost.showOpenWith(entry);
        else if (id === "rename")
            dialogsHost.showRename(entry);
        else if (id === "copyto")
            dialogsHost.showCopy([entry.path]);
        else if (id === "moveto")
            dialogsHost.showMove([entry.path]);
        else if (id === "delete")
            dialogsHost.showDelete([entry.path]);
    }

    // The picture is opened in a program that can change it.
    function editImage(entry) {
        Helper.exec(["image-editor", entry.path], function (res) {
            if (res && res.ok)
                note(I18n.t("photos.imageOpened"), false);
            else
                note(I18n.t("photos.noEditor"), true);
        });
    }

    // The picture itself is put on the clipboard of the desktop, so that it
    // can be pasted into a text or into a chat.
    function copyImage(entry) {
        Helper.exec(["clipboard-image", entry.path], function (res) {
            if (res && res.ok)
                note(I18n.t("photos.pictureCopied"), false);
            else
                note(I18n.t("photos.pictureCopyFailed"), true);
        });
    }

    // The place of the picture is put on the clipboard.
    function copyPath(entry) {
        Helper.exec(["clipboard", entry.path], function (res) {
            if (res && res.ok)
                note(I18n.t("menu.copiedPath"), false);
            else
                note(I18n.t("menu.copyFailed"), true);
        });
    }

    // A short note tells what has happened. The window has one of its own,
    // the viewer keeps one for itself when it does not.
    function note(text, error) {
        if (toastHost && toastHost.show)
            toastHost.show(text, error === true);
        else
            ownToast.show(text, error === true);
    }

    // A new image is shown: the image is shown from the beginning again.
    Connections {
        target: Photos
        function onCurrentChanged() {
            viewer.zoom = 1;
            imageArea.contentX = 0;
            imageArea.contentY = 0;
        }
    }

    // The header ------------------------------------------------------------
    Rectangle {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Theme.toolbarSize
        color: Theme.bgAlt

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacingSmall
            anchors.rightMargin: Theme.spacingSmall
            spacing: 2
            LayoutMirroring.enabled: I18n.rtl

            Text {
                id: titleText
                Layout.fillWidth: true
                Layout.maximumWidth: 260
                visible: !viewer.narrow
                text: Photos.title
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            Text {
                Layout.fillWidth: true
                visible: viewer.narrow
                text: Photos.title
                color: Theme.text
                font.pixelSize: Theme.fontSizeSmall
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            Text {
                text: viewer.position
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "back"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.previous")
                enabled: Photos.count > 0
                onClicked: Photos.previous()
            }

            AppButton {
                icon: "forward"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.next")
                enabled: Photos.count > 0
                onClicked: Photos.next()
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "sidebar"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.panel")
                checked: Config.photoViewerMode === "panel"
                onClicked: Config.photoViewerMode = "panel"
            }

            AppButton {
                icon: "image"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.fullView")
                checked: Config.photoViewerMode === "view"
                onClicked: Config.photoViewerMode = "view"
            }

            AppButton {
                icon: "window"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.window")
                checked: Config.photoViewerMode === "window"
                onClicked: Config.photoViewerMode = "window"
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "close"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.close")
                onClicked: Photos.close()
            }
        }
    }

    // The image -------------------------------------------------------------
    Flickable {
        id: imageArea
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        // The area between the header and the strip. It is never smaller
        // than nothing, also when the viewer has no size yet.
        height: Math.max(0, strip.y - header.height)
        clip: true
        contentWidth: Math.max(width, bigImage.width)
        contentHeight: Math.max(height, bigImage.height)
        boundsBehavior: Flickable.StopAtBounds
        interactive: viewer.zoom > 1

        Image {
            id: bigImage
            width: imageArea.width * viewer.zoom
            height: imageArea.height * viewer.zoom
            x: Math.max(0, (imageArea.contentWidth - width) / 2)
            y: Math.max(0, (imageArea.contentHeight - height) / 2)
            source: Photos.current.length > 0 ? Format.fileUrl(Photos.current) : ""
            fillMode: Image.PreserveAspectFit
            sourceSize: Qt.size(viewer.decodeSize, viewer.decodeSize)
            asynchronous: true
            cache: false
            smooth: true
        }

        // The wheel zooms the image when the control key is held, otherwise
        // it moves the image when it is bigger than the area.
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                var steps = Scroll.axisSteps(event, "y", 100);
                if (steps === 0)
                    return;
                if (event.modifiers & Qt.ControlModifier) {
                    var z = viewer.zoom * (steps > 0 ? 1.15 : 1 / 1.15);
                    viewer.zoom = Math.max(0.2, Math.min(8, z));
                } else if (viewer.zoom > 1) {
                    var maxY = Math.max(0, imageArea.contentHeight - imageArea.height);
                    imageArea.contentY = Scroll.clamp(imageArea.contentY - steps * 80, 0, maxY);
                }
                event.accepted = true;
            }
        }
    }

    // The right button opens the menu of the picture.
    MouseArea {
        id: imageMenuMouse
        anchors.top: imageArea.top
        anchors.left: imageArea.left
        anchors.right: imageArea.right
        anchors.bottom: imageArea.bottom
        z: 4
        // While the menu is open a click on the picture closes it. Later the
        // button is left alone, so that the picture can be dragged.
        acceptedButtons: viewer.menuOpen
            ? (Qt.LeftButton | Qt.RightButton) : Qt.RightButton
        onClicked: (m) => {
            if (m.button === Qt.RightButton)
                viewer.openMenu(Photos.entry,
                    imageMenuMouse.mapToItem(viewer, m.x, m.y));
            else
                viewer.menuOpen = false;
        }
    }

    // A picture that cannot be read says so, instead of leaving an empty
    // place behind.
    Text {
        anchors.centerIn: imageArea
        width: Math.max(40, imageArea.width - Theme.spacingLarge * 2)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: bigImage.status === Image.Error && Photos.current.length > 0
        text: I18n.t("photos.error")
        color: Theme.textDim
        font.pixelSize: Theme.fontSize
    }

    // The edge that changes the width ----------------------------------------
    // The panel stands beside the files, its inner edge is taken with the
    // mouse to make the panel wider or narrower.
    Rectangle {
        id: resizeHandle
        // Only the panel beside the files can be made wider.
        visible: Config.photoViewerMode === "panel"
        width: 7
        height: parent.height
        // The edge that lies next to the files. In a right to left language
        // the panel stands on the other side.
        x: I18n.rtl ? parent.width - width : 0
        color: resizeMouse.containsMouse || resizeMouse.pressed
            ? Theme.accent : "transparent"
        z: 5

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
                resizeHandle.startWidth = Config.photoPanelWidth;
                // The place of the mouse is taken in the scene, the edge
                // moves while the drag goes on and the mouse would keep
                // its place inside it.
                resizeHandle.startX = resizeMouse.mapToItem(null, m.x, m.y).x;
            }
            onPositionChanged: (m) => {
                if (!pressed)
                    return;
                // Moving the edge away from the files makes the panel wider.
                var x = resizeMouse.mapToItem(null, m.x, m.y).x;
                var delta = x - resizeHandle.startX;
                if (!I18n.rtl)
                    delta = -delta;
                viewer.setPanelWidth(resizeHandle.startWidth + delta);
            }
        }
    }

    // The strip of the images ------------------------------------------------
    Rectangle {
        id: strip
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: viewer.stripHeight
        color: Theme.bgAlt

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        ListView {
            id: filmstrip
            anchors.fill: parent
            anchors.margins: 5
            orientation: ListView.Horizontal
            spacing: 5
            clip: true
            model: Photos.images
            currentIndex: Photos.index
            boundsBehavior: Flickable.StopAtBounds

            // The image that is shown stands in the middle of the strip.
            onCurrentIndexChanged: {
                if (currentIndex >= 0)
                    positionViewAtIndex(currentIndex, ListView.Center);
            }

            // The strip follows the image that is shown, also when the list
            // has moved the current item on its own.
            Connections {
                target: Photos
                function onIndexChanged() {
                    if (Photos.index >= 0)
                        filmstrip.positionViewAtIndex(Photos.index, ListView.Center);
                }
            }

            delegate: Item {
                id: thumb
                required property var modelData
                required property int index
                width: strip.height - 10
                height: strip.height - 10

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.radiusSmall
                    color: Theme.surface
                    border.width: thumb.index === Photos.index ? 2 : 0
                    border.color: Theme.accent
                }

                Image {
                    anchors.fill: parent
                    anchors.margins: 2
                    source: Format.fileUrl(thumb.modelData.path)
                    fillMode: Image.PreserveAspectFit
                    sourceSize: Qt.size(160, 160)
                    asynchronous: true
                    cache: false
                    opacity: thumb.index === Photos.index ? 1 : 0.7
                }

                MouseArea {
                    id: thumbMouse
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: (m) => {
                        Photos.goTo(thumb.index);
                        // The right button opens the menu of that picture.
                        if (m.button === Qt.RightButton)
                            viewer.openMenu(thumb.modelData,
                                thumbMouse.mapToItem(viewer, m.x, m.y));
                    }
                }
            }
        }
    }

    // The edge that changes the height ----------------------------------------
    // The top border of the strip is taken with the mouse to make the strip
    // taller or shorter. The picture grows when the strip becomes shorter.
    Rectangle {
        id: stripHandle
        // The edge lies on the border between the picture and the strip, half
        // of it is over the picture and half of it over the strip.
        anchors.top: strip.top
        anchors.topMargin: -5
        anchors.left: parent.left
        anchors.right: parent.right
        height: 10
        z: 5
        color: stripMouse.containsMouse || stripMouse.pressed
            ? Theme.accent : "transparent"

        // The height and the place of the mouse when the drag began.
        property real startHeight: 0
        property real startY: 0

        MouseArea {
            id: stripMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.SplitVCursor
            onPressed: (m) => {
                stripHandle.startHeight = viewer.stripHeight;
                // The place of the mouse is taken in the scene, the edge
                // moves while the drag goes on and the mouse would keep
                // its place inside it.
                stripHandle.startY = stripMouse.mapToItem(null, m.x, m.y).y;
            }
            onPositionChanged: (m) => {
                if (!pressed)
                    return;
                // Moving the edge up makes the strip taller.
                var y = stripMouse.mapToItem(null, m.x, m.y).y;
                var delta = stripHandle.startY - y;
                viewer.setStripHeight(stripHandle.startHeight + delta);
            }
        }
    }

    // The menu of the picture ------------------------------------------------
    Rectangle {
        id: photoMenu
        visible: viewer.menuOpen && viewer.menuItems.length > 0
        z: 800
        width: 220
        height: photoMenuColumn.implicitHeight + 10
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        // The menu stands where the mouse was, but it never leaves the
        // viewer.
        x: {
            var place = I18n.rtl
                ? viewer.menuPoint.x - width : viewer.menuPoint.x;
            return Math.max(0, Math.min(viewer.width - width, place));
        }
        y: Math.max(0, Math.min(viewer.height - height, viewer.menuPoint.y))

        Column {
            id: photoMenuColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 1

            Repeater {
                model: viewer.menuItems

                delegate: Rectangle {
                    required property var modelData
                    width: photoMenuColumn.width
                    height: 30
                    radius: Theme.radiusSmall
                    color: itemMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        id: photoMenuIcon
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
                        anchors.left: I18n.rtl ? undefined : photoMenuIcon.right
                        anchors.right: I18n.rtl ? photoMenuIcon.left : parent.right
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
                        onClicked: viewer.menuAction(modelData.id)
                    }
                }
            }
        }
    }

    // The note of the viewer. The window has one of its own, this one is
    // only used when it does not.
    Toast {
        id: ownToast
    }
}
