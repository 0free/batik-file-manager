import QtQuick
import QtQuick.Layouts
import "../lib"

Item {

    id: bar

    implicitHeight: Config.statusBarHeight
    // A text that is too long is cut off at the edge of the bar and does
    // not reach into the folder view.
    clip: true

    // The room between the texts of the bar. A small room is allowed, but
    // the texts must not touch each other.
    readonly property int gap: Math.max(8, Config.statusBarSpacing)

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

        // The name of the program and the counts of the folder stand
        // together at the beginning of the bar.
        RowLayout {
            id: leftGroup
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: true
            Layout.maximumWidth: implicitWidth
            Layout.minimumWidth: 0
            spacing: bar.gap

            RowLayout {
                id: appIdentityBox
                Layout.alignment: Qt.AlignVCenter
                spacing: 0
                Icon {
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

            // The thin line that stands between the name and the counts.
            Text {
                text: "|"
                color: Theme.textFaint
                font.pixelSize: Theme.fontSize
                Layout.alignment: Qt.AlignVCenter
            }

            // The counts stand next to each other, the room of the bar is
            // between them and the size of the disk.
            Text {
                id: countText
                text: I18n.t(Fs.shownCount === 1 ? "status.item" : "status.items", Fs.shownCount)
                    + (Fs.shownCount !== Fs.totalCount ? " " + I18n.t("status.of", Fs.totalCount) : "")
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(220, implicitWidth)
                Layout.minimumWidth: 40
            }

            Text {
                id: selectedCountText
                visible: Fs.selectedCount > 0
                text: I18n.t("status.selected", Fs.selectedCount)
                color: Theme.accent
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(180, implicitWidth)
                Layout.minimumWidth: 40
            }

            // What the selection holds: how many files, how many folders
            // and how big they are together. The folders are counted
            // through, so a folder that is picked out is counted with
            // what is in it.
            Text {
                id: selectionFilesText
                visible: Fs.selectionUsage !== null && Fs.selectionFiles > 0
                text: I18n.t(Fs.selectionFiles === 1 ? "status.file" : "status.files", Fs.selectionFiles)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(120, implicitWidth)
                Layout.minimumWidth: 40
            }

            Text {
                id: selectionFoldersText
                visible: Fs.selectionUsage !== null && Fs.selectionFolders > 0
                text: I18n.t(Fs.selectionFolders === 1 ? "status.folder" : "status.folders", Fs.selectionFolders)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(120, implicitWidth)
                Layout.minimumWidth: 40
            }

            Text {
                id: selectionSizeText
                visible: Fs.selectionUsage !== null && Fs.selectionSize > 0
                text: I18n.t("status.selectionSize", Format.size(Fs.selectionSize))
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(160, implicitWidth)
                Layout.minimumWidth: 40
            }

            Text {
                id: countsText
                // While something is picked out, the counts of the selection
                // stand in the place of the counts of the folder, so that
                // two numbers of files do not stand next to each other.
                visible: Fs.selectedCount === 0
                text: I18n.t("status.folderFileCounts", Fs.folderCount, Fs.fileCount)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(200, implicitWidth)
                Layout.minimumWidth: 40
            }

            // What the clipboard of the program holds. It is told here, so
            // that the keys that copied or cut the files are seen to have
            // done something. A file that is gone is forgotten, so the word
            // disappears when the clipboard holds nothing any more.
            Text {
                id: clipboardText
                visible: Fs.clipboard && Fs.clipboard.length > 0
                text: I18n.t(Fs.clipboardMode === "cut" ? "status.clipboardCut"
                                                       : "status.clipboardCopied",
                             Fs.clipboard.length)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize
                elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.maximumWidth: Math.min(160, implicitWidth)
                Layout.minimumWidth: 40
            }
        }

        // The empty room in the middle of the bar.
        Item {
            Layout.fillWidth: true
            Layout.minimumWidth: bar.gap
        }

        // The size of the folder and the space of the disk stand together at
        // the end of the bar.
        RowLayout {
            id: rightGroup
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 0
            spacing: bar.gap

            RowLayout {
                id: sizeBox
                Layout.alignment: Qt.AlignVCenter
                spacing: bar.gap
                Text {
                    id: totalSizeText
                    visible: Fs.path.length > 0
                    Layout.preferredWidth: 140
                    Layout.minimumWidth: 60
                    Layout.maximumWidth: 140
                    Layout.fillWidth: true
                    text: I18n.t("status.totalSize", Format.size(Fs.totalSize))
                    color: Theme.textDim
                    font.pixelSize: Config.statusBarFontSize
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    horizontalAlignment: I18n.rtl ? Text.AlignLeft : Text.AlignRight
                    Layout.alignment: Qt.AlignVCenter
                }
            }

            RowLayout {

                id: diskBox
                Layout.alignment: Qt.AlignVCenter
                visible: Fs.diskSpace !== null && Fs.diskSpace.total > 0
                spacing: bar.gap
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

                Rectangle {
                    id: diskTrack
                    Layout.preferredWidth: 150
                    Layout.minimumWidth: 60
                    Layout.maximumWidth: 150
                    Layout.fillWidth: true
                    Layout.preferredHeight: 6
                    Layout.minimumHeight: 6
                    Layout.maximumHeight: 6
                    Layout.alignment: Qt.AlignVCenter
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
                    Layout.preferredWidth: 150
                    Layout.minimumWidth: 60
                    Layout.maximumWidth: 150
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    text: diskBox.sizeText + " / " + diskBox.totalText
                    color: Theme.textDim
                    font.pixelSize: Config.statusBarFontSize
                    horizontalAlignment: I18n.rtl ? Text.AlignLeft : Text.AlignRight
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

                // The tip is put in the window, it is not in the layout.
                // qmllint disable Quick.layout-positioning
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
                // qmllint enable Quick.layout-positioning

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

}
