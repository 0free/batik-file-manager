import QtQuick
import QtQuick.Layouts
import "../lib"

// Disk manager: shows every physical disk and its partitions, and lets the
// user create a GPT table, add or delete partitions and format filesystems.
// Destructive work is confirmed first and the system disk is protected.
Item {
    id: manager

    property bool open: false
    readonly property bool active: open

    property string selectedPath: ""

    // The question that stands over the disk list: "", "gpt", "add",
    // "format" or "delete".
    property string actionMode: ""
    property string actionDisk: ""
    property string actionTarget: ""
    property bool actionTargetIsDisk: false
    property string actionTargetLabel: ""
    property string actionSize: ""
    property string actionFs: "ext4"
    property string actionLabel: ""
    property string actionSectorSize: ""
    property string actionBlockSize: ""

    visible: opacity > 0
    opacity: open ? 1 : 0
    Behavior on opacity {
        NumberAnimation {
            duration: 130
        }
    }

    readonly property var selectedDisk: {
        var list = Disks.items || [];
        for (var i = 0; i < list.length; i++) {
            if (String(list[i].path) === selectedPath)
                return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    readonly property string errorMessage: Disks.errorText.length > 0
        ? Disks.errorText : Disks.loadError

    readonly property string actionTitle: {
        switch (actionMode) {
        case "gpt":
            return "Initialize GPT partition table";
        case "add":
            return "Add partition";
        case "format":
            return actionTargetIsDisk ? "Format disk" : "Format partition";
        case "delete":
            return "Delete partition";
        }
        return "";
    }

    readonly property string actionMessage: {
        switch (actionMode) {
        case "gpt":
            return "All existing partitions and data on " + actionDisk
                + " will be erased and a new GPT partition table will be written.";
        case "add":
            return "Create a new partition on " + actionDisk
                + ". Leave the size empty to use the rest of the disk. "
                + "Size examples: 512M, 4G, 25%.";
        case "format":
            return "All data on " + actionTarget
                + " will be erased. A new " + Disks.formatLabel(actionFs)
                + " filesystem will be created.";
        case "delete":
            return "The partition " + actionTarget
                + " will be deleted. All data on it will be lost.";
        }
        return "";
    }

    readonly property string actionConfirmLabel: {
        switch (actionMode) {
        case "gpt":
            return "Initialize GPT";
        case "add":
            return "Add partition";
        case "format":
            return "Format";
        case "delete":
            return "Delete partition";
        }
        return "Continue";
    }

    function sizeLabel(bytes) {
        if (bytes >= 1024 * 1024)
            return String(bytes / (1024 * 1024)) + " MiB";
        if (bytes >= 1024)
            return String(bytes / 1024) + " KiB";
        return String(bytes) + " B";
    }

    function sizeMenu(values) {
        var items = [{ value: "", label: values.length > 0 ? "Automatic" : "Not supported" }];
        for (var i = 0; i < values.length; i++)
            items.push({ value: String(values[i]), label: sizeLabel(values[i]) });
        return items;
    }

    function sectorSizeValues(fs) {
        switch (String(fs)) {
        case "btrfs":
            return [4096, 8192, 16384, 32768, 65536];
        case "xfs":
        case "f2fs":
        case "ntfs":
        case "exfat":
        case "vfat":
            return [512, 1024, 2048, 4096];
        case "zfs":
            return [512, 1024, 2048, 4096, 8192, 16384, 32768, 65536];
        default:
            return [];
        }
    }

    function blockSizeValues(fs, sector) {
        var sizes;
        switch (String(fs)) {
        case "ext4":
            sizes = [1024, 2048, 4096, 8192, 16384, 32768, 65536];
            break;
        case "btrfs":
        case "xfs":
            sizes = [4096, 8192, 16384, 32768, 65536];
            break;
        case "f2fs":
            sizes = [4096];
            break;
        case "ntfs":
        case "exfat":
            sizes = [512, 1024, 2048, 4096, 8192, 16384, 32768, 65536,
                131072, 262144, 524288, 1048576];
            break;
        case "vfat":
            sizes = [512, 1024, 2048, 4096, 8192, 16384, 32768, 65536];
            break;
        case "udf":
        case "bcachefs":
            sizes = [512, 1024, 2048, 4096];
            break;
        default:
            return [];
        }
        if (String(fs) !== "vfat")
            return sizes;
        var s = parseInt(String(sector || "512"), 10);
        if (!(s >= 512))
            s = 512;
        var out = [];
        for (var i = 0; i < sizes.length; i++) {
            if (sizes[i] >= s && sizes[i] % s === 0 && sizes[i] / s <= 128)
                out.push(sizes[i]);
        }
        return out;
    }

    function menuHasSize(values, value) {
        if (String(value) === "")
            return true;
        for (var i = 0; i < values.length; i++) {
            if (String(values[i]) === String(value))
                return true;
        }
        return false;
    }

    readonly property var sectorSizeMenu: sizeMenu(sectorSizeValues(actionFs))
    readonly property var blockSizeMenu: sizeMenu(blockSizeValues(actionFs, actionSectorSize))

    readonly property string formatWarning: {
        if (actionMode !== "add" && actionMode !== "format")
            return "";
        if (actionMode === "add" && actionFs === "")
            return "";
        var info = Disks.formatInfo(actionFs);
        if (info && info.available !== true) {
            var tool = String(info.tool || actionFs);
            return tool + " is not installed. Install it to use "
                + String(info.label || actionFs) + ".";
        }
        return "";
    }

    readonly property bool canConfirm: !Disks.busy
        && (actionMode === "format"
            ? actionFs.length > 0 && formatWarning.length === 0
            : (actionMode === "add"
                ? (actionFs.length === 0 || formatWarning.length === 0)
                : actionMode.length > 0))

    component ActionButton: Rectangle {
        property string caption: ""
        property bool primary: false
        property bool destructive: false
        property bool enabled: true
        signal clicked()

        width: Math.max(88, buttonText.implicitWidth + 24)
        height: 32
        radius: Theme.radiusSmall
        color: !enabled ? Theme.surface
            : (buttonMouse.containsMouse
                ? (destructive ? Theme.danger : (primary ? Theme.accentSoft : Theme.surfaceHover))
                : (primary ? Theme.accent : Theme.surfaceAlt))
        border.width: 1
        border.color: destructive ? Theme.danger
            : (primary ? Theme.accent : Theme.border)
        opacity: enabled ? 1 : 0.5

        Text {
            id: buttonText
            anchors.centerIn: parent
            text: parent.caption
            color: !parent.enabled ? Theme.textFaint
                : (parent.primary ? Theme.accentText
                    : (parent.destructive ? Theme.danger : Theme.text))
            font.pixelSize: Theme.fontSizeSmall
            font.bold: parent.primary
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: parent.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                if (parent.enabled)
                    parent.clicked();
            }
        }
    }

    function defaultFilesystem() {
        var list = Disks.formats || [];
        for (var i = 0; i < list.length; i++) {
            if (list[i].available === true)
                return String(list[i].id);
        }
        return list.length > 0 ? String(list[0].id) : "ext4";
    }

    function existingFilesystem(fstype) {
        var low = String(fstype || "").toLowerCase();
        if (low === "zfs_member")
            low = "zfs";
        if (low.length > 0 && Disks.formatInfo(low))
            return low;
        return "";
    }

    function selectDisk(path) {
        selectedPath = String(path || "");
    }

    function show() {
        manager.actionMode = "";
        manager.actionLabel = "";
        manager.actionSize = "";
        manager.actionSectorSize = "";
        manager.actionBlockSize = "";
        Disks.clearMessages();
        if (!manager.selectedPath && Disks.items && Disks.items.length > 0)
            manager.selectedPath = String(Disks.items[0].path);
        Disks.load();
        open = true;
    }

    function close() {
        if (Disks.busy)
            return;
        open = false;
        actionMode = "";
    }

    function handleEscape() {
        if (!open)
            return false;
        if (Disks.busy)
            return true;
        if (actionMode.length > 0) {
            actionMode = "";
            return true;
        }
        close();
        return true;
    }

    function openGpt() {
        if (!selectedDisk || Disks.busy)
            return;
        Disks.errorText = "";
        actionMode = "gpt";
        actionDisk = String(selectedDisk.path);
        actionTarget = String(selectedDisk.path);
        actionTargetIsDisk = true;
        actionTargetLabel = "";
    }

    function openAdd() {
        if (!selectedDisk || Disks.busy)
            return;
        Disks.errorText = "";
        actionMode = "add";
        actionDisk = String(selectedDisk.path);
        actionTarget = String(selectedDisk.path);
        actionTargetIsDisk = true;
        actionTargetLabel = "";
        actionSize = "";
        actionFs = defaultFilesystem();
        actionLabel = "";
        actionSectorSize = "";
        actionBlockSize = "";
        Qt.callLater(function () {
            addSizeInput.setValue("");
            addLabelInput.setValue("");
            addSizeInput.focusInput();
        });
    }

    function openFormat(path, label, fstype, wholeDisk) {
        if (Disks.busy)
            return;
        Disks.errorText = "";
        actionMode = "format";
        actionTarget = String(path);
        actionDisk = wholeDisk && selectedDisk ? String(selectedDisk.path) : "";
        actionTargetIsDisk = wholeDisk === true;
        actionTargetLabel = String(label || "");
        var existing = existingFilesystem(fstype);
        actionFs = existing.length > 0 ? existing : defaultFilesystem();
        actionLabel = String(label || "");
        actionSize = "";
        Qt.callLater(function () {
            actionLabelInput.setValue(manager.actionLabel);
            actionLabelInput.focusInput();
        });
    }

    function openDelete(partition) {
        if (!partition || Disks.busy)
            return;
        Disks.errorText = "";
        actionMode = "delete";
        actionDisk = selectedDisk ? String(selectedDisk.path) : "";
        actionTarget = String(partition.path);
        actionTargetIsDisk = false;
        actionTargetLabel = String(partition.label || "");
    }

    function runAction() {
        if (!canConfirm)
            return;
        var done = function (ok) {
            if (ok) {
                manager.actionMode = "";
                manager.actionSize = "";
                manager.actionLabel = "";
                manager.actionSectorSize = "";
                manager.actionBlockSize = "";
            }
        };
        if (actionMode === "gpt")
            Disks.initGpt(actionDisk, done);
        else if (actionMode === "add")
            Disks.addPartition(actionDisk, actionSize, actionFs, actionLabel,
                done, actionSectorSize, actionBlockSize);
        else if (actionMode === "format")
            Disks.formatDevice(actionTarget, actionFs, actionLabel, done);
        else if (actionMode === "delete")
            Disks.deletePartition(actionTarget, done);
    }

    onActionFsChanged: {
        actionSectorSize = "";
        actionBlockSize = "";
    }

    onActionSectorSizeChanged: {
        if (!menuHasSize(blockSizeValues(actionFs, actionSectorSize), actionBlockSize))
            actionBlockSize = "";
    }

    onOpenChanged: {
        if (!open && actionMode.length > 0)
            actionMode = "";
    }

    Connections {
        target: Disks
        function onItemsChanged() {
            if (!Disks.items || Disks.items.length === 0) {
                manager.selectedPath = "";
                return;
            }
            for (var i = 0; i < Disks.items.length; i++) {
                if (String(Disks.items[i].path) === manager.selectedPath)
                    return;
            }
            manager.selectedPath = String(Disks.items[0].path);
        }
    }

    // Scrim ---------------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.45

        // A click beside the card must not close the disk manager; it is
        // closed with its close button or with Escape. The mouse area still
        // keeps the click from reaching the window underneath.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }
    }

    // Main card -----------------------------------------------------------
    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(980, Math.max(320, parent.width - 32))
        height: Math.min(680, Math.max(300, parent.height - 32))
        radius: Theme.radiusLarge
        color: Theme.bg
        border.width: 1
        border.color: Theme.border
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Text {
                    text: "Disk Manager"
                    color: Theme.text
                    font.pixelSize: Theme.fontSizeLarge
                    font.bold: true
                    Layout.fillWidth: true
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                }

                Text {
                    visible: Disks.loading || Disks.busy
                    text: Disks.busy ? "Working..." : "Loading..."
                    color: Theme.textFaint
                    font.pixelSize: Theme.fontSizeSmall
                }

                AppButton {
                    buttonSize: 30
                    icon: "refresh"
                    enabled: !Disks.busy
                    tooltip: "Refresh disks"
                    onClicked: Disks.load()
                }

                AppButton {
                    buttonSize: 30
                    icon: "close"
                    closeButton: true
                    enabled: !Disks.busy
                    tooltip: I18n.t("common.close")
                    onClicked: manager.close()
                }
            }

            Text {
                Layout.fillWidth: true
                visible: manager.errorMessage.length > 0
                text: manager.errorMessage
                color: Theme.danger
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
            }

            Text {
                Layout.fillWidth: true
                visible: Disks.noticeText.length > 0 && manager.errorMessage.length === 0
                text: Disks.noticeText
                color: Theme.success
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                // Disks --------------------------------------------------
                Rectangle {
                    Layout.preferredWidth: Math.min(270, Math.max(190, card.width * 0.3))
                    Layout.fillHeight: true
                    color: Theme.surface
                    radius: Theme.radiusSmall
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6

                        Text {
                            text: "Disks (" + (Disks.items ? Disks.items.length : 0) + ")"
                            color: Theme.textFaint
                            font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                            font.letterSpacing: 0.8
                            Layout.fillWidth: true
                        }

                        ListView {
                            id: diskList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 4
                            model: Disks.items || []
                            boundsBehavior: Flickable.StopAtBounds

                            delegate: Rectangle {
                                required property var modelData
                                width: diskList.width
                                height: 74
                                radius: Theme.radiusSmall
                                color: manager.selectedDisk
                                        && String(manager.selectedDisk.path) === String(modelData.path)
                                    ? Theme.selection
                                    : (diskMouse.containsMouse ? Theme.surfaceHover : "transparent")
                                border.width: 1
                                border.color: manager.selectedDisk
                                        && String(manager.selectedDisk.path) === String(modelData.path)
                                    ? Theme.accent : "transparent"

                                MouseArea {
                                    id: diskMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: manager.selectDisk(modelData.path)
                                }

                                Column {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        text: modelData.model && String(modelData.model).length > 0
                                            ? String(modelData.model) : String(modelData.path)
                                        color: manager.selectedDisk
                                                && String(manager.selectedDisk.path) === String(modelData.path)
                                            ? Theme.selectionText : Theme.text
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.bold: true
                                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                    }

                                    Text {
                                        width: parent.width
                                        text: String(modelData.path) + "  " + Format.size(modelData.size)
                                        color: manager.selectedDisk
                                                && String(manager.selectedDisk.path) === String(modelData.path)
                                            ? Theme.selectionText : Theme.textDim
                                        font.pixelSize: Theme.fontSizeSmall
                                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                    }

                                    Text {
                                        width: parent.width
                                        text: [String(modelData.interface || ""),
                                            String(modelData.kind || "")].filter(function (s) {
                                                return s.length > 0;
                                        }).join(" · ")
                                        color: Theme.textFaint
                                        font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                    }

                                    Text {
                                        visible: modelData.system === true || modelData.inUse === true
                                        width: parent.width
                                        text: modelData.system === true ? "System disk"
                                            : (modelData.inUse === true ? "In use" : "")
                                        color: modelData.system === true
                                            ? Theme.danger : Theme.warning
                                        font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: !Disks.loading && (!Disks.items || Disks.items.length === 0)
                            text: "No disks were found."
                            color: Theme.textFaint
                            font.pixelSize: Theme.fontSizeSmall
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // Selected disk and its partitions -----------------------
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: Theme.surface
                    radius: Theme.radiusSmall
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: manager.selectedDisk
                                ? (String(manager.selectedDisk.model || "").length > 0
                                    ? String(manager.selectedDisk.model)
                                    : String(manager.selectedDisk.path))
                                : "No disk selected"
                            color: Theme.text
                            font.pixelSize: Theme.fontSize + 1
                            font.bold: true
                            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: !!manager.selectedDisk
                            text: manager.selectedDisk
                                ? String(manager.selectedDisk.path) + "  ·  "
                                    + Format.size(manager.selectedDisk.size) + "  ·  "
                                    + String(manager.selectedDisk.interface || "")
                                    + (String(manager.selectedDisk.kind || "").length > 0
                                        ? "  ·  " + String(manager.selectedDisk.kind) : "")
                                    + "  ·  "
                                    + (String(manager.selectedDisk.pttype || "").length > 0
                                        ? String(manager.selectedDisk.pttype).toUpperCase()
                                        : "no partition table")
                                : ""
                            color: Theme.textDim
                            font.pixelSize: Theme.fontSizeSmall
                            wrapMode: Text.Wrap
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: !!manager.selectedDisk && manager.selectedDisk.system === true
                            implicitHeight: systemNotice.implicitHeight + 14
                            color: Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.12)
                            radius: Theme.radiusSmall
                            border.width: 1
                            border.color: Theme.danger

                            Text {
                                id: systemNotice
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 8
                                text: "System disk: changing its partition table or formatting it is blocked."
                                color: Theme.danger
                                font.pixelSize: Theme.fontSizeSmall
                                wrapMode: Text.Wrap
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: !!manager.selectedDisk
                                && manager.selectedDisk.system !== true
                                && manager.selectedDisk.inUse === true
                            implicitHeight: useNotice.implicitHeight + 14
                            color: Qt.rgba(Theme.warning.r, Theme.warning.g, Theme.warning.b, 0.12)
                            radius: Theme.radiusSmall
                            border.width: 1
                            border.color: Theme.warning

                            Text {
                                id: useNotice
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 8
                                text: "This disk has mounted or swap partitions. Unmount them before changing the partition table or deleting partitions."
                                color: Theme.warning
                                font.pixelSize: Theme.fontSizeSmall
                                wrapMode: Text.Wrap
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            visible: !!manager.selectedDisk
                                && manager.selectedDisk.system !== true
                                && manager.selectedDisk.inUse !== true
                                && String(manager.selectedDisk.pttype || "") !== "gpt"
                            implicitHeight: gptNotice.implicitHeight + 14
                            color: Theme.surfaceAlt
                            radius: Theme.radiusSmall
                            border.width: 1
                            border.color: Theme.border

                            Text {
                                id: gptNotice
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.margins: 8
                                text: "No GPT partition table. Initialize GPT before adding partitions."
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSizeSmall
                                wrapMode: Text.Wrap
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                text: "Partitions"
                                color: Theme.textFaint
                                font.pixelSize: Math.max(9, Theme.fontSizeSmall - 1)
                                font.letterSpacing: 0.8
                                Layout.fillWidth: true
                            }

                            ActionButton {
                                caption: "Initialize GPT"
                                enabled: !!manager.selectedDisk && !Disks.busy
                                    && manager.selectedDisk.system !== true
                                    && manager.selectedDisk.inUse !== true
                                onClicked: manager.openGpt()
                            }

                            ActionButton {
                                caption: "Add partition"
                                enabled: !!manager.selectedDisk && !Disks.busy
                                    && manager.selectedDisk.system !== true
                                    && manager.selectedDisk.inUse !== true
                                    && String(manager.selectedDisk.pttype || "") === "gpt"
                                onClicked: manager.openAdd()
                            }

                            ActionButton {
                                caption: "Format disk"
                                enabled: !!manager.selectedDisk && !Disks.busy
                                    && manager.selectedDisk.system !== true
                                    && manager.selectedDisk.inUse !== true
                                    && (!manager.selectedDisk.partitions
                                        || manager.selectedDisk.partitions.length === 0)
                                onClicked: manager.openFormat(
                                    manager.selectedDisk.path,
                                    manager.selectedDisk.label,
                                    manager.selectedDisk.fstype,
                                    true)
                            }
                        }

                        ListView {
                            id: partitionList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 4
                            boundsBehavior: Flickable.StopAtBounds
                            model: manager.selectedDisk
                                ? (manager.selectedDisk.partitions || []) : []

                            delegate: Rectangle {
                                required property var modelData
                                width: partitionList.width
                                height: 64
                                color: Theme.surfaceAlt
                                radius: Theme.radiusSmall
                                border.width: 1
                                border.color: Theme.border

                                Column {
                                    anchors.left: parent.left
                                    anchors.right: partitionButtons.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 8
                                    spacing: 2

                                    Text {
                                        width: parent.width
                                        text: "Partition " + String(modelData.number)
                                            + "  ·  " + String(modelData.path)
                                            + "  ·  " + Format.size(modelData.size)
                                        color: Theme.text
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.bold: true
                                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                    }

                                    Text {
                                        width: parent.width
                                        text: {
                                            var parts = [];
                                            parts.push(modelData.fstype
                                                && String(modelData.fstype).length > 0
                                                ? String(modelData.fstype) : "Unformatted");
                                            if (modelData.label && String(modelData.label).length > 0)
                                                parts.push(String(modelData.label));
                                            if (modelData.mountpoint && String(modelData.mountpoint).length > 0)
                                                parts.push("mounted at " + String(modelData.mountpoint));
                                            else if (modelData.swap === true)
                                                parts.push("swap");
                                            else if (modelData.inUse === true)
                                                parts.push("in use");
                                            return parts.join(" · ");
                                        }
                                        color: Theme.textDim
                                        font.pixelSize: Theme.fontSizeSmall
                                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                    }

                                    Text {
                                        visible: modelData.system === true
                                        text: "System partition"
                                        color: Theme.danger
                                        font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                                    }
                                }

                                Row {
                                    id: partitionButtons
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 2
                                    LayoutMirroring.enabled: I18n.rtl

                                    AppButton {
                                        buttonSize: 28
                                        icon: "pencil"
                                        enabled: !Disks.busy
                                            && manager.selectedDisk
                                            && manager.selectedDisk.system !== true
                                            && modelData.system !== true
                                            && modelData.inUse !== true
                                            && modelData.swap !== true
                                        tooltip: "Format partition"
                                        onClicked: manager.openFormat(
                                            modelData.path,
                                            modelData.label,
                                            modelData.fstype,
                                            false)
                                    }

                                    AppButton {
                                        buttonSize: 28
                                        icon: "trash"
                                        enabled: !Disks.busy
                                            && manager.selectedDisk
                                            && manager.selectedDisk.system !== true
                                            && manager.selectedDisk.inUse !== true
                                            && modelData.system !== true
                                            && modelData.inUse !== true
                                            && modelData.swap !== true
                                        tooltip: "Delete partition"
                                        onClicked: manager.openDelete(modelData)
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: !manager.selectedDisk
                                || !manager.selectedDisk.partitions
                                || manager.selectedDisk.partitions.length === 0
                            text: "No partitions on this disk."
                            color: Theme.textFaint
                            font.pixelSize: Theme.fontSizeSmall
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }
                }
            }
        }
    }

    // Question over the disk list ----------------------------------------
    Rectangle {
        anchors.fill: parent
        z: 5
        visible: actionMode.length > 0
        color: "#000000"
        opacity: 0.55

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (!Disks.busy)
                    manager.actionMode = "";
            }
        }
    }

    Rectangle {
        id: actionCard
        anchors.centerIn: parent
        z: 10
        visible: actionMode.length > 0
        width: Math.min(520, Math.max(300, parent.width - 48))
        height: actionBody.implicitHeight + 36
        radius: Theme.radiusLarge
        color: Theme.bg
        border.width: 1
        border.color: Theme.border
        clip: true

        Column {
            id: actionBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 18
            spacing: 10

            Text {
                width: parent.width
                text: manager.actionTitle
                color: Theme.text
                font.pixelSize: Theme.fontSize + 1
                font.bold: true
                wrapMode: Text.Wrap
            }

            Text {
                width: parent.width
                visible: manager.actionMessage.length > 0
                text: manager.actionMessage
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
            }

            Column {
                width: parent.width
                spacing: 4
                visible: manager.actionMode === "add"

                Text {
                    text: "Size"
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                }

                AppInput {
                    id: addSizeInput
                    width: parent.width
                    height: 32
                    placeholder: "e.g. 512M, 4G, 25%, or empty for the rest"
                    onEdited: (value) => manager.actionSize = value
                    onAccepted: manager.runAction()
                }
            }

            Column {
                width: parent.width
                spacing: 4
                visible: manager.actionMode === "add" || manager.actionMode === "format"

                Text {
                    text: "Filesystem"
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                }

                Flow {
                    width: parent.width
                    spacing: 5

                    Rectangle {
                        visible: manager.actionMode === "add"
                        width: noneText.implicitWidth + 22
                        height: 28
                        radius: Theme.radiusSmall
                        color: manager.actionFs === ""
                            ? Theme.accent
                            : (noneMouse.containsMouse ? Theme.surfaceHover : Theme.surface)
                        border.width: 1
                        border.color: manager.actionFs === "" ? Theme.accent : Theme.border

                        Text {
                            id: noneText
                            anchors.centerIn: parent
                            text: "None"
                            color: manager.actionFs === "" ? Theme.accentText : Theme.text
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        MouseArea {
                            id: noneMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: manager.actionFs = ""
                        }
                    }

                    Repeater {
                        model: Disks.formats || []

                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool chosen: String(manager.actionFs)
                                === String(modelData.id)
                            width: choiceText.implicitWidth + 22
                            height: 28
                            radius: Theme.radiusSmall
                            color: chosen ? Theme.accent
                                : (choiceMouse.containsMouse ? Theme.surfaceHover : Theme.surface)
                            border.width: 1
                            border.color: chosen ? Theme.accent : Theme.border

                            Text {
                                id: choiceText
                                anchors.centerIn: parent
                                text: String(modelData.label)
                                    + (modelData.available === true ? "" : " (missing)")
                                color: parent.chosen ? Theme.accentText : Theme.text
                                font.pixelSize: Theme.fontSizeSmall
                            }

                            MouseArea {
                                id: choiceMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: manager.actionFs = String(parent.modelData.id)
                            }
                        }
                    }
                }

                Text {
                    width: parent.width
                    visible: manager.formatWarning.length > 0
                    text: manager.formatWarning
                    color: Theme.warning
                    font.pixelSize: Theme.fontSizeSmall
                    wrapMode: Text.Wrap
                }
            }

            Column {
                width: parent.width
                spacing: 4
                visible: manager.actionMode === "add" && manager.actionFs.length > 0

                RowLayout {
                    width: parent.width
                    spacing: 10

                    Column {
                        Layout.fillWidth: true
                        spacing: 4

                        Text {
                            text: "Sector/LBA size (optional)"
                            color: Theme.textDim
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        AppSelect {
                            id: addSectorSelect
                            width: parent.width
                            height: 32
                            model: manager.sectorSizeMenu
                            currentValue: manager.actionSectorSize
                            enabled: manager.sectorSizeValues(manager.actionFs).length > 0
                            onActivated: (value) => manager.actionSectorSize = value
                        }
                    }

                    Column {
                        Layout.fillWidth: true
                        spacing: 4

                        Text {
                            text: "Block size (optional)"
                            color: Theme.textDim
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        AppSelect {
                            id: addBlockSelect
                            width: parent.width
                            height: 32
                            model: manager.blockSizeMenu
                            currentValue: manager.actionBlockSize
                            enabled: manager.blockSizeValues(manager.actionFs,
                                manager.actionSectorSize).length > 0
                            onActivated: (value) => manager.actionBlockSize = value
                        }
                    }
                }

                Text {
                    width: parent.width
                    text: "Automatic uses the formatting tool's own defaults. The available choices depend on the chosen filesystem."
                    color: Theme.textFaint
                    font.pixelSize: Math.max(8, Theme.fontSizeSmall - 1)
                    wrapMode: Text.Wrap
                }
            }

            Column {
                width: parent.width
                spacing: 4
                visible: manager.actionMode === "add" || manager.actionMode === "format"

                Text {
                    text: "Label (optional)"
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                }

                AppInput {
                    id: actionLabelInput
                    width: parent.width
                    height: 32
                    placeholder: "Volume label"
                    onEdited: (value) => manager.actionLabel = value
                    onAccepted: manager.runAction()
                }
            }

            Text {
                width: parent.width
                visible: Disks.busy
                text: "Working..."
                color: Theme.warning
                font.pixelSize: Theme.fontSizeSmall
            }

            Text {
                width: parent.width
                visible: Disks.errorText.length > 0
                text: Disks.errorText
                color: Theme.danger
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
            }

            Row {
                spacing: 8
                LayoutMirroring.enabled: I18n.rtl

                ActionButton {
                    caption: I18n.t("common.cancel")
                    enabled: !Disks.busy
                    onClicked: manager.actionMode = ""
                }

                ActionButton {
                    caption: manager.actionConfirmLabel
                    primary: manager.actionMode !== "delete"
                    destructive: manager.actionMode === "delete"
                    enabled: manager.canConfirm
                    onClicked: manager.runAction()
                }
            }
        }
    }
}
