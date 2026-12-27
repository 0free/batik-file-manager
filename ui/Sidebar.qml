import QtQuick
import "../lib"

// Sidebar: standard places, mounted devices and quick filters.
Rectangle {
    id: side

    color: Theme.bgAlt
    property bool periodEditMode: false
    // The window that shows the menus. The device of the sidebar has one of
    // its own: the right click on a device offers to mount it, to unmount
    // it or to take it out.
    property var menuHost: null
    // The device the menu was opened for.
    property var menuDevice: null
    // The header of the devices asks for the panel with every device and
    // every location.
    signal devicesPanelRequested()

    Rectangle {
        anchors.left: I18n.rtl ? parent.left : parent.right
        width: 1
        height: parent.height
        color: Theme.borderSoft
    }

    // The kind of icon that a mounted device uses. A mount that tells no
    // kind keeps the plain disk.
    function deviceIconName(mount) {
        switch (mount.kind) {
        case "network":
        case "usb":
        case "nvme":
        case "ssd":
        case "hdd":
        case "sata":
            return mount.kind;
        }
        return "disk";
    }

    // The icon of a mounted device, every kind of drive has one of its
    // own.
    function iconForDevice(mount) {
        return Icons.type(side.deviceIconName(mount));
    }

    // The drives of batik are drawn lying down and stand upright when they
    // are turned. The drives of a theme of the system are drawn upright
    // already, and the globe of a network place is never turned.
    function deviceIconRotated(mount) {
        if (mount.kind === "network")
            return false;
        return !Icons.usesSystemType(side.deviceIconName(mount));
    }

    // The devices that stand in the sidebar: the ones that are mounted and
    // the ones that are not. A device that is not mounted can be mounted, a
    // mounted one can be unmounted and taken out.
    readonly property var deviceList: {
        var list = [];
        for (var i = 0; i < Fs.userMounts.length; i++) {
            var mount = Fs.userMounts[i];
            list.push({
                "label": mount.label,
                "path": mount.path,
                "device": mount.device,
                "disk": side.diskOf(mount.device),
                "mounted": true,
                "total": mount.total,
                "free": mount.free,
                "size": mount.total,
                "kind": mount.kind
            });
        }
        for (var j = 0; j < Fs.devices.length; j++) {
            var device = Fs.devices[j];
            if (device.mounted)
                continue;
            list.push({
                "label": device.label && device.label.length > 0
                    ? device.label : device.device,
                "path": "",
                "device": device.device,
                "disk": device.disk,
                "mounted": false,
                "total": 0,
                "free": 0,
                "size": device.size,
                "kind": device.kind,
                "removable": device.removable
            });
        }
        return list;
    }

    // The drive a device belongs to. The list of the devices knows it, the
    // mounts of the system do not tell it.
    function diskOf(device) {
        for (var i = 0; i < Fs.devices.length; i++) {
            if (Fs.devices[i].device === device)
                return Fs.devices[i].disk;
        }
        return device;
    }

    // Can the device be taken out of the machine? The drives of the system
    // cannot, the ones that are plugged in can.
    function canEject(device) {
        // The root mount is never taken out: the system lives on it.
        if (device.path === "/")
            return false;
        if (device.kind === "usb" || device.removable === true)
            return true;
        // A mounted place comes from the list of mounts, which does not
        // carry the removable flag: ask the list of devices for it.
        for (var i = 0; i < Fs.devices.length; i++) {
            if (Fs.devices[i].device === device.device)
                return Fs.devices[i].removable === true;
        }
        return false;
    }

    // The menu of a device: it can be mounted, unmounted or taken out.
    function openDeviceMenu(device, point) {
        if (!menuHost)
            return;
        menuDevice = device;
        var items = [];
        // The root mount cannot be unmounted; the system lives on it.
        if (device.mounted && device.path !== "/")
            items.push({ "id": "deviceunmount", "label": I18n.t("device.unmount"), "icon": "unmount" });
        else
            items.push({ "id": "devicemount", "label": I18n.t("device.mount"), "icon": "mount" });
        if (side.canEject(device))
            items.push({ "id": "deviceeject", "label": I18n.t("device.eject"), "icon": "eject" });
        menuHost.openContextMenu(items, point);
    }

    // The device of the menu is mounted, unmounted or taken out.
    function deviceMount() {
        if (!menuDevice)
            return;
        Fs.mountDevice(menuDevice.device);
    }

    function deviceUnmount() {
        if (!menuDevice)
            return;
        Fs.unmountDevice(menuDevice.device);
    }

    function deviceEject() {
        if (!menuDevice)
            return;
        Fs.ejectDevice(menuDevice.disk);
    }

    function iconForPlace(place) {
        switch (place.icon) {
        case "home":
            return Icons.file("home");
        case "desktop":
            return Icons.file("monitor");
        case "document":
            return Icons.type("document");
        case "download":
            return Icons.file("download");
        case "audio":
            return Icons.type("audio");
        case "image":
            return Icons.type("image");
        case "video":
            return Icons.type("video");
        case "trash":
            return Icons.file("trash");
        }
        return Icons.type("folder");
    }

    Flickable {
        anchors.fill: parent
        anchors.margins: Theme.spacing
        contentHeight: content.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: content
            width: parent.width
            spacing: Config.sidebarSpacing

            Text {
                text: I18n.t("sidebar.places")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                font.letterSpacing: 0.8
                anchors.left: I18n.rtl ? undefined : parent.left
                anchors.leftMargin: I18n.rtl ? 0 : 8
                anchors.right: I18n.rtl ? parent.right : undefined
                anchors.rightMargin: I18n.rtl ? 8 : 0
                bottomPadding: 4
            }

            Repeater {
                model: Fs.places

                delegate: Rectangle {
                    required property var modelData
                    width: content.width
                    height: Math.max(30, Theme.rowHeight)
                    radius: Theme.radiusSmall
                    color: rowMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    readonly property bool current: modelData.path === Fs.path

                    Rectangle {
                        visible: parent.current
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.margins: 2
                        width: 3
                        radius: 1.5
                        color: Theme.accent
                    }

                    Icon {
                        id: placeIcon
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.iconSize * 0.8
                        height: width
                        iconSize: width
                        source: side.iconForPlace(modelData)
                    }

                    Text {
                        anchors.left: I18n.rtl ? parent.left : placeIcon.right
                        anchors.leftMargin: I18n.rtl ? 8 : 10
                        anchors.right: I18n.rtl ? placeIcon.left : parent.right
                        anchors.rightMargin: I18n.rtl ? 10 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: parent.current ? Theme.text : Theme.textDim
                        font.pixelSize: Theme.fontSize
                        font.bold: parent.current
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.alignment
                    }

                    MouseArea {
                        id: rowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Fs.navigate(modelData.path)
                    }
                }
            }

            // Filters ---------------------------------------------------------
            Rectangle {
                width: content.width
                height: 1
                color: Theme.borderSoft
            }

            Item {
                id: filterHeader
                width: content.width
                height: 20

                Text {
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.leftMargin: I18n.rtl ? 0 : 8
                    anchors.right: I18n.rtl ? parent.right : undefined
                    anchors.rightMargin: I18n.rtl ? 8 : 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t("sidebar.fileTypes")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                }

                AppButton {
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.leftMargin: I18n.rtl ? 2 : 0
                    anchors.rightMargin: I18n.rtl ? 0 : 2
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "pencil"
                    buttonSize: 22
                    onClicked: window.showCategoryEditor()
                }
            }

            Repeater {
                model: [{ "id": "all", "label": I18n.t("sidebar.allFiles"), "icon": "list" }].concat(Config.categories)

                delegate: Rectangle {
                    required property var modelData
                    width: content.width
                    height: Math.max(28, Theme.rowHeight - 2)
                    radius: Theme.radiusSmall
                    color: filterMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    // Every file is shown when no file type is on.
                    readonly property bool current: modelData.id === "all"
                        ? Config.filters.length === 0
                        : Config.filterActive(modelData.id)

                    Icon {
                        id: filterIcon
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.iconSize * 0.75
                        height: width
                        iconSize: width
                        source: modelData.id === "all" ? Icons.file(modelData.icon) : Icons.type(modelData.icon)
                        opacity: parent.current ? 1 : 0.75
                    }

                    Text {
                        anchors.left: I18n.rtl ? parent.left : filterIcon.right
                        anchors.leftMargin: I18n.rtl ? (filterMark.visible ? 24 : 8) : 10
                        anchors.right: I18n.rtl ? filterIcon.left : parent.right
                        anchors.rightMargin: I18n.rtl ? 10 : (filterMark.visible ? 24 : 8)
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.id === "all" ? modelData.label : Config.categoryLabel(modelData)
                        color: Theme.text
                        font.pixelSize: Theme.fontSize
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.alignment
                    }

                    // The mark of a file type that is on.
                    Text {
                        id: filterMark
                        anchors.left: I18n.rtl ? parent.left : undefined
                        anchors.right: I18n.rtl ? undefined : parent.right
                        anchors.leftMargin: I18n.rtl ? 8 : 0
                        anchors.rightMargin: I18n.rtl ? 0 : 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 14
                        horizontalAlignment: Text.AlignHCenter
                        text: "✓"
                        color: Theme.accent
                        font.pixelSize: Theme.fontSize
                        visible: parent.current

                        transform: Scale {
                            xScale: I18n.rtl ? -1 : 1
                            origin.x: filterMark.width / 2
                        }
                    }

                    MouseArea {
                        id: filterMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (modelData.id === "all")
                                Config.clearFilters();
                            else
                                Config.toggleFilter(modelData.id);
                            Fs.applyFilter();
                        }
                    }
                }
            }

            // Periods ----------------------------------------------------------
            Rectangle {
                width: content.width
                height: 1
                color: Theme.borderSoft
            }

            Item {
                id: periodHeader
                width: content.width
                height: 20

                Text {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: I18n.rtl ? 32 : 8
                    anchors.rightMargin: I18n.rtl ? 8 : 32
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t("sidebar.periods")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    horizontalAlignment: I18n.alignment
                }

                AppButton {
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.leftMargin: I18n.rtl ? 2 : 0
                    anchors.rightMargin: I18n.rtl ? 0 : 2
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "pencil"
                    buttonSize: 22
                    onClicked: window.showPeriodsPanel()
                }
            }

            Repeater {
                model: Config.dateScopesForView()

                delegate: Item {
                    id: scopeGroup
                    required property int index
                    required property string modelData
                    width: content.width
                    readonly property var periods: Config.dateFiltersFor(modelData)
                    height: 20 + periods.length * 42

                    Text {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        anchors.top: parent.top
                        height: 20
                        text: Config.dateScopeLabel(scopeGroup.modelData)
                        color: Theme.textFaint
                        font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                        font.letterSpacing: 0.8
                        horizontalAlignment: I18n.alignment
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    }

                    Repeater {
                        model: parent.periods

                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            readonly property string scope: scopeGroup.modelData
                            readonly property bool current: Config.activeDateFilterFor(scope) === modelData.id
                            x: 0
                            y: 20 + index * 42
                            width: content.width
                            height: 42
                            radius: Theme.radiusSmall
                            color: periodMouse.containsMouse ? Theme.surfaceHover : "transparent"

                            Icon {
                                id: periodIcon
                                anchors.left: I18n.rtl ? undefined : parent.left
                                anchors.right: I18n.rtl ? parent.right : undefined
                                anchors.leftMargin: I18n.rtl ? 0 : 8
                                anchors.rightMargin: I18n.rtl ? 8 : 0
                                anchors.top: parent.top
                                anchors.topMargin: 9
                                width: Theme.iconSize * 0.7
                                height: width
                                iconSize: width
                                source: Icons.file("clock")
                                opacity: parent.current ? 1 : 0.75
                            }

                            Text {
                                anchors.left: I18n.rtl ? parent.left : periodIcon.right
                                anchors.leftMargin: I18n.rtl ? (side.periodEditMode ? 54 : 8) : 10
                                anchors.right: I18n.rtl ? periodIcon.left : parent.right
                                anchors.rightMargin: I18n.rtl ? 10 : (side.periodEditMode ? 54 : 8)
                                anchors.top: parent.top
                                anchors.topMargin: 4
                                text: modelData.name
                                color: parent.current ? Theme.accent : Theme.textDim
                                font.pixelSize: Theme.fontSize
                                font.bold: parent.current
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }

                            Text {
                                anchors.left: I18n.rtl ? parent.left : periodIcon.right
                                anchors.leftMargin: I18n.rtl ? (side.periodEditMode ? 54 : 8) : 10
                                anchors.right: I18n.rtl ? periodIcon.left : parent.right
                                anchors.rightMargin: I18n.rtl ? 10 : (side.periodEditMode ? 54 : 8)
                                anchors.top: parent.top
                                anchors.topMargin: 21
                                text: Config.periodSummary(modelData)
                                color: Theme.textFaint
                                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }

                            MouseArea {
                                id: periodMouse
                                anchors.fill: parent
                                visible: !side.periodEditMode
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    Config.setActiveDateFilter(parent.scope,
                                        parent.current ? "" : modelData.id);
                                    Fs.applyFilter();
                                }
                            }

                            AppButton {
                                anchors.left: I18n.rtl ? deletePeriodButton.right : undefined
                                anchors.right: I18n.rtl ? undefined : deletePeriodButton.left
                                anchors.leftMargin: I18n.rtl ? 2 : 0
                                anchors.rightMargin: I18n.rtl ? 0 : 2
                                anchors.verticalCenter: parent.verticalCenter
                                visible: side.periodEditMode
                                icon: "pencil"
                                buttonSize: 22
                                z: 2
                                onClicked: window.editPeriod(parent.scope, modelData.id)
                            }

                            AppButton {
                                id: deletePeriodButton
                                anchors.left: I18n.rtl ? parent.left : undefined
                                anchors.right: I18n.rtl ? undefined : parent.right
                                anchors.leftMargin: I18n.rtl ? 2 : 0
                                anchors.rightMargin: I18n.rtl ? 0 : 2
                                anchors.verticalCenter: parent.verticalCenter
                                visible: side.periodEditMode
                                icon: "trash"
                                buttonSize: 22
                                z: 2
                                onClicked: {
                                    Config.removeDateFilter(parent.scope, modelData.id);
                                    Fs.applyFilter();
                                }
                            }
                        }
                    }
                }
            }

            // Devices ---------------------------------------------------------
            Rectangle {
                width: content.width
                height: 1
                color: Theme.borderSoft
                visible: Config.showDevices && side.deviceList.length > 0
            }

            Item {
                width: content.width
                height: 26
                visible: Config.showDevices && side.deviceList.length > 0

                Text {
                    anchors.left: I18n.rtl ? expandDevicesButton.right : parent.left
                    anchors.right: I18n.rtl ? parent.right : expandDevicesButton.left
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: I18n.rtl ? 4 : 8
                    anchors.rightMargin: I18n.rtl ? 8 : 4
                    text: I18n.t("sidebar.devices")
                    color: Theme.textFaint
                    font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                    font.letterSpacing: 0.8
                    horizontalAlignment: I18n.alignment
                    elide: Text.ElideRight
                }

                AppButton {
                    id: expandDevicesButton
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    buttonSize: 24
                    icon: "fullscreen"
                    tooltip: I18n.t("devicesPanel.openPanel")
                    onClicked: side.devicesPanelRequested()
                }
            }

            Repeater {
                model: side.deviceList

                delegate: Rectangle {
                    required property var modelData
                    width: content.width
                    height: 56
                    radius: Theme.radiusSmall
                    color: deviceMouse.containsMouse ? Theme.surfaceHover : "transparent"

                    Icon {
                        id: deviceIcon
                        anchors.left: I18n.rtl ? undefined : parent.left
                        anchors.right: I18n.rtl ? parent.right : undefined
                        anchors.leftMargin: I18n.rtl ? 0 : 8
                        anchors.rightMargin: I18n.rtl ? 8 : 0
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.iconSize * 0.75
                        height: width
                        iconSize: width
                        rotation: side.deviceIconRotated(modelData) ? 90 : 0
                        source: side.iconForDevice(modelData)
                    }

                    Item {
                        anchors.left: I18n.rtl ? parent.left : deviceIcon.right
                        anchors.right: I18n.rtl ? deviceIcon.left : parent.right
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.topMargin: Theme.spacing
                        anchors.bottomMargin: Theme.spacing / 3
                        anchors.leftMargin: Theme.spacing
                        anchors.rightMargin: Theme.spacing

                        Column {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            spacing: Config.sidebarSpacing

                            Text {
                                // A device without a name of its own is
                                // shown by the name of its file.
                                text: modelData.label && modelData.label.length > 0
                                    ? modelData.label
                                    : modelData.device
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSize
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }

                            // Usage bar ----------------------------------------
                            Rectangle {
                                visible: modelData.mounted
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 4
                                anchors.rightMargin: 4
                                height: 6
                                radius: 3
                                color: Theme.border

                                Rectangle {
                                    id: usageBar
                                    anchors.left: parent.left
                                    height: parent.height
                                    radius: 3
                                    width: modelData.total > 0
                                        ? Math.min(1, (modelData.total - modelData.free) / modelData.total) * parent.width
                                        : 0
                                    color: Theme.accent
                                }
                            }

                            Text {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                text: modelData.mounted
                                    ? Format.size(modelData.total - modelData.free) + " / " + Format.size(modelData.total)
                                    : I18n.t("device.notMounted") + " \u00b7 " + Format.size(modelData.size)
                                color: Theme.textFaint
                                font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: Text.AlignRight
                            }
                        }
                    }

                    MouseArea {
                        id: deviceMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // The right button opens the menu of the device at
                        // once, without a left click on it first.
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) {
                                side.openDeviceMenu(modelData,
                                    mapToItem(null, mouse.x, mouse.y));
                                return;
                            }
                            // A device that is not mounted is mounted first.
                            if (!modelData.mounted) {
                                Fs.mountDevice(modelData.device);
                                return;
                            }
                            Fs.navigate(modelData.path);
                        }
                    }
                }
            }
        }
    }
}
