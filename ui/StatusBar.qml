import QtQuick
import QtQuick.Layouts
import "../lib"

Item {

    id: bar

    implicitHeight: Config.statusBarHeight

    Rectangle {
        anchors.fill: parent
        color: Theme.bgAlt
    }

    Rectangle {
        anchors.top: parent.top
        width: parent.width
        height: 1.0
        color: Theme.borderSoft
    }

    // -----------------------------------------------------------------------
    // Four boxes, laid out left to right. The first three size to their
    // content; the volume bar (box 4) takes the remaining width.
    // Boxes that are not visible take no space.
    // -----------------------------------------------------------------------

    RowLayout {
        id: rootRow
        anchors.fill: parent
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.spacing
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

        // Box 1: app icon and name ------------------------------------------
        Row {
            id: appIdentityBox
            Layout.alignment: Qt.AlignVCenter
            spacing: 6
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Icon {
                width: 16
                height: 16
                iconSize: 16
                anchors.verticalCenter: parent.verticalCenter
                source: Icons.type("folder")
            }

            Text {
                text: "batik"
                color: Theme.text
                font.pixelSize: Theme.fontSize
                font.bold: true
                font.letterSpacing: 0.4
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        // Box 2: files and folders details ----------------------------------
        Row {
            id: countBox
            Layout.alignment: Qt.AlignVCenter
            spacing: Theme.spacingSmall
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Text {
                id: countText
                Layout.preferredWidth: 140
                Layout.maximumWidth: 300
                text: I18n.t(Fs.shownCount === 1 ? "status.item" : "status.items", Fs.shownCount)
                    + (Fs.shownCount !== Fs.totalCount ? I18n.t("status.of", Fs.totalCount) : "")
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                id: selectedCountText
                visible: Fs.selectedCount > 0
                Layout.preferredWidth: 160
                Layout.maximumWidth: 320
                text: I18n.t("status.selected", Fs.selectedCount, Format.size(Fs.selectedSize))
                color: Theme.accent
                font.pixelSize: Config.statusBarFontSize
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                id: countsText
                visible: Fs.path.length > 0
                Layout.preferredWidth: 140
                Layout.maximumWidth: 300
                text: I18n.t("status.folderFileCounts", Fs.folderCount, Fs.fileCount)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        // Box 3: sizes -------------------------------------------------------
        Row {
            id: sizeBox
            Layout.alignment: Qt.AlignVCenter
            spacing: Theme.spacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Text {
                id: totalSizeText
                visible: Fs.path.length > 0
                Layout.preferredWidth: 120
                Layout.maximumWidth: 260
                text: I18n.t("status.totalSize", Format.size(Fs.totalSize))
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        // Box 4: volume bar and size -----------------------------------------
        RowLayout {
            id: diskBox
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            visible: Fs.diskSpace !== null && Fs.diskSpace.total > 0
            spacing: Theme.spacingSmall
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            readonly property real usedRatio: Fs.diskSpace && Fs.diskSpace.total > 0
                ? Math.min(1, Math.max(0, (Fs.diskSpace.total - Fs.diskSpace.free) / Fs.diskSpace.total))
                : 0
            readonly property real usedBytes: Fs.diskSpace && Fs.diskSpace.total > 0
                ? Math.max(0, Fs.diskSpace.total - Fs.diskSpace.free)
                : 0
            readonly property string sizeText: Format.size(diskBox.usedBytes)
            readonly property string totalText: Format.size(Fs.diskSpace ? Fs.diskSpace.total : 0)
            readonly property string percentText: Math.round(diskBox.usedRatio * 100) + "%"

            // Spacer pushes the volume bar and its size text to the right
            // edge for LTR layouts; mirrored automatically for RTL.
            Item {
                Layout.fillWidth: true
            }

            Rectangle {
                id: diskTrack
                Layout.preferredWidth: 100
                Layout.minimumWidth: 40
                Layout.maximumWidth: 240
                Layout.alignment: Qt.AlignVCenter
                height: 6
                radius: 3
                color: Theme.border

                Rectangle {
                    id: diskFill
                    width: parent.width * diskBox.usedRatio
                    height: parent.height
                    radius: 3
                    x: I18n.rtl ? parent.width - width : 0
                    color: diskBox.usedRatio >= 0.9 ? Theme.danger
                        : diskBox.usedRatio >= 0.75 ? Theme.warning
                        : Theme.accent
                }
            }

            Text {
                id: diskText
                Layout.preferredWidth: 200
                Layout.minimumWidth: 50
                Layout.alignment: Qt.AlignVCenter
                elide: Text.ElideRight
                text: diskBox.sizeText + " / " + diskBox.totalText
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                horizontalAlignment: Text.AlignRight
            }

            property bool tipVisible: false

            function showDiskTip() {
                diskBox.tipVisible = true;
                var host = diskTip.parent;
                if (!host)
                    return;
                var point = diskBox.mapToItem(host, 0, 0);
                diskTip.x = Math.max(4, Math.min(host.width - diskTip.width - 4,
                                                point.x + diskBox.width / 2 - diskTip.width / 2));
                diskTip.y = Math.max(4, point.y - diskTip.height - 5);
            }

            function hideDiskTip() {
                diskBox.tipVisible = false;
            }

            Rectangle {
                id: diskTip
                parent: diskBox.Window && diskBox.Window.contentItem ? diskBox.Window.contentItem : diskBox
                visible: diskBox.tipVisible
                z: 900
                width: diskTipText.implicitWidth + 16
                height: diskTipText.implicitHeight + 10
                radius: Theme.radiusSmall
                color: Theme.dark ? "#0b0e13" : "#2b313b"
                border.width: 1
                border.color: Theme.border

                Text {
                    id: diskTipText
                    anchors.centerIn: parent
                    text: I18n.t("status.diskSpace",
                        Format.size(Fs.diskSpace ? Math.max(0, Fs.diskSpace.total - Fs.diskSpace.free) : 0),
                        Format.size(Fs.diskSpace ? Fs.diskSpace.total : 0))
                    color: Theme.dark ? "#e7edf5" : "#f4f6fa"
                    font.pixelSize: Config.statusBarFontSize
                }
            }

            Timer {
                id: diskTipTimer
                interval: 550
                repeat: false
                onTriggered: diskBox.showDiskTip()
            }

            MouseArea {
                Layout.fillWidth: true
                Layout.fillHeight: true
                hoverEnabled: true
                onEntered: diskTipTimer.start()
                onExited: {
                    diskTipTimer.stop();
                    diskBox.hideDiskTip();
                }
            }
        }
    }

}

