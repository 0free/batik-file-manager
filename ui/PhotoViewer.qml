import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../lib"

// The photo viewer.
//
// It shows the images of the folder that is shown, one after the other, with
// a strip of thumbnails that can be moved through. The strip is a row under
// the picture, and a column beside it when the viewer is a panel beside the
// files. The viewer is used in three places: as a panel beside the files,
// over the whole view and in a window of its own.
Rectangle {
    id: viewer

    // A panel is narrow, the view and the window are wide.
    readonly property bool narrow: width < 460

    // How much bigger the image is than the area it stands in.
    property real zoom: 1
    // The images are decoded at this size. A photo of 6000 pixels would take
    // far too much memory otherwise. The narrow panel needs less than the
    // view that covers the whole window.
    readonly property int decodeSize: verticalStrip ? 1280 : 2560
    // The small picture that comes first. It is decoded much faster than the
    // sharp one, so that the photo is on the screen at once.
    readonly property int previewSize: 512

    // The viewer reads its pictures only when it stands on the screen. A
    // viewer that is hidden would read and decode the whole folder for
    // nothing, and the work would take the speed from the viewer that is
    // shown.
    property bool wantsPictures: false
    // The small picture of the photo that is shown is there: the sharp one
    // may be decoded now. The two do not decode at the same time, so that
    // the machine has one job and not two.
    property bool sharpAsked: false
    // The picture is on the screen: the strip of the thumbnails may fill
    // itself now.
    property bool stripAllowed: false
    // The picture on the disk was changed: the pictures are read again.
    property bool reloadBlank: false
    // The one picture that changed. Only its small picture is read again;
    // the pictures of the other files stay as they are.
    property string reloadPath: ""

    Timer {
        id: reloadTimer
        interval: 80
        repeat: false
        onTriggered: viewer.reloadBlank = false
    }

    // The viewer goes away: the pictures it holds are of no use now.
    onWantsPicturesChanged: {
        if (!wantsPictures) {
            sharpAsked = false;
            stripAllowed = false;
        }
    }

    // The dialogs of the window that holds the viewer. They are needed for
    // the questions of the menu, the renaming for example.
    property var dialogsHost: null
    // The note that tells what has happened. When the window has none, the
    // viewer keeps one of its own.
    property var toastHost: null
    // The window that draws the menu of the picture. The menu of the files
    // belongs to the window and lies above everything the window shows, so
    // the menu of the picture is drawn there too. When there is no window,
    // the viewer draws the menu itself.
    property var menuHost: null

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

    // The thumbnails stand in a row under the picture. When the viewer is a
    // panel beside the files, they stand in a column, for the panel is too
    // narrow for a row of them.
    readonly property bool verticalStrip: Config.photoViewerMode === "panel"

    // The room the strip of the photos takes: the height of the row, the
    // width of the column. The strip never takes more room than the picture
    // keeps.
    readonly property int stripSize: Math.max(40, Math.min(
        Config.photoStripHeight,
        verticalStrip
            ? Math.max(40, viewer.width - 120)
            : Math.max(40, viewer.height - header.height - 20)))

    // The size of the strip is changed with the mouse. The picture gets the
    // room that the strip does not use.
    function setStripSize(size) {
        Config.photoStripHeight = Math.round(
            Math.max(40, Math.min(400, Number(size))));
    }

    color: Theme.bg

    // The viewer takes the keys when it stands in a window of its own. In the
    // other places the keys are given to it by the view that holds it.
    property bool keyboardFocus: false

    focus: keyboardFocus

    Keys.onPressed: (event) => {
        if (viewer.handleKey(event.key, event.modifiers))
            event.accepted = true;
    }

    // The keyboard ----------------------------------------------------------
    // The arrow keys move through the images. In a right to left language
    // the next image lies to the left. The delete key throws the image that
    // is shown away, with the shift key it removes it for good.
    function handleKey(key, modifiers) {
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
        if (key === Qt.Key_Delete && Photos.current.length > 0) {
            // The picture that is shown is thrown away, not the files that
            // are picked in the list behind it.
            if (modifiers & Qt.ShiftModifier)
                deleteShown();
            else
                trashShown();
            return true;
        }
        if (key === Qt.Key_Escape) {
            Photos.close();
            return true;
        }
        return false;
    }

    // The picture that is shown goes to the trash.
    function trashShown() {
        if (Photos.current.length === 0)
            return;
        Fs.trashEntries([Photos.current]);
    }

    // The picture that is shown is removed for good. The question is asked
    // when the window that holds the viewer has the boxes for it.
    function deleteShown() {
        if (Photos.current.length === 0)
            return;
        if (dialogsHost)
            dialogsHost.showDelete([Photos.current]);
        else
            Fs.deleteEntries([Photos.current]);
    }

    // The menu of a picture ---------------------------------------------------
    // The menu is made when it is opened, so that it holds only the things
    // that can be done with the picture that was clicked on.
    function openMenu(entry, point) {
        if (!entry)
            return;
        var items = [];
        items.push({ "id": "open", "label": I18n.t("menu.open"), "icon": "external" });
        // The picture can be changed in the editor of batik, or in a
        // program of the desktop.
        if (PhotoEditor.canEdit(entry))
            items.push({ "id": "editimage", "label": I18n.t("imageEdit.open"), "icon": "pencil" });
        items.push({ "id": "editexternal", "label": I18n.t("imageEdit.external"), "icon": "openwith" });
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
        // The menu is drawn by the window when it can, so that it lies above
        // the menu of the files.
        if (menuHost)
            menuHost.showPhotoMenu(items, entry, viewer.mapToItem(null, point.x, point.y), viewer);
        else
            ownMenu.show(items, entry, point);
    }

    // The menu is closed.
    function closeMenu() {
        menuOpen = false;
        ownMenu.close();
    }

    // The picture with the given path, taken from the list of the pictures
    // of the folder. The strip keeps only the paths, so the whole piece of
    // the file is looked up when it is needed.
    function entryForPath(path) {
        var list = Photos.images;
        for (var i = 0; i < list.length; i++) {
            if (list[i].path === path)
                return list[i];
        }
        return null;
    }

    function menuAction(id) {
        var entry = menuEntry;
        menuOpen = false;
        ownMenu.close();
        if (!entry)
            return;
        if (id === "open")
            Fs.openEntry(entry);
        else if (id === "editimage")
            PhotoEditor.open(entry);
        else if (id === "editexternal")
            editExternal(entry);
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
    function editExternal(entry) {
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
            // The sharp picture of the last one is of no use now. The small
            // picture of the new one comes first.
            viewer.sharpAsked = false;
            viewer.stripAllowed = false;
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

            AppButton {
                visible: Photos.entry !== null && PhotoEditor.canEdit(Photos.entry)
                icon: "pencil"
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("imageEdit.open")
                onClicked: PhotoEditor.open(Photos.entry)
            }

            Item {
                Layout.preferredWidth: Theme.spacingSmall
                Layout.fillHeight: true
            }

            AppButton {
                icon: "close"
                closeButton: true
                buttonSize: Config.photoIconSize
                tooltip: I18n.t("photos.close")
                onClicked: Photos.close()
            }
        }
    }

    // The image -------------------------------------------------------------
    Flickable {
        id: imageArea

        // The picture lies beside the strip when the strip is a column, else
        // it lies above it.
        x: viewer.verticalStrip
            ? (I18n.rtl ? strip.x + strip.width : 0)
            : 0
        y: header.height
        width: viewer.verticalStrip
            ? parent.width - strip.width
            : parent.width
        // The area between the header and the strip. It is never smaller
        // than nothing, also when the viewer has no size yet.
        height: viewer.verticalStrip ? parent.height - header.height
            : Math.max(0, strip.y - header.height)
        clip: true
        contentWidth: Math.max(width, bigImage.width)
        contentHeight: Math.max(height, bigImage.height)
        boundsBehavior: Flickable.StopAtBounds
        interactive: viewer.zoom > 1

        Image {
            id: previewImage
            width: imageArea.width * viewer.zoom
            height: imageArea.height * viewer.zoom
            x: Math.max(0, (imageArea.contentWidth - width) / 2)
            y: Math.max(0, (imageArea.contentHeight - height) / 2)
            source: viewer.wantsPictures && Photos.current.length > 0
                && (!viewer.reloadBlank || Photos.current !== viewer.reloadPath)
                ? Format.fileUrl(Photos.current) : ""
            fillMode: Image.PreserveAspectFit
            sourceSize: Qt.size(viewer.previewSize, viewer.previewSize)
            asynchronous: true
            cache: false
            smooth: true
            // The small picture stands under the sharp one, and it goes
            // away when the sharp one is there.
            visible: bigImage.status !== Image.Ready
                && previewImage.status === Image.Ready
            onStatusChanged: {
                // The small picture of the photo that is shown is there: the
                // sharp one may be decoded now.
                if (!viewer.wantsPictures)
                    return;
                if (status === Image.Ready) {
                    if (String(previewImage.source) === Format.fileUrl(Photos.current))
                        viewer.sharpAsked = true;
                } else if (status === Image.Error) {
                    // The picture cannot be read at all: the sharp one says
                    // so too.
                    viewer.sharpAsked = true;
                }
            }
        }

        Image {
            id: bigImage
            width: imageArea.width * viewer.zoom
            height: imageArea.height * viewer.zoom
            x: Math.max(0, (imageArea.contentWidth - width) / 2)
            y: Math.max(0, (imageArea.contentHeight - height) / 2)
            source: viewer.sharpAsked && Photos.current.length > 0
                && (!viewer.reloadBlank || Photos.current !== viewer.reloadPath)
                ? Format.fileUrl(Photos.current) : ""
            fillMode: Image.PreserveAspectFit
            sourceSize: Qt.size(viewer.decodeSize, viewer.decodeSize)
            asynchronous: true
            cache: false
            smooth: true
            onStatusChanged: {
                // The picture is on the screen: the strip of the thumbnails
                // may fill itself now.
                if (status === Image.Ready || status === Image.Error)
                    viewer.stripAllowed = true;
            }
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
        // The picture can be dragged with the left button, so the mouse area
        // takes only the right button. A click beside the menu closes it.
        acceptedButtons: Qt.RightButton
        onClicked: (m) => {
            if (m.button === Qt.RightButton)
                viewer.openMenu(Photos.entry,
                    imageMenuMouse.mapToItem(viewer, m.x, m.y));
        }
    }

    // A picture that cannot be read says so, instead of leaving an empty
    // place behind.
    Text {
        anchors.centerIn: imageArea
        width: Math.max(40, imageArea.width - Theme.spacingLarge * 2)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: Photos.current.length > 0
            && (bigImage.status === Image.Error || previewImage.status === Image.Error)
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
    // The strip keeps its own list of the pictures. The list of the folder
    // is made anew every time the folder is read, even when the pictures
    // are the same; the strip would load all its thumbnails again then.
    ListModel { id: stripModel }

    // The pictures that stand in the strip, in their order.
    property var stripPaths: []

    // Put the pictures of the folder into the strip. Nothing is done when
    // they are already there in the same order.
    function fillStrip() {
        var list = Photos.images;
        var same = list.length === stripPaths.length;
        if (same) {
            for (var i = 0; i < list.length; i++) {
                if (list[i].path !== stripPaths[i]) {
                    same = false;
                    break;
                }
            }
        }
        if (same)
            return;
        stripPaths = [];
        stripModel.clear();
        for (var j = 0; j < list.length; j++) {
            stripModel.append({ "path": list[j].path });
            stripPaths.push(list[j].path);
        }
    }

    Component.onCompleted: {
        fillStrip();
    }

    Connections {
        target: Photos
        function onImagesChanged() {
            viewer.fillStrip();
        }
    }

    Rectangle {
        id: strip

        // The strip lies beside the picture when it stands in a column.
        readonly property bool atSide: viewer.verticalStrip

        color: Theme.bgAlt

        // In a row the strip lies under the picture and reaches from the
        // left to the right. In a column it lies beside the picture, on the
        // side that is away from the files, and reaches from the header to
        // the bottom.
        x: atSide ? (I18n.rtl ? 0 : parent.width - viewer.stripSize) : 0
        y: atSide ? header.height : parent.height - viewer.stripSize
        width: atSide ? viewer.stripSize : parent.width
        height: atSide ? parent.height - header.height : viewer.stripSize

        // The line between the picture and the strip.
        Rectangle {
            x: strip.atSide ? (I18n.rtl ? strip.width - 1 : 0) : 0
            width: strip.atSide ? 1 : strip.width
            height: strip.atSide ? strip.height : 1
            color: Theme.borderSoft
        }

        ListView {
            id: filmstrip
            anchors.fill: parent
            anchors.margins: 5
            orientation: strip.atSide ? ListView.Vertical : ListView.Horizontal
            spacing: 5
            clip: true
            model: stripModel
            currentIndex: Photos.index
            boundsBehavior: Flickable.StopAtBounds

            // The image that is shown stands in the middle of the strip.
            onCurrentIndexChanged: {
                if (currentIndex >= 0 && currentIndex < filmstrip.count)
                    positionViewAtIndex(currentIndex, ListView.Center);
            }

            // The strip follows the image that is shown, also when the list
            // has moved the current item on its own.
            Connections {
                target: Photos
                function onIndexChanged() {
                    if (Photos.index >= 0 && Photos.index < filmstrip.count)
                        filmstrip.positionViewAtIndex(Photos.index, ListView.Center);
                }
            }

            delegate: Item {
                id: thumb
                required property string path
                required property int index
                // The thumbnails are squares, their side is the room that
                // the strip leaves them.
                width: strip.atSide ? strip.width - 10 : strip.height - 10
                height: strip.atSide ? strip.width - 10 : strip.height - 10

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
                    source: viewer.wantsPictures && viewer.stripAllowed
                        && (!viewer.reloadBlank || thumb.path !== viewer.reloadPath)
                        ? Format.fileUrl(thumb.path) : ""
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
                    // The right button opens the menu of the picture at
                    // once, without a left click on it first.
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: (m) => {
                        Photos.goTo(thumb.index);
                        // The right button opens the menu of that picture.
                        if (m.button === Qt.RightButton)
                            viewer.openMenu(viewer.entryForPath(thumb.path),
                                thumbMouse.mapToItem(viewer, m.x, m.y));
                    }
                }
            }
        }
    }

    // The edge that changes the size ------------------------------------------
    // The border between the picture and the strip is taken with the mouse
    // to make the strip bigger or smaller. The picture grows when the strip
    // becomes smaller.
    Rectangle {
        id: stripHandle
        // The edge lies on the border between the picture and the strip, half
        // of it is over the picture and half of it over the strip.
        x: strip.atSide
            ? (I18n.rtl ? strip.x + strip.width - 5 : strip.x - 5)
            : 0
        y: strip.atSide ? header.height : strip.top - 5
        width: strip.atSide ? 10 : parent.width
        height: strip.atSide ? parent.height - header.height : 10
        z: 5
        color: stripMouse.containsMouse || stripMouse.pressed
            ? Theme.accent : "transparent"

        // The size of the strip and the place of the mouse when the drag
        // began.
        property real startSize: 0
        property real startX: 0
        property real startY: 0

        MouseArea {
            id: stripMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: strip.atSide ? Qt.SplitHCursor : Qt.SplitVCursor
            onPressed: (m) => {
                stripHandle.startSize = viewer.stripSize;
                // The place of the mouse is taken in the scene, the edge
                // moves while the drag goes on and the mouse would keep
                // its place inside it.
                var place = stripMouse.mapToItem(null, m.x, m.y);
                stripHandle.startX = place.x;
                stripHandle.startY = place.y;
            }
            onPositionChanged: (m) => {
                if (!pressed)
                    return;
                var place = stripMouse.mapToItem(null, m.x, m.y);
                var delta = 0;
                if (strip.atSide) {
                    // Moving the edge towards the files makes the column
                    // wider.
                    delta = place.x - stripHandle.startX;
                    if (!I18n.rtl)
                        delta = -delta;
                } else {
                    // Moving the edge up makes the row taller.
                    delta = stripHandle.startY - place.y;
                }
                viewer.setStripSize(stripHandle.startSize + delta);
            }
        }
    }

    // The menu of the picture ------------------------------------------------
    // The window draws the menu when it can, so that it lies above the menu
    // of the files. The viewer draws the menu itself when there is no window.
    PhotoMenu {
        id: ownMenu
        anchors.fill: parent
        z: 800
        onChosen: (id) => viewer.menuAction(id)
    }

    // A click beside the menu closes it.
    MouseArea {
        anchors.fill: parent
        visible: ownMenu.open
        z: 799
        acceptedButtons: Qt.LeftButton
        onClicked: viewer.closeMenu()
    }

    // The note of the viewer. The window has one of its own, this one is
    // only used when it does not.
    Toast {
        id: ownToast
    }

    // A picture was saved in the editor: the file on the disk changed and
    // the pictures have to be read again, or the viewer would show the old
    // one from its cache.
    Connections {
        target: PhotoEditor
        function onSaved() {
            viewer.reloadPath = PhotoEditor.path;
            viewer.reloadBlank = true;
            reloadTimer.restart();
        }
    }

    // Pictures that are dropped into the viewer form the list it steps
    // through.
    DropArea {
        anchors.fill: parent
        onEntered: (drag) => {
            drag.accepted = true;
        }
        onDropped: (drop) => {
            var paths = Fs.dropPaths(drop);
            if (paths.length > 0)
                Photos.openPaths(paths);
        }
    }
}
