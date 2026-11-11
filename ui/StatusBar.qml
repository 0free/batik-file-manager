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

    RowLayout {

        id: rootRow
        anchors.fill: parent
        spacing: Config.statusBarSpacing
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

        Item {
            id: freeSpace1
            Layout.minimumWidth: 8
        }

        RowLayout {
            id: appIdentityBox
            Layout.fillWidth: true
            Layout.preferredWidth: 100
            Layout.minimumWidth: 100
            Layout.maximumWidth: 100
            Layout.alignment: Qt.AlignVCenter
            spacing: 0
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
            Icon {
                width: 18
                height: 18
                iconSize: 18
                Layout.alignment: Qt.AlignVCenter
                source: Icons.type("folder")
            }
            Text {
                text: "Batik"
                color: Theme.text
                font.pixelSize: Theme.fontSize
                font.bold: true
                font.letterSpacing: 0.4
                Layout.alignment: Qt.AlignVCenter
            }
        }

        Item {
            id: freeSpace2
            Layout.minimumWidth: 8
        }

        RowLayout {
            id: countTextBox
            Layout.fillWidth: true
            Text {
                text: "|"
                color: Theme.text
                font.pixelSize: Theme.fontSize
                font.bold: true
                font.letterSpacing: 0.4
                Layout.alignment: Qt.AlignVCenter
            }
            Text {
                id: countText
                text: I18n.t(Fs.shownCount === 1 ? "status.item" : "status.items", Fs.shownCount)
                    + (Fs.shownCount !== Fs.totalCount ? " " + I18n.t("status.of", Fs.totalCount) : "")
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                horizontalAlignment: I18n.alignment
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
            }
        }

        RowLayout {
            id: selectedCountTextBox
            visible: Fs.selectedCount > 0
            Layout.fillWidth: true
            Text {
                id: selectedCountText
                text: I18n.t("status.selected", Fs.selectedCount, Format.size(Fs.selectedSize))
                color: Theme.accent
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                horizontalAlignment: I18n.alignment
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
            }
        }

        Item {
            id: freeSpace3
            Layout.minimumWidth: 10
        }

        RowLayout {
            id: countsTextBox
            visible: Fs.path.length > 0
            Layout.fillWidth: true
            Text {
                id: countsText
                text: I18n.t("status.folderFileCounts", Fs.folderCount, Fs.fileCount)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                horizontalAlignment: I18n.alignment
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
            }
        }

        Item {
            id: freeSpace4
            Layout.fillWidth: true
            Layout.minimumWidth: 10
        }

        RowLayout {
            id: sizeBox
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: Config.statusBarSpacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight
            Text {
                id: totalSizeText
                visible: Fs.path.length > 0
                Layout.fillWidth: true
                Layout.preferredWidth: 140
                Layout.minimumWidth: 140
                Layout.maximumWidth: 300
                text: I18n.t("status.totalSize", Format.size(Fs.totalSize))
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                horizontalAlignment: Text.AlignRight
                Layout.alignment: Qt.AlignVCenter
            }
        }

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

            Item {
                Layout.fillWidth: true
            }

            Rectangle {
                id: diskTrack
                Layout.preferredWidth: 150
                Layout.minimumWidth: 100
                Layout.maximumWidth: 250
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
                Layout.fillWidth: true
                Layout.preferredWidth: 150
                Layout.minimumWidth: 140
                Layout.maximumWidth: 200
                Layout.alignment: Qt.AlignVCenter
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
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
                diskTip.x = Math.max(4, Math.min(host.width - diskTip.width - 4, point.x + diskBox.width / 2 - diskTip.width / 2));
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

            // HoverHandler does not take part in the RowLayout, so the tooltip
            // works over the whole disk area (bar, size text and empty space).
            HoverHandler {
                id: diskHover
                onHoveredChanged: {
                    if (hovered) {
                        diskTipTimer.start();
                    } else {
                        diskTipTimer.stop();
                        diskBox.hideDiskTip();
                    }
                }
            }

        }

    }

}

