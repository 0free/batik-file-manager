import QtQuick
import QtQuick.Layouts
import "../lib"

// The window of the viewer of the archives.
//
// The files that the archive holds stand in a list with their size and the
// date they were made. The archive can be unpacked into a folder of its own
// that stands next to it.
Rectangle {
    id: window

    // The window asks to be closed.
    signal closeRequested()

    color: Theme.bg

    // The room of the columns of the size and of the date.
    readonly property int sizeWidth: 110
    readonly property int dateWidth: 140
    // The height of a row of the list.
    readonly property int rowHeight: Math.max(24, Theme.rowHeight)

    // The name of a column with the mark of the order, when the files are
    // sorted by that column.
    function sortLabel(key, text) {
        if (Archive.sortKey !== key)
            return text;
        return Archive.sortAscending ? text + " \u25b2" : text + " \u25bc";
    }

    // The header ------------------------------------------------------------
    Rectangle {
        id: topBar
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
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacingSmall
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: Archive.name.length > 0 ? Archive.name : I18n.t("archive.window")
                color: Theme.text
                font.pixelSize: Theme.fontSize
                elide: Text.ElideMiddle
                horizontalAlignment: I18n.alignment
            }

            AppButton {
                icon: "extract"
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("archive.extract")
                enabled: Archive.opened && !Archive.busy
                onClicked: Archive.extractToFolder("")
            }

            AppButton {
                icon: "extractselected"
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("archive.extractSelected")
                enabled: Archive.selected.length > 0 && !Archive.busy
                onClicked: Archive.extractSelected()
            }

            AppButton {
                icon: "close"
                buttonSize: Theme.toolbarIconSize
                tooltip: I18n.t("common.close")
                onClicked: window.closeRequested()
            }
        }
    }

    // The names of the columns ------------------------------------------------
    Rectangle {
        id: head
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 26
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
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacing
            LayoutMirroring.enabled: I18n.rtl

            Text {
                Layout.fillWidth: true
                text: window.sortLabel("name", I18n.t("archive.name"))
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment

                // The files are sorted by the name when the column is taken.
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Archive.toggleSort("name")
                }
            }

            Text {
                Layout.preferredWidth: window.sizeWidth
                text: window.sortLabel("size", I18n.t("archive.size"))
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment

                // The files are sorted by this column when it is taken.
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Archive.toggleSort("size")
                }
            }

            Text {
                Layout.preferredWidth: window.dateWidth
                text: window.sortLabel("date", I18n.t("archive.date"))
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment

                // The files are sorted by this column when it is taken.
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Archive.toggleSort("date")
                }
            }
        }
    }

    // The files of the archive ------------------------------------------------
    ListView {
        id: view

        anchors.top: head.bottom
        anchors.bottom: status.top
        anchors.left: parent.left
        anchors.right: parent.right
        clip: true
        model: Archive.sortedEntries
        boundsBehavior: Flickable.StopAtBounds
        // The archive has no files, it says so.
        visible: Archive.sortedEntries.length > 0

        delegate: Item {
            id: row

            required property var modelData
            required property int index

            width: view.width
            height: window.rowHeight

            Rectangle {
                anchors.fill: parent
                visible: row.index % 2 === 1
                color: Theme.surfaceAlt
            }

            // The files that are chosen are marked.
            Rectangle {
                anchors.fill: parent
                visible: Archive.isSelected(row.modelData.name)
                color: Theme.selection
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Theme.spacing
                anchors.rightMargin: Theme.spacing
                spacing: Theme.spacing
                LayoutMirroring.enabled: I18n.rtl

                Icon {
                    Layout.preferredWidth: Config.archiveIconSize
                    Layout.preferredHeight: Config.archiveIconSize
                    source: Archive.iconFor(row.modelData)
                }

                Text {
                    Layout.fillWidth: true
                    text: Archive.baseName(row.modelData.name)
                    color: Archive.isSelected(row.modelData.name)
                        ? Theme.selectionText : Theme.text
                    font.pixelSize: Theme.fontSize
                    elide: Text.ElideMiddle
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.preferredWidth: window.sizeWidth
                    text: row.modelData.dir ? "" : Format.size(row.modelData.size)
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                }

                Text {
                    Layout.preferredWidth: window.dateWidth
                    text: row.modelData.date ? row.modelData.date : ""
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: I18n.alignment
                }
            }

            // The file is chosen or unchosen when it is taken.
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: Archive.toggleSelect(row.modelData.name)
            }
        }
    }

    // The archive has no files, it says so.
    Text {
        anchors.centerIn: view
        visible: Archive.opened && Archive.entries.length === 0
                 && Archive.errorText.length === 0
        text: I18n.t("archive.empty")
        color: Theme.textDim
        font.pixelSize: Theme.fontSize
    }

    // The archive cannot be read, it says so.
    Text {
        anchors.centerIn: view
        width: Math.max(40, view.width - Theme.spacingLarge * 4)
        visible: Archive.errorText.length > 0
        text: Archive.errorText
        color: Theme.danger
        font.pixelSize: Theme.fontSize
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
    }

    // The picture of a work floats above the state bar. The words of the
    // work come when the mouse rests on it.
    TransferBar {
        id: transferBar
        anchors.bottom: status.top
        anchors.right: parent.right
        anchors.rightMargin: Theme.spacing
        anchors.bottomMargin: Theme.spacingSmall
        visible: Fs.progressActive
        width: implicitWidth
        // The picture takes no room when there is no work.
        height: visible ? implicitHeight : 0
    }

    // The state bar ------------------------------------------------------------
    Rectangle {
        id: status
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: Config.statusBarHeight
        color: Theme.bgAlt

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.borderSoft
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.spacing
            anchors.rightMargin: Theme.spacing
            spacing: Theme.spacing
            layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Text {
                text: I18n.t("archive.items", Archive.count)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            // How many files are chosen.
            Text {
                visible: Archive.selected.length > 0
                text: I18n.t("archive.selected", Archive.selected.length)
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                text: I18n.t("archive.totalSize", Format.size(Archive.size))
                color: Theme.textDim
                font.pixelSize: Config.statusBarFontSize - 1
                Layout.alignment: Qt.AlignVCenter
            }

            Item {
                Layout.fillWidth: true
            }

            Text {
                text: Archive.kind.length > 0 ? Archive.kind.toUpperCase() : ""
                color: Theme.textFaint
                font.pixelSize: Config.statusBarFontSize - 1
                font.family: Theme.monoFamily
                Layout.alignment: Qt.AlignVCenter
            }
        }
    }

    // The note that tells what has happened.
    Toast {
        id: toast
    }

    Connections {
        target: Fs
        function onNotice(text) {
            toast.show(text, false);
        }
        function onError(text) {
            toast.show(text, true);
        }
    }
}
