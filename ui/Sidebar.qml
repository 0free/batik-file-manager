import QtQuick
import "../lib"

// Sidebar: standard places, mounted devices and quick filters.
Rectangle {
    id: side

    color: Theme.bgAlt
    property bool periodEditMode: false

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
                        width: parent.width - 16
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
                visible: Config.showDevices && Fs.userMounts.length > 0
            }

            Text {
                width: content.width
                visible: Config.showDevices && Fs.userMounts.length > 0
                text: I18n.t("sidebar.devices")
                color: Theme.textFaint
                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                font.letterSpacing: 0.8
                leftPadding: I18n.rtl ? 0 : 8
                rightPadding: I18n.rtl ? 8 : 0
                bottomPadding: 4
                horizontalAlignment: I18n.alignment
            }

            Repeater {
                model: Fs.userMounts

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
                                text: modelData.label
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSize
                                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                horizontalAlignment: I18n.alignment
                            }

                            // Usage bar ----------------------------------------
                            Rectangle {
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
                                text: Format.size(modelData.total - modelData.free) + " / " + Format.size(modelData.total)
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
                        onClicked: Fs.navigate(modelData.path)
                    }
                }
            }
        }
    }
}
