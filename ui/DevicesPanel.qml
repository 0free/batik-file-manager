import QtQuick
import QtQuick.Controls
import "../lib"

// All devices and all locations in one panel: every mounted drive with
// its room, the removable ones that are not mounted yet, and the usual
// places. A mounted device (or a place) opens its folder; the drives
// that can be mounted, unmounted or taken out carry a button for it.
Rectangle {
    id: panel

    property bool open: false
    signal diskManagerRequested()
    width: Math.min(Config.settingsPanelWidth, parent ? parent.width : Config.settingsPanelWidth)
    height: parent ? parent.height : 0
    color: Theme.bgAlt
    z: 850
    visible: panel.open

    transform: Translate {
        x: panel.open ? 0 : (I18n.rtl ? -panel.width : panel.width)
        Behavior on x {
            NumberAnimation {
                duration: 180
                easing.type: Easing.OutCubic
            }
        }
    }

    Rectangle {
        anchors.left: I18n.rtl ? undefined : parent.left
        anchors.right: I18n.rtl ? parent.right : undefined
        width: 1
        height: parent.height
        color: Theme.border
    }

    PanelResizeHandle {}

    function show() {
        Fs.loadPlaces();
        open = true;
    }

    function close() {
        open = false;
    }

    // The kind of icon a device uses, as in the sidebar.
    function deviceIconName(device) {
        switch (device.kind) {
        case "network":
        case "usb":
        case "nvme":
        case "ssd":
        case "hdd":
        case "sata":
            return device.kind;
        }
        return "disk";
    }

    function deviceIconRotated(device) {
        if (device.kind === "network")
            return false;
        return !Icons.usesSystemType(panel.deviceIconName(device));
    }

    // The drive a device belongs to, for the eject action.
    function diskOf(device) {
        for (var i = 0; i < Fs.devices.length; i++) {
            if (Fs.devices[i].device === device)
                return Fs.devices[i].disk;
        }
        return device;
    }

    // Every device: the mounted ones (Fs.mounts holds them all, the
    // system ones too) and the removable ones that are not mounted.
    // The root mount leads, the not mounted ones close the list.
    readonly property var allDevices: {
        var list = [];
        var seen = {};
        function add(entry) {
            var key = String(entry.device || "") + " " + String(entry.path || "");
            if (seen[key])
                return;
            seen[key] = true;
            list.push(entry);
        }
        var mounts = Fs.mounts || [];
        // The root mount first, so that it stands at the top.
        for (var i = 0; i < mounts.length; i++) {
            if (String(mounts[i].path) === "/")
                add(panel.mountedEntry(mounts[i]));
        }
        for (i = 0; i < mounts.length; i++)
            add(panel.mountedEntry(mounts[i]));
        var devices = Fs.devices || [];
        for (i = 0; i < devices.length; i++) {
            if (devices[i].mounted)
                continue;
            add({
                "label": devices[i].label && devices[i].label.length > 0
                    ? devices[i].label : devices[i].device,
                "path": "",
                "device": devices[i].device,
                "disk": devices[i].disk,
                "mounted": false,
                "total": 0,
                "free": 0,
                "size": devices[i].size,
                "kind": devices[i].kind,
                "removable": devices[i].removable
            });
        }
        return list;
    }

    function mountedEntry(mount) {
        return {
            "label": mount.label,
            "path": mount.path,
            "device": mount.device,
            "disk": panel.diskOf(mount.device),
            "mounted": true,
            "total": mount.total,
            "free": mount.free,
            "size": mount.total,
            "kind": mount.kind,
            "removable": false
        };
    }

    // Can the device be taken out? The root mount never: the system
    // lives on it.
    function canEject(device) {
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

    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 46

        Text {
            anchors.left: I18n.rtl ? closeButton.right : parent.left
            anchors.leftMargin: I18n.rtl ? 8 : 14
            anchors.right: I18n.rtl ? parent.right : diskButton.left
            anchors.rightMargin: I18n.rtl ? 8 : 8
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.t("devicesPanel.title")
            color: Theme.text
            font.pixelSize: Theme.fontSize + 2
            font.bold: true
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
        }

        AppButton {
            id: diskButton
            anchors.right: I18n.rtl ? undefined : refreshButton.left
            anchors.left: I18n.rtl ? refreshButton.right : undefined
            anchors.rightMargin: I18n.rtl ? 0 : 2
            anchors.leftMargin: I18n.rtl ? 2 : 0
            anchors.verticalCenter: parent.verticalCenter
            buttonSize: 30
            icon: "drive"
            tooltip: "Disk Manager"
            onClicked: panel.diskManagerRequested()
        }

        AppButton {
            id: refreshButton
            anchors.right: I18n.rtl ? undefined : closeButton.left
            anchors.left: I18n.rtl ? closeButton.right : undefined
            anchors.rightMargin: I18n.rtl ? 0 : 2
            anchors.leftMargin: I18n.rtl ? 2 : 0
            anchors.verticalCenter: parent.verticalCenter
            buttonSize: 30
            icon: "refresh"
            tooltip: I18n.t("nav.refresh")
            onClicked: Fs.loadPlaces()
        }

        AppButton {
            id: closeButton
            anchors.left: I18n.rtl ? parent.left : undefined
            anchors.right: I18n.rtl ? undefined : parent.right
            anchors.leftMargin: I18n.rtl ? 8 : 0
            anchors.rightMargin: I18n.rtl ? 0 : 8
            anchors.verticalCenter: parent.verticalCenter
            buttonSize: 30
            icon: "close"
            closeButton: true
            tooltip: I18n.t("settings.close")
            onClicked: panel.close()
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }
    }

    // Escape closes the panel.
    Keys.onEscapePressed: panel.close()

    Flickable {
        id: scroll
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: body.implicitHeight + 28
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: Theme.spacing

            // Locations --------------------------------------------------
            Text {
                text: I18n.t("sidebar.places")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                font.letterSpacing: 0.8
            }

            Column {
                width: body.width
                spacing: 2

                Repeater {
                    model: Fs.places

                    delegate: Rectangle {
                        required property var modelData
                        width: body.width
                        height: Math.max(34, Theme.rowHeight)
                        radius: Theme.radiusSmall
                        color: placeMouse.containsMouse ? Theme.surfaceHover : "transparent"

                        Rectangle {
                            visible: Fs.path === modelData.path
                            anchors.left: I18n.rtl ? undefined : parent.left
                            anchors.right: I18n.rtl ? parent.right : undefined
                            anchors.verticalCenter: parent.verticalCenter
                            width: 3
                            height: parent.height * 0.6
                            radius: 1.5
                            color: Theme.accent
                        }

                        Icon {
                            anchors.left: I18n.rtl ? undefined : parent.left
                            anchors.right: I18n.rtl ? parent.right : undefined
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.iconSize * 0.75
                            height: width
                            iconSize: width
                            source: panel.iconForPlace(modelData)
                        }

                        Column {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: I18n.rtl ? Theme.spacing
                                : 10 + Theme.iconSize * 0.75 + 10
                            anchors.rightMargin: I18n.rtl
                                ? 10 + Theme.iconSize * 0.75 + 10 : Theme.spacing
                            spacing: 1

                            Text {
                                width: parent.width
                                text: modelData.label
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSize
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }

                            Text {
                                width: parent.width
                                text: modelData.path
                                color: Theme.textFaint
                                font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }
                        }

                        MouseArea {
                            id: placeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Fs.navigate(modelData.path);
                                panel.close();
                            }
                        }
                    }
                }
            }

            Rectangle {
                width: body.width
                height: 1
                color: Theme.borderSoft
            }

            // Devices ----------------------------------------------------
            Text {
                text: I18n.t("sidebar.devices")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                font.letterSpacing: 0.8
            }

            Column {
                width: body.width
                spacing: 2

                Repeater {
                    model: panel.allDevices

                    delegate: Rectangle {
                        required property var modelData
                        width: body.width
                        height: 68
                        radius: Theme.radiusSmall
                        color: deviceMouse.containsMouse ? Theme.surfaceHover : "transparent"

                        Icon {
                            id: deviceIcon
                            anchors.left: I18n.rtl ? undefined : parent.left
                            anchors.right: I18n.rtl ? parent.right : undefined
                            anchors.leftMargin: I18n.rtl ? 0 : 10
                            anchors.rightMargin: I18n.rtl ? 10 : 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.iconSize * 0.85
                            height: width
                            iconSize: width
                            rotation: panel.deviceIconRotated(modelData) ? 90 : 0
                            source: Icons.type(panel.deviceIconName(modelData))
                        }

                        Column {
                            anchors.left: I18n.rtl ? parent.left : deviceIcon.right
                            anchors.right: I18n.rtl ? deviceIcon.left : parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.topMargin: 8
                            anchors.bottomMargin: 8
                            anchors.leftMargin: Theme.spacing
                            anchors.rightMargin: Theme.spacing
                            spacing: 3

                            Text {
                                width: parent.width
                                text: modelData.label && modelData.label.length > 0
                                    ? modelData.label : modelData.device
                                color: Theme.text
                                font.pixelSize: Theme.fontSize
                                font.bold: true
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }

                            Text {
                                width: parent.width
                                text: modelData.mounted
                                    ? modelData.device + "  ·  " + modelData.path
                                    : modelData.device + "  ·  "
                                      + I18n.t("device.notMounted")
                                color: Theme.textFaint
                                font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideMiddle
                                horizontalAlignment: I18n.alignment
                            }

                            Rectangle {
                                visible: modelData.mounted && modelData.total > 0
                                width: parent.width
                                height: 6
                                radius: 3
                                color: Theme.border

                                Rectangle {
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
                                width: parent.width
                                text: modelData.mounted
                                    ? Format.size(modelData.total - modelData.free) + " / "
                                      + Format.size(modelData.total) + "  ·  "
                                      + I18n.t("devicesPanel.free", Format.size(modelData.free))
                                    : Format.size(modelData.size)
                                color: Theme.textFaint
                                font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }
                        }

                        Row {
                            // Above the row's own MouseArea below, so the
                            // buttons can be pressed.
                            z: 2
                            anchors.right: I18n.rtl ? undefined : parent.right
                            anchors.left: I18n.rtl ? parent.left : undefined
                            anchors.rightMargin: I18n.rtl ? 0 : 6
                            anchors.leftMargin: I18n.rtl ? 6 : 0
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            AppButton {
                                visible: !modelData.mounted
                                buttonSize: 28
                                icon: "mount"
                                tooltip: I18n.t("device.mount")
                                onClicked: Fs.mountDevice(modelData.device)
                            }

                            AppButton {
                                visible: modelData.mounted && modelData.path !== "/"
                                buttonSize: 28
                                icon: "unmount"
                                tooltip: I18n.t("device.unmount")
                                onClicked: Fs.unmountDevice(modelData.device)
                            }

                            AppButton {
                                visible: panel.canEject(modelData)
                                buttonSize: 28
                                icon: "eject"
                                tooltip: I18n.t("device.eject")
                                onClicked: Fs.ejectDevice(modelData.disk)
                            }
                        }

                        MouseArea {
                            id: deviceMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (modelData.mounted) {
                                    Fs.navigate(modelData.path);
                                    panel.close();
                                } else {
                                    Fs.mountDevice(modelData.device);
                                }
                            }
                        }
                    }
                }
            }
        }

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
        }
    }
}
