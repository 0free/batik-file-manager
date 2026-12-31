import QtQuick
import "../lib"

// Modal dialogs: rename, new folder, delete, move, copy and about.
Item {
    id: dialogs

    property string type: ""
    property var target: null
    property string inputValue: ""
    property string compressName: ""
    property string compressFormat: "zip"
    property string compressLocation: ""
    // An archive can be locked with a password. The tar formats cannot
    // hold one, the other formats can.
    property string compressPassword: ""
    // The files that are packed, they keep the names they have.
    property var compressSources: []
    // An archive that is made over an existing file waits here until the
    // question of replacing it is answered.
    property string pendingCompressTarget: ""
    property var pendingCompressSources: []
    property string extractSource: ""
    // The file or folder whose password is asked for, when opening it
    // needs the administrator's rights.
    property string sudoLabel: ""
    property string overwriteOperation: ""
    // The window whose work the question belongs to, for the unpacking
    // of an archive: its waiting work is kept apart for it.
    property string overwriteOrigin: ""
    property var overwritePaths: []
    property string overwriteDestination: ""
    property var overwriteConflicts: []
    // Which of the files that are already there are to be replaced. The
    // place in the list is the place in overwriteConflicts.
    property var overwriteChecked: []
    // Paths queued for permanent deletion after the user confirms.
    property var deletePaths: []
    // The paths a copy or a move works on. They are not always the selection
    // of the files: a folder of the tree is worked on alone.
    property var transferPaths: []
    // The name that was refused, it is shown under the field.
    property string nameError: ""
    // The name of the file that is renamed, in two pieces: the name itself
    // and the ending that follows the last dot.
    property string nameValue: ""
    property string extValue: ""
    // The application that was picked in the "open with" chooser and the
    // paths it is asked to open.
    property var openWithApp: null
    property var openWithPaths: []
    // The text of the field that filters the list of applications.
    property string openWithSearch: ""
    // What the details of a folder hold. The walk through the folder can
    // take a while, so the window says that it is counting until the answer
    // is there.
    property var detailsUsage: null
    property bool detailsLoading: false
    property string detailsError: ""
    // Only the newest counting belongs to the window.
    property int detailsQuestion: 0
    // Only the newest compress question belongs to the window; an
    // answer for an earlier one must not start, or close, anything.
    property int compressQuestion: 0
    // What the first-run question offers to make Batik the default of,
    // and whether the question is to be asked again.
    property bool defaultsFiles: true
    property bool defaultsPhoto: true
    property bool defaultsVideo: true
    property bool defaultsArchive: true
    property bool defaultsDontShow: true

    readonly property bool active: type.length > 0

    // Where the keys go back when the dialog closes: the host window
    // sets this to its file view, so arrow keys and type-ahead work
    // again at once instead of waiting for the next click.
    property var focusBack: null

    // The origin of the password question that is open ("main" for
    // the file view, "archive" for the archive viewer), so that
    // answering or letting go touches only that window's waiting job.
    property string passwordOrigin: ""

    // A file has an ending, a folder has none. Only a file that is renamed
    // is shown the field of the ending.
    readonly property bool extShown: type === "rename" && !!target && !target.dir

    visible: opacity > 0
    opacity: active ? 1 : 0
    Behavior on opacity {
        NumberAnimation {
            duration: 130
        }
    }

    onActiveChanged: {
        if (active) {
            focusTimer.restart();
        }
    }

    // A change of the question while one is already open (asking
    // about replacing, then about deleting) puts the hand back in
    // the field of the new question.
    onTypeChanged: {
        if (active) {
            focusTimer.restart();
        }
    }

            Timer {
                id: focusTimer
                interval: 120
                onTriggered: {
                    if (dialogs.type === "move" || dialogs.type === "copy" || dialogs.type === "extract-to") {
                        pathInput.setValue(dialogs.inputValue);
                        pathInput.focusInput();
                    } else if (dialogs.type === "rename") {
                        // The fields are already filled by showRename, only
                        // the hand is put into the field of the name.
                        nameInput.focusInput();
                    } else if (dialogs.type === "newfolder") {
                        nameInput.setValue(dialogs.inputValue);
                        nameInput.focusInput();
                    } else if (dialogs.type === "compress" && compressNameInput) {
                        compressNameInput.focusInput();
                    } else if (dialogs.type === "openwith" && appSearchInput) {
                        appSearchInput.focusInput();
                    } else if (dialogs.type === "delete" || dialogs.type === "confirm"
                               || dialogs.type === "overwrite"
                               || dialogs.type === "details"
                               || dialogs.type === "about"
                               || dialogs.type === "defaults"
                               || dialogs.type === "compress-overwrite"
                               || dialogs.type === "password"
                               || dialogs.type === "sudo") {
                        // These dialogs have no text field to take the
                        // keys, but the view must not keep them either:
                        // Enter opening the file behind the delete
                        // question is exactly what this prevents. The
                        // card itself takes the focus and holds it.
                        card.forceActiveFocus();
                    }
                }
            }

    // Scrim -----------------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.45
    }

    MouseArea {
        anchors.fill: parent
        onClicked: dialogs.close()
    }

    // Card ------------------------------------------------------------------
    Rectangle {
        id: card
        anchors.centerIn: parent
        width: dialogs.cardWidth()
        height: cardBody.implicitHeight + 40
        radius: Theme.radiusLarge
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Column {
            id: cardBody
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: Config.dialogSpacing

            Text {
                text: dialogs.title()
                color: Theme.text
                font.pixelSize: Theme.fontSize + 3
                font.bold: true
                horizontalAlignment: I18n.alignment
            }

            Text {
                width: parent.width
                visible: dialogs.message().length > 0
                text: dialogs.message()
                color: Theme.textDim
                font.pixelSize: Theme.fontSize
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            // The name of the file and its ending, in two fields. The field
            // of the name is as wide as the name needs, so that a long name
            // is not cut off.
            Row {
                id: renameRow
                width: parent.width
                spacing: 4
                visible: dialogs.type === "rename" || dialogs.type === "newfolder"
                LayoutMirroring.enabled: I18n.rtl

                AppInput {
                    id: nameInput
                    height: 32
                    width: dialogs.nameFieldWidth()
                    placeholder: dialogs.placeholder()
                    onAccepted: dialogs.accept()
                }

                Text {
                    id: extDot
                    visible: dialogs.extShown
                    height: nameInput.height
                    text: "."
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                    verticalAlignment: Text.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                }

                AppInput {
                    id: extInput
                    visible: dialogs.extShown
                    height: 32
                    width: dialogs.extFieldWidth()
                    placeholder: I18n.t("dialog.extension")
                    onAccepted: dialogs.accept()
                }
            }

            // The label of the field of the place. It stands above the
            // field it belongs to.
            Text {
                width: parent.width
                visible: dialogs.type === "move" || dialogs.type === "copy" || dialogs.type === "extract-to"
                text: I18n.t("dialog.destination")
                color: Theme.textFaint
                font.pixelSize: Theme.fontSizeSmall
                horizontalAlignment: I18n.alignment
            }

            PathInput {
                id: pathInput
                width: parent.width
                height: 32
                visible: dialogs.type === "move" || dialogs.type === "copy" || dialogs.type === "extract-to"
                placeholder: dialogs.placeholder()
                basePath: Fs.path
                directoriesOnly: true
                onEdited: (value) => dialogs.inputValue = value
                onAccepted: dialogs.accept()
            }

            // The password of an archive that is locked.
            AppInput {
                id: passwordInput
                width: parent.width
                height: 32
                visible: dialogs.type === "password"
                placeholder: I18n.t("dialog.passwordPlaceholder")
                echoMode: TextInput.Password
                onAccepted: dialogs.accept()
            }

            // The administrator password, for a file or folder that
            // refuses the normal rights.
            AppInput {
                id: sudoInput
                width: parent.width
                height: 32
                visible: dialogs.type === "sudo"
                placeholder: I18n.t("dialog.passwordPlaceholder")
                echoMode: TextInput.Password
                onAccepted: dialogs.accept()
            }

            // The first-run question: what Batik is to become the
            // default program of.
            Column {
                width: parent.width
                visible: dialogs.type === "defaults"
                spacing: Config.dialogSpacing

                AppSwitch {
                    width: parent.width
                    label: I18n.t("dialog.defaultsFiles")
                    checked: dialogs.defaultsFiles
                    icon: "folder"
                    onToggled: (v) => dialogs.defaultsFiles = v
                }

                AppSwitch {
                    width: parent.width
                    label: I18n.t("dialog.defaultsPhoto")
                    checked: dialogs.defaultsPhoto
                    icon: "image"
                    onToggled: (v) => dialogs.defaultsPhoto = v
                }

                AppSwitch {
                    width: parent.width
                    label: I18n.t("dialog.defaultsVideo")
                    checked: dialogs.defaultsVideo
                    icon: "videoframe"
                    onToggled: (v) => dialogs.defaultsVideo = v
                }

                AppSwitch {
                    width: parent.width
                    label: I18n.t("dialog.defaultsArchive")
                    checked: dialogs.defaultsArchive
                    icon: "archive"
                    onToggled: (v) => dialogs.defaultsArchive = v
                }

                AppSwitch {
                    width: parent.width
                    label: I18n.t("dialog.defaultsDontShow")
                    checked: dialogs.defaultsDontShow
                    onToggled: (v) => dialogs.defaultsDontShow = v
                }
            }

            Text {
                width: parent.width
                visible: dialogs.nameError.length > 0
                text: dialogs.nameError
                color: Theme.danger
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
                horizontalAlignment: I18n.alignment
            }

            // The details of a file or a folder. The size of a folder is the
            // size of everything in it, the walk through it is done by the
            // helper while the window is already open.
            Column {
                id: detailsColumn
                width: parent.width
                visible: dialogs.type === "details"
                spacing: 6

                Repeater {
                    model: dialogs.detailsRows()

                    delegate: Item {
                        required property var modelData

                        width: detailsColumn.width
                        height: Math.max(detailLabel.implicitHeight,
                                         detailValue.implicitHeight)

                        Text {
                            id: detailLabel
                            anchors.left: I18n.rtl ? undefined : parent.left
                            anchors.right: I18n.rtl ? parent.right : undefined
                            anchors.verticalCenter: parent.verticalCenter
                            width: 110
                            text: modelData.label
                            color: Theme.textDim
                            font.pixelSize: Theme.fontSizeSmall
                            horizontalAlignment: I18n.alignment
                            elide: Text.ElideRight
                        }

                        Text {
                            id: detailValue
                            anchors.left: I18n.rtl ? parent.left : detailLabel.right
                            anchors.right: I18n.rtl ? detailLabel.left : parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: I18n.rtl ? 0 : 8
                            anchors.rightMargin: I18n.rtl ? 8 : 0
                            text: modelData.value
                            color: Theme.text
                            font.pixelSize: Theme.fontSizeSmall
                            wrapMode: Text.WrapAnywhere
                        }
                    }
                }

                Text {
                    width: parent.width
                    visible: dialogs.detailsError.length > 0
                    text: I18n.t("detail.failed") + ": " + dialogs.detailsError
                    color: Theme.danger
                    font.pixelSize: Theme.fontSizeSmall
                    wrapMode: Text.Wrap
                    horizontalAlignment: I18n.alignment
                }
            }

            // The application chooser of "open with".
            Column {
                width: parent.width
                visible: dialogs.type === "openwith"
                spacing: Config.dialogSpacing

                AppInput {
                    id: appSearchInput
                    width: parent.width
                    height: 32
                    placeholder: I18n.t("openWith.search")
                    onEdited: (value) => dialogs.openWithSearch = value
                }

                Item {
                    width: parent.width
                    height: 230

                    ListView {
                        id: appList
                        anchors.fill: parent
                        clip: true
                        model: dialogs.filteredApps()
                        delegate: Rectangle {
                            required property var modelData
                            width: appList.width
                            height: 34
                            radius: Theme.radiusSmall
                            color: dialogs.openWithApp && dialogs.openWithApp.id === modelData.id
                                ? Theme.surfaceHover : "transparent"

                            // The icon of the application, the name and the
                            // mark of the default of the kind of file.
                            Row {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8
                                LayoutMirroring.enabled: I18n.rtl

                                Image {
                                    id: appIcon
                                    width: 22
                                    height: 22
                                    source: modelData.iconPath || ""
                                    sourceSize.width: 44
                                    sourceSize.height: 44
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    asynchronous: true
                                }

                                Text {
                                    id: appNameText
                                    width: Math.max(0, parent.width - appIcon.width - 8
                                        - (defaultBadge.visible ? defaultBadge.width + 8 : 0))
                                    text: modelData.name
                                    color: dialogs.openWithApp && dialogs.openWithApp.id === modelData.id
                                        ? Theme.accent : Theme.text
                                    font.pixelSize: Theme.fontSize
                                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                                    horizontalAlignment: I18n.alignment
                                }

                                Text {
                                    id: defaultBadge
                                    visible: modelData.id === System.defaultApplication
                                    text: I18n.t("openWith.defaultBadge")
                                    color: Theme.textFaint
                                    font.pixelSize: Theme.fontSizeSmall
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: dialogs.openWithApp = modelData
                                onDoubleClicked: {
                                    dialogs.openWithApp = modelData;
                                    dialogs.accept();
                                }
                            }
                        }
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: dialogs.filteredApps().length === 0
                        text: System.applications.length === 0
                            ? I18n.t("openWith.noApps")
                            : I18n.t("openWith.noMatch")
                        color: Theme.textFaint
                        font.pixelSize: Theme.fontSizeSmall
                        horizontalAlignment: I18n.alignment
                    }
                }
            }

            // Compress dialog: archive name, format and location.
            Column {
                width: parent.width
                visible: dialogs.type === "compress"
                spacing: Theme.spacingSmall

                Text {
                    text: I18n.t("dialog.archiveName")
                    color: Theme.textFaint
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                AppInput {
                    id: compressNameInput
                    width: parent.width
                    height: 32
                    placeholder: I18n.t("dialog.archiveNamePlaceholder")
                    onTextChanged: dialogs.compressName = text
                    onAccepted: dialogs.acceptCompress()
                }

                // The name of the archive is filled by hand, so that the
                // field keeps what the user types.
                Connections {
                    target: dialogs
                    function onCompressNameChanged() {
                        if (compressNameInput.text !== dialogs.compressName)
                            compressNameInput.setValue(dialogs.compressName);
                    }
                }

                Text {
                    visible: dialogs.canEncrypt()
                    text: I18n.t("dialog.passwordOptional")
                    color: Theme.textFaint
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                AppInput {
                    id: compressPasswordInput
                    width: parent.width
                    height: 32
                    visible: dialogs.canEncrypt()
                    placeholder: I18n.t("dialog.passwordPlaceholder")
                    echoMode: TextInput.Password
                    onTextChanged: dialogs.compressPassword = text
                    onAccepted: dialogs.acceptCompress()
                }

                Text {
                    visible: !dialogs.canEncrypt()
                    width: parent.width
                    text: I18n.t("dialog.noEncryption")
                    color: Theme.textFaint
                    font.pixelSize: Theme.fontSizeSmall
                    wrapMode: Text.Wrap
                    horizontalAlignment: I18n.alignment
                }

                // The password is filled by hand, so that the field keeps
                // what the user types.
                Connections {
                    target: dialogs
                    function onCompressPasswordChanged() {
                        if (compressPasswordInput.text !== dialogs.compressPassword)
                            compressPasswordInput.setValue(dialogs.compressPassword);
                    }
                }

                Row {
                    width: parent.width
                    spacing: Theme.spacingSmall
                    LayoutMirroring.enabled: I18n.rtl

                    Text {
                        width: 70
                        text: I18n.t("dialog.format")
                        color: Theme.textFaint
                        font.pixelSize: Theme.fontSizeSmall
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    AppSelect {
                        id: compressFormatSelect
                        width: parent.width - 70
                        model: [
                            { "label": I18n.t("format.zip"), "value": "zip" },
                            { "label": I18n.t("format.tar"), "value": "tar" },
                            { "label": I18n.t("format.tarGz"), "value": "tar.gz" },
                            { "label": I18n.t("format.tarBz2"), "value": "tar.bz2" },
                            { "label": I18n.t("format.tarXz"), "value": "tar.xz" },
                            { "label": I18n.t("format.sevenZip"), "value": "7z" },
                            { "label": I18n.t("format.rar"), "value": "rar" }
                        ]
                        currentValue: dialogs.compressFormat
                        onActivated: (v) => {
                            dialogs.compressFormat = v;
                            // The ending of the archive comes from the format,
                            // the name keeps only the name of the archive.
                            var name = compressNameInput.text.trim();
                            var known = archiveEndings();
                            for (var i = 0; i < known.length; i++) {
                                var k = known[i];
                                if (name.length > k.length && name.slice(-k.length).toLowerCase() === k) {
                                    name = name.slice(0, -k.length);
                                    break;
                                }
                            }
                            compressName = name;
                            compressNameInput.setValue(compressName);
                        }
                    }
                }

                Text {
                    text: I18n.t("dialog.location")
                    color: Theme.textFaint
                    font.pixelSize: Theme.fontSizeSmall
                    horizontalAlignment: I18n.alignment
                }

                PathInput {
                    id: compressPathInput
                    width: parent.width
                    height: 32
                    placeholder: Fs.path
                    basePath: Fs.path
                    directoriesOnly: true
                    onTextChanged: dialogs.compressLocation = text
                    onAccepted: dialogs.acceptCompress()
                }

                // The place of the archive is filled by hand, so that the
                // field keeps what the user types.
                Connections {
                    target: dialogs
                    function onCompressLocationChanged() {
                        if (compressPathInput.text !== dialogs.compressLocation)
                            compressPathInput.setValue(dialogs.compressLocation);
                    }
                }
            }

            // The files that are already there. Every one of them can be
            // kept or replaced on its own.
            Column {
                width: parent.width
                visible: dialogs.type === "overwrite"
                spacing: 4

                Rectangle {
                    width: parent.width
                    height: 34
                    radius: Theme.radiusSmall
                    color: allOverwriteMouse.containsMouse
                        ? Theme.surfaceHover : "transparent"

                    Row {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        LayoutMirroring.enabled: I18n.rtl

                        Rectangle {
                            width: 18
                            height: 18
                            anchors.verticalCenter: parent.verticalCenter
                            radius: 3
                            color: dialogs.allOverwriteChecked()
                                ? Theme.accent : "transparent"
                            border.width: 1
                            border.color: dialogs.allOverwriteChecked()
                                ? Theme.accent : Theme.border

                            Text {
                                anchors.centerIn: parent
                                visible: dialogs.allOverwriteChecked()
                                text: "✓"
                                color: Theme.accentText
                                font.pixelSize: 13
                                font.bold: true
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.t("dialog.overwriteSelectAll")
                            color: Theme.text
                            font.pixelSize: Theme.fontSize
                        }
                    }

                    MouseArea {
                        id: allOverwriteMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: dialogs.toggleAllOverwrite()
                    }
                }

                ListView {
                    id: overwriteList
                    width: parent.width
                    height: Math.min(180, Math.max(34,
                        dialogs.overwriteConflicts.length * 32))
                    clip: true
                    model: dialogs.overwriteConflicts

                    delegate: Rectangle {
                        id: overwriteRow
                        required property string modelData
                        required property int index
                        width: overwriteList.width
                        height: 32
                        radius: Theme.radiusSmall
                        color: rowMouse.containsMouse
                            ? Theme.surfaceHover : "transparent"

                        Row {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8
                            LayoutMirroring.enabled: I18n.rtl

                            Rectangle {
                                width: 18
                                height: 18
                                anchors.verticalCenter: parent.verticalCenter
                                radius: 3
                                color: dialogs.overwriteChecked[index] === true
                                    ? Theme.accent : "transparent"
                                border.width: 1
                                border.color: dialogs.overwriteChecked[index] === true
                                    ? Theme.accent : Theme.border

                                Text {
                                    anchors.centerIn: parent
                                    visible: dialogs.overwriteChecked[index] === true
                                    text: "✓"
                                    color: Theme.accentText
                                    font.pixelSize: 13
                                    font.bold: true
                                }
                            }

                            Text {
                                width: Math.max(40, overwriteList.width - 48)
                                anchors.verticalCenter: parent.verticalCenter
                                text: overwriteRow.modelData
                                color: Theme.textDim
                                font.pixelSize: Theme.fontSizeSmall
                                elide: Text.ElideMiddle
                                horizontalAlignment: I18n.alignment
                            }
                        }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: dialogs.setOverwriteChecked(
                                overwriteRow.index,
                                dialogs.overwriteChecked[overwriteRow.index] !== true)
                        }
                    }
                }
            }

            // Buttons ---------------------------------------------------------
            Row {
                id: actionButtons
                anchors.left: I18n.rtl ? parent.left : undefined
                anchors.right: I18n.rtl ? undefined : parent.right
                spacing: 8
                LayoutMirroring.enabled: I18n.rtl

                Rectangle {
                    visible: dialogs.type !== "about" && dialogs.type !== "details"
                    width: Math.max(88, cancelLabel.implicitWidth + 24)
                    height: 32
                    radius: Theme.radiusSmall
                    color: cancelMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        id: cancelLabel
                        anchors.centerIn: parent
                        text: I18n.t("common.cancel")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: cancelMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: dialogs.close()
                    }
                }

                Rectangle {
                    visible: dialogs.type === "delete"
                    width: Math.max(120, trashLabel.implicitWidth + 24)
                    height: 32
                    radius: Theme.radiusSmall
                    color: trashMouse.containsMouse ? Theme.danger : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.danger

                    Text {
                        id: trashLabel
                        anchors.centerIn: parent
                        text: I18n.t("dialog.trash")
                        color: trashMouse.containsMouse
                            ? Theme.readableTextOn(Theme.danger) : Theme.danger
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: trashMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Fs.trashEntries(dialogs.deletePaths);
                            dialogs.close();
                        }
                    }
                }

                Rectangle {
                    visible: dialogs.type === "delete" || dialogs.type === "confirmDelete"
                    width: Math.max(130, permanentDeleteLabel.implicitWidth + 24)
                    height: 32
                    radius: Theme.radiusSmall
                    color: deleteMouse.containsMouse ? Theme.danger : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.danger

                    Text {
                        id: permanentDeleteLabel
                        anchors.centerIn: parent
                        text: dialogs.type === "confirmDelete"
                            ? I18n.t("dialog.confirmDeleteLabel")
                            : I18n.t("dialog.deletePermanently")
                        color: "#ffffff"
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: deleteMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (dialogs.type === "confirmDelete") {
                                Fs.deleteEntries(dialogs.deletePaths);
                                dialogs.close();
                            } else {
                                // The paths were picked when the dialog was
                                // opened, they are the ones of the tree folder
                                // as well as of the selection.
                                if (dialogs.deletePaths.length === 0)
                                    dialogs.deletePaths = Fs.selected;
                                dialogs.type = "confirmDelete";
                            }
                        }
                    }
                }

                Rectangle {
                    visible: dialogs.type === "openwith"
                    width: Math.max(96, alwaysLabel.implicitWidth + 24)
                    height: 32
                    radius: Theme.radiusSmall
                    color: alwaysMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        id: alwaysLabel
                        anchors.centerIn: parent
                        text: I18n.t("openWith.always")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: alwaysMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!dialogs.openWithApp)
                                return;
                            Fs.openWith(dialogs.openWithApp, dialogs.openWithPaths, true);
                            dialogs.close();
                        }
                    }
                }

                Rectangle {
                    visible: dialogs.type === "overwrite"
                    width: Math.max(96, skipLabel.implicitWidth + 24)
                    height: 32
                    radius: Theme.radiusSmall
                    color: skipMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        id: skipLabel
                        anchors.centerIn: parent
                        text: I18n.t("common.skip")
                        color: Theme.textDim
                        font.pixelSize: Theme.fontSize
                    }

                    MouseArea {
                        id: skipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: dialogs.skipOverwrite()
                    }
                }

                Rectangle {
                    visible: dialogs.type !== "delete" && dialogs.type !== "confirmDelete"
                    width: Math.max(96, confirmLabelText.implicitWidth + 24)
                    height: 32
                    radius: Theme.radiusSmall
                    color: okMouse.containsMouse ? Theme.accent : Theme.accent

                    Text {
                        id: confirmLabelText
                        anchors.centerIn: parent
                        text: dialogs.confirmLabel()
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSize
                        font.bold: true
                    }

                    MouseArea {
                        id: okMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: dialogs.accept()
                    }
                }
            }
        }
    }

    // The list of the applications comes from the helper, the application
    // that opens this kind of file by default is picked when it is known.
    Connections {
        target: System
        function onApplicationsChanged() {
            if (dialogs.type === "openwith")
                dialogs.selectDefaultApp();
        }
    }

    function title() {
        switch (type) {
        case "overwrite":
            return I18n.t("dialog.overwriteTitle");
        case "rename":
            return I18n.t("dialog.renameTitle");
        case "newfolder":
            return I18n.t("dialog.newFolder");
        case "delete":
            return I18n.t("dialog.delete");
        case "confirmDelete":
            return I18n.t("dialog.confirmDelete");
        case "move":
        case "copy":
            return I18n.t("dialog.whereTo");
        case "openwith":
            return I18n.t("dialog.openWith");
        case "about":
            return "batik";
        case "compress":
            return I18n.t("dialog.compress");
        case "compress-overwrite":
            return I18n.t("dialog.overwriteTitle");
        case "password":
            return I18n.t("dialog.passwordTitle");
        case "sudo":
            return I18n.t("dialog.sudoTitle");
        case "extract-to":
            return I18n.t("dialog.extractTo");
        case "details":
            return I18n.t("menu.details");
        case "defaults":
            return I18n.t("dialog.defaultsTitle");
        }
        return "";
    }

    function message() {
        switch (type) {
        case "overwrite":
            return I18n.t("dialog.overwriteChoose");
        case "rename":
            return target ? I18n.t("dialog.renameMessage", target.name) : "";
        case "newfolder":
            return I18n.t("dialog.newFolderMessage", Fs.path);
        case "delete":
            return I18n.t("dialog.deleteMessage", I18n.t(deletePaths.length === 1 ? "status.item" : "status.items", deletePaths.length));
        case "confirmDelete":
            return I18n.t("dialog.confirmDeleteMessage", I18n.t(deletePaths.length === 1 ? "status.item" : "status.items", deletePaths.length));
        case "move":
            return I18n.t("dialog.moveMessage", I18n.t(transferPaths.length === 1 ? "status.item" : "status.items", transferPaths.length));
        case "copy":
            return I18n.t("dialog.copyMessage", I18n.t(transferPaths.length === 1 ? "status.item" : "status.items", transferPaths.length));
        case "openwith":
            return target ? target.name : "";
        case "about":
            return I18n.t("dialog.aboutMessage");
        case "compress":
            return I18n.t("dialog.compressMessage", Fs.path);
        case "compress-overwrite":
            return I18n.t("dialog.compressExists",
                Fs.splitPath(dialogs.pendingCompressTarget).name);
        case "password":
            return I18n.t("dialog.passwordMessage",
                Archive.passwordName(passwordOrigin || undefined));
        case "sudo":
            return I18n.t("dialog.sudoMessage", sudoLabel);
        case "extract-to":
            return I18n.t("dialog.extractToMessage", extractSource);
        case "details":
            return target ? target.name : "";
        case "defaults":
            return I18n.t("dialog.defaultsMessage");
        }
        return "";
    }

    function placeholder() {
        switch (type) {
        case "rename":
            return target ? dialogs.nameValue : "";
        case "newfolder":
            return I18n.t("dialog.folderName");
        case "move":
        case "copy":
        case "extract-to":
            return Fs.path;
        }
        return "";
    }

    function confirmLabel() {
        switch (type) {
        case "overwrite":
            return I18n.t("dialog.replace");
        case "rename":
            return I18n.t("dialog.rename");
        case "newfolder":
            return I18n.t("common.create");
        case "move":
            return I18n.t("dialog.move");
        case "copy":
            return I18n.t("dialog.copy");
        case "about":
            return I18n.t("common.close");
        case "openwith":
            return I18n.t("openWith.open");
        case "compress":
            return I18n.t("common.create");
        case "compress-overwrite":
            return I18n.t("dialog.replace");
        case "password":
            return I18n.t("common.ok");
        case "sudo":
            return I18n.t("common.ok");
        case "extract-to":
            return I18n.t("dialog.unpack");
        case "details":
            return I18n.t("common.close");
        case "defaults":
            return I18n.t("dialog.defaultsButton");
        }
        return "OK";
    }

    // The card is as wide as what stands in it needs, and no wider than
    // the window. A name or a path that is longer than the window is cut
    // off at its middle by the field, so the card follows the text while it
    // is typed.
    function cardWidth() {
        if (dialogs.type === "overwrite")
            return Math.min(dialogs.width - 32, 620);
        if (dialogs.type === "details" || dialogs.type === "defaults")
            return Math.min(dialogs.width - 32, 480);
        var base = Math.max(420, actionButtons.implicitWidth + 40);
        if (dialogs.type === "rename") {
            var dot = extDot.visible ? extDot.width : 0;
            var fields = nameInput.fittedWidth + extFieldWidth() + dot
                + renameRow.spacing * 2;
            base = Math.max(base, fields + 40);
        } else if (dialogs.type === "move" || dialogs.type === "copy"
                   || dialogs.type === "extract-to") {
            base = Math.max(base, pathInput.fittedWidth + 40);
        }
        return Math.min(dialogs.width - 32, base);
    }

    // The width of the field of the name. It takes the room that is left in
    // the row, so that the whole name of the file is seen. The field of the
    // ending stands at the far end of the row.
    function nameFieldWidth() {
        // Without a field of the ending the name takes the whole row.
        if (!extShown)
            return renameRow.width;
        var dot = extDot.visible ? extDot.width : 0;
        var room = renameRow.width - extFieldWidth() - dot
            - renameRow.spacing * 2;
        return Math.max(120, room);
    }

    // The width of the field of the ending. It fits the ending.
    function extFieldWidth() {
        if (!extShown)
            return 0;
        return Math.max(56, Math.min(180, extInput.fittedWidth));
    }

    // The name of a file and its ending. The dot that starts the ending is
    // the last one of the name, but not the one at the very beginning:
    // ".bashrc" is a name without an ending.
    function splitName(name) {
        var text = String(name);
        var dot = text.lastIndexOf(".");
        if (dot <= 0 || dot === text.length - 1)
            return { "name": text, "ext": "" };
        return { "name": text.substring(0, dot), "ext": text.substring(dot + 1) };
    }

    // A name is a name, it does not hold a path.
    function validName(value) {
        if (value.length === 0)
            return false;
        if (value === "." || value === "..")
            return false;
        return value.indexOf("/") === -1;
    }

    // The name of a new folder may be a path with several folders in it.
    function validFolderName(value) {
        return Fs.validFolderPath(value);
    }

    function accept() {
        var value = type === "move" || type === "copy" || type === "extract-to"
            ? pathInput.text.trim() : nameInput.text;
        var ok = true;
        switch (type) {
        case "rename":
            if (!target) {
                ok = false;
                break;
            }
            // The name and the ending stand in two fields, they are put
            // together again here.
            if (dialogs.extShown && extInput.text.length > 0)
                value = value + "." + extInput.text;
            if (!validName(value)) {
                nameError = I18n.t("dialog.badName");
                ok = false;
                break;
            }
            Fs.rename(target, value);
            break;
        case "newfolder":
            if (!validFolderName(value)) {
                nameError = I18n.t("dialog.badName");
                ok = false;
                break;
            }
            Fs.createFolder(value);
            break;
        case "move":
            if (value.length > 0) {
                Fs.moveEntries(transferPaths, pathInput.normalized(value));
            } else {
                // Without a place nothing is moved, the dialog stays.
                nameError = I18n.t("dialog.badName");
                ok = false;
            }
            break;
        case "copy":
            if (value.length > 0) {
                Fs.copyEntries(transferPaths, pathInput.normalized(value));
            } else {
                nameError = I18n.t("dialog.badName");
                ok = false;
            }
            break;
        case "overwrite":
            if (overwriteOperation === "extract")
                Archive.applyExtractChoice(overwriteOrigin || undefined,
                    chosenOverwriteTargets());
            else
                Fs.applyTransferChoice(overwriteOperation, overwritePaths,
                    overwriteDestination, overwriteConflicts,
                    chosenOverwriteTargets());
            break;
        case "openwith":
            if (openWithApp)
                Fs.openWith(openWithApp, openWithPaths, false);
            else {
                // Without an application nothing can be opened, the user is
                // told why instead of the click doing nothing.
                toast.show(I18n.t("openWith.noApps"));
                ok = false;
            }
            break;
        case "compress":
            ok = dialogs.acceptCompress();
            break;
        case "compress-overwrite":
            dialogs.startCompress(dialogs.pendingCompressTarget,
                dialogs.pendingCompressSources, dialogs.compressQuestion);
            break;
        case "password":
            if (passwordInput.text.length === 0) {
                nameError = I18n.t("dialog.passwordEmpty");
                ok = false;
                break;
            }
            Archive.retryPassword(passwordInput.text,
                passwordOrigin || undefined);
            break;
        case "sudo":
            // An empty field is allowed: it means "try with what sudo
            // already has", for a timestamp that is still valid.
            Helper.provideSudoPassword(sudoInput.text);
            break;
        case "extract-to":
            if (value.length > 0) {
                Archive.extractTo(extractSource, pathInput.normalized(value), "main");
            } else {
                // Without a place nothing is unpacked, the dialog stays.
                ok = false;
            }
            break;
        case "details":
            break;
        case "defaults":
            dialogs.applyDefaults();
            // Answering the question ends it, whatever was picked.
            Config.defaultAppsAsked = true;
            break;
        }
        // A name that was refused keeps the dialog open, the text of the
        // user is not lost.
        if (ok)
            close();
    }

    function close() {
        if (type === "password")
            Archive.cancelPassword(passwordOrigin || undefined);
        if (type === "overwrite" && overwriteOperation === "extract")
            Archive.cancelOverwrite(overwriteOrigin || undefined);
        if (type === "sudo")
            Helper.cancelSudo();
        if (type === "defaults" && defaultsDontShow)
            Config.defaultAppsAsked = true;
        type = "";
        target = null;
        nameError = "";
        compressName = "";
        compressFormat = "zip";
        compressLocation = "";
        compressPassword = "";
        compressSources = [];
        pendingCompressTarget = "";
        pendingCompressSources = [];
        sudoLabel = "";
        openWithApp = null;
        openWithSearch = "";
        detailsQuestion++;
        detailsUsage = null;
        detailsLoading = false;
        detailsError = "";
        // The keys go back to the view that was behind the dialog;
        // without this the hidden field keeps the focus and the
        // arrow keys stay dead until the next click.
        if (focusBack)
            Qt.callLater(function () { if (focusBack) focusBack.forceActiveFocus(); });
    }

    // Take only the files whose names are free, leave the others alone.
    function skipOverwrite() {
        if (overwriteOperation === "extract")
            Archive.applyExtractChoice(overwriteOrigin || undefined, []);
        else
            Fs.applyTransferChoice(overwriteOperation, overwritePaths,
                overwriteDestination, overwriteConflicts, []);
        close();
    }

    // The marks of the files that are to be replaced.
    function setOverwriteChecked(index, value) {
        var list = overwriteChecked.slice();
        list[index] = value === true;
        overwriteChecked = list;
    }

    function allOverwriteChecked() {
        if (overwriteChecked.length === 0)
            return false;
        for (var i = 0; i < overwriteChecked.length; i++) {
            if (overwriteChecked[i] !== true)
                return false;
        }
        return true;
    }

    function toggleAllOverwrite() {
        var value = !allOverwriteChecked();
        var list = [];
        for (var i = 0; i < overwriteConflicts.length; i++)
            list.push(value);
        overwriteChecked = list;
    }

    function chosenOverwriteTargets() {
        var paths = [];
        for (var i = 0; i < overwriteConflicts.length; i++) {
            if (overwriteChecked[i] === true)
                paths.push(overwriteConflicts[i]);
        }
        return paths;
    }

    // The questions the windows ask -------------------------------------------
    // The windows use these, so that the dialogs can live in more than one
    // window, the window of the photo viewer for example.

    // The lines of the window of the details. Everything that is not known
    // is left out, so that the window tells only what is true of the entry.
    function detailsRows() {
        var rows = [];
        if (!target)
            return rows;
        var e = target;
        function add(label, value) {
            if (value === undefined || value === null || value === "")
                return;
            rows.push({ "label": label, "value": String(value) });
        }
        var kind = I18n.t("column.file");
        if (e.dir)
            kind = I18n.t("column.folder");
        else if (e.ext)
            kind = String(e.ext).toUpperCase();
        add(I18n.t("column.type"), kind);
        if (e.dir) {
            // The size of a folder is the size of everything in it, the
            // helper walks through it while the window is open.
            if (detailsLoading)
                add(I18n.t("column.size"), I18n.t("detail.counting"));
            else if (detailsUsage)
                add(I18n.t("column.size"), Format.size(detailsUsage.size));
            else if (detailsError.length > 0)
                add(I18n.t("column.size"), "—");
            else
                add(I18n.t("column.size"), Format.size(e.size));
            if (detailsUsage)
                add(I18n.t("detail.contents"),
                    I18n.t(detailsUsage.files === 1 ? "status.file" : "status.files", detailsUsage.files)
                    + ", "
                    + I18n.t(detailsUsage.folders === 1 ? "status.folder" : "status.folders", detailsUsage.folders));
        } else {
            add(I18n.t("column.size"), Format.size(e.size));
        }
        add(I18n.t("column.location"), detailsParentOf(e.path));
        if (e.width && e.height)
            add(I18n.t("column.dimensions"), e.width + " × " + e.height);
        if (e.duration)
            add(I18n.t("column.duration"), Format.duration(e.duration));
        if (e.bitrate)
            add(I18n.t("column.bitrate"), Format.bitrate(e.bitrate));
        add(I18n.t("column.modified"), Format.dateTime(e.mtime));
        add(I18n.t("column.created"), Format.dateTime(e.ctime));
        add(I18n.t("column.permissions"), e.mode);
        if (e.link && e.target)
            add(I18n.t("info.target"), e.target);
        return rows;
    }

    // The folder that holds the entry.
    function detailsParentOf(path) {
        var text = String(path || "");
        var cut = text.lastIndexOf("/");
        if (cut <= 0)
            return "/";
        return text.substring(0, cut);
    }

    // The details of a file or a folder are asked for.
    function showDetails(entry) {
        if (!entry)
            return;
        target = entry;
        detailsUsage = null;
        detailsLoading = !!entry.dir;
        detailsError = "";
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "details";
        var question = ++detailsQuestion;
        if (!entry.dir)
            return;
        Helper.execUsage(["usage", entry.path], function (res) {
            // The window may have been closed or another entry may be shown
            // when the walk through the folder is over.
            if (question !== detailsQuestion || dialogs.type !== "details")
                return;
            detailsLoading = false;
            if (res && res.ok === true) {
                detailsUsage = {
                    "files": res.files,
                    "folders": res.folders,
                    "size": res.size
                };
            } else {
                detailsError = res && res.error ? res.error : "unknown error";
            }
        });
    }

    // The name of a file is asked for.
    function showRename(entry) {
        if (!entry)
            return;
        target = entry;
        inputValue = entry.name;
        var parts = dialogs.splitName(entry.name);
        nameValue = parts.name;
        extValue = parts.ext;
        // The name and the ending stand in two fields, each of them gets
        // its own piece of the name.
        nameInput.setValue(parts.name);
        extInput.setValue(parts.ext);
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "rename";
    }

    // The place the files are moved to is asked for.
    function showMove(paths) {
        if (!paths || paths.length === 0)
            return;
        transferPaths = paths.slice();
        inputValue = Fs.path;
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "move";
    }

    // The place the files are copied to is asked for.
    function showCopy(paths) {
        if (!paths || paths.length === 0)
            return;
        transferPaths = paths.slice();
        inputValue = Fs.path;
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "copy";
    }

    // The question whether the files are to be thrown away is asked.
    function showDelete(paths) {
        if (!paths || paths.length === 0)
            return;
        deletePaths = paths.slice();
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "delete";
    }

    function showOverwrite(operation, paths, destination, conflicts, origin) {
        overwriteOperation = operation;
        overwriteOrigin = origin || "";
        overwritePaths = paths;
        overwriteDestination = destination;
        overwriteConflicts = conflicts;
        var marks = [];
        for (var i = 0; i < conflicts.length; i++)
            marks.push(true);
        overwriteChecked = marks;
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "overwrite";
    }

    function showOpenWith(entry) {
        // The whole selection is opened when the file of the menu is part of
        // it, otherwise only that file.
        var paths = [];
        if (Fs.selected.length > 0 && Fs.isSelected(entry.path))
            paths = Fs.selected;
        else
            paths = [entry.path];
        openWithPaths = paths;
        openWithApp = null;
        openWithSearch = "";
        appSearchInput.setValue("");
        target = entry;
        // A fault of an earlier dialog is not shown in this one.
        nameError = "";
        type = "openwith";
        System.loadApplications(entry.path);
    }

    // The applications of the list that match the text of the field.
    function filteredApps() {
        var list = System.applications || [];
        var needle = openWithSearch.trim().toLowerCase();
        if (needle.length === 0)
            return list;
        var result = [];
        for (var i = 0; i < list.length; i++) {
            var app = list[i];
            if (app && app.name && app.name.toLowerCase().indexOf(needle) !== -1)
                result.push(app);
        }
        return result;
    }

    // The application that opens this kind of file by default is picked as
    // soon as the list of the applications is known. When the desktop does
    // not name a default for the kind of the file, the first application
    // that can open it is used, so that the button always opens the file.
    function selectDefaultApp() {
        var list = System.applications || [];
        if (openWithApp || list.length === 0)
            return;
        var i;
        if (System.defaultApplication) {
            for (i = 0; i < list.length; i++) {
                if (list[i] && list[i].id === System.defaultApplication) {
                    openWithApp = list[i];
                    return;
                }
            }
        }
        for (i = 0; i < list.length; i++) {
            if (list[i] && list[i].match) {
                openWithApp = list[i];
                return;
            }
        }
        openWithApp = list[0];
    }

    // The formats of the archives that can hold a password. The tar tools
    // of the system have no password of their own.
    function canEncrypt() {
        return compressFormat === "zip" || compressFormat === "7z"
            || compressFormat === "rar";
    }

    // The ending that tells what an archive is, told by the kind of it.
    function archiveExtension(format) {
        if (format === "tar.gz") return ".tar.gz";
        if (format === "tar.bz2") return ".tar.bz2";
        if (format === "tar.xz") return ".tar.xz";
        if (format === "7z") return ".7z";
        if (format === "rar") return ".rar";
        if (format === "tar") return ".tar";
        return ".zip";
    }

    // The endings that are known, they are taken off the name of an
    // archive before the ending of the new kind is put on it.
    function archiveEndings() {
        return [".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".txz",
                ".zip", ".tar", ".7z", ".rar"];
    }

    // The name of the folder a path stands in: the default name of an
    // archive made of many files and folders. At the root there is no
    // folder name, so "archive" stays as the last resort.
    function parentDirName(path) {
        var clean = String(path ? path : "").replace(/\/+$/, "");
        var name = Fs.splitPath(Fs.parentDirOf(clean)).name;
        return name.length > 0 ? name : "archive";
    }

    // The name of a file without the ending that tells what it is.
    function archiveBaseName(path) {
        var name = path.substring(path.lastIndexOf("/") + 1);
        var endings = archiveEndings();
        for (var i = 0; i < endings.length; i++) {
            var k = endings[i];
            if (name.length > k.length && name.slice(-k.length).toLowerCase() === k)
                return name.slice(0, name.length - k.length);
        }
        // A file that is not an archive keeps the name it has, only the
        // ending of the file is taken off.
        var dot = name.lastIndexOf(".");
        if (dot > 0)
            return name.slice(0, dot);
        return name.length > 0 ? name : parentDirName(path);
    }

    // The files are packed. It says whether the work has begun: a name that
    // was refused keeps the dialog open.
    function acceptCompress() {
        var name = compressNameInput.text.trim();
        if (name.length === 0) {
            nameError = I18n.t("dialog.badName");
            return false;
        }
        if (name.indexOf("/") !== -1) {
            nameError = I18n.t("dialog.badName");
            return false;
        }
        var locText = compressLocation.trim();
        var loc = locText.length > 0 ? compressPathInput.normalized(locText) : Fs.path;
        var targetPath = Fs.joinPath(loc, name);
        // Strip any known archive extension before adding the new one.
        var known = archiveEndings();
        for (var i = 0; i < known.length; i++) {
            var k = known[i];
            if (targetPath.length > k.length && targetPath.slice(-k.length).toLowerCase() === k) {
                targetPath = targetPath.slice(0, targetPath.length - k.length);
                break;
            }
        }
        // Add extension if missing.
        var ext = archiveExtension(compressFormat);
        if (!targetPath.toLowerCase().endsWith(ext.toLowerCase()))
            targetPath = targetPath + ext;
        var sources = compressSources ? compressSources.slice() : [];
        if (sources.length === 0) {
            nameError = I18n.t("dialog.badName");
            return false;
        }
        // An archive made over a file that is already there replaces it.
        // That is asked before anything is packed, with the file named.
        var question = ++compressQuestion;
        Helper.exec(["stat", targetPath], function (res) {
            if (question !== dialogs.compressQuestion || dialogs.type !== "compress")
                return;
            if (res && res.ok) {
                dialogs.pendingCompressTarget = targetPath;
                dialogs.pendingCompressSources = sources.slice();
                dialogs.type = "compress-overwrite";
            } else {
                dialogs.startCompress(targetPath, sources, question);
                dialogs.close();
            }
        }, true);
        // The dialog stays open while the helper answers; the answer
        // either closes it or turns it into the question above.
        return false;
    }

    // The packing itself, begun once the name is free or the replacing of
    // what is there has been agreed to.
    function startCompress(targetPath, sources, question) {
        Fs.progressOperation = I18n.t("progress.compressing");
        Fs.progressCurrent = 0;
        Fs.progressTotal = 1;
        Fs.resetProgressItem();
        Fs.progressKind = "compress";
        // Where the first thing packed stands, and the folder the archive
        // is made in: the same words every other picture carries.
        Fs.progressSourceDir = Fs.parentDirOf(sources[0]);
        Fs.progressDestination = Fs.parentDirOf(targetPath);
        Fs.progressItemName = Fs.splitPath(sources[0]).name;
        Fs.progressActive = true;
        var password = canEncrypt() ? compressPassword : "";
        Helper.execLong(["compress", compressFormat, targetPath].concat(sources), function (res) {
            Fs.progressActive = false;
            Fs.resetProgressItem();
            if (res && res.ok) {
                toast.show(I18n.t("menu.compressed"));
                Fs.refresh();
            } else {
                toast.show(I18n.t("menu.compressFailed") + ": " + (res && res.error ? res.error : "unknown error"));
            }
            // Only the compress question itself may be closed by the
            // finished packing; a dialog opened since stays open.
            if (question === dialogs.compressQuestion
                    && (dialogs.type === "compress" || dialogs.type === "compress-overwrite"))
                dialogs.close();
        }, false, password || "\n");
        return true;
    }

    // An archive that is locked waits for its password. The work stands
    // still until the question is answered or let go.
    function showPassword(origin) {
        passwordOrigin = origin || "main";
        var job = Archive.passwordJobs[passwordOrigin];
        nameError = job && job.passwordFailed
            ? I18n.t("dialog.passwordWrong") : "";
        type = "password";
        passwordInput.setValue("");
        Qt.callLater(function () { passwordInput.focusInput(); });
    }

    // A file or folder that refuses the normal rights waits for the
    // administrator password. The work stands still until the question
    // is answered or let go.
    function showSudo(label) {
        sudoLabel = label || "";
        nameError = Helper.sudoAuthFailed ? I18n.t("dialog.sudoWrong") : "";
        type = "sudo";
        sudoInput.setValue("");
        Qt.callLater(function () { sudoInput.focusInput(); });
    }

    // The first-run question: make Batik the default program of the
    // kinds of files it opens itself. Everything is picked, and the
    // question is not asked again unless the user takes that mark away
    // and lets the window go.
    function showDefaults() {
        defaultsFiles = true;
        defaultsPhoto = true;
        defaultsVideo = true;
        defaultsArchive = true;
        defaultsDontShow = true;
        nameError = "";
        type = "defaults";
    }

    // Write the picked defaults into the mime information of the
    // desktop. A kind whose launcher entry is not installed is skipped
    // by the helper with a refusal the user does not need to see.
    function applyDefaults() {
        if (defaultsFiles)
            Helper.exec(["setdefault-mimes", "batik.desktop",
                         "inode/directory"], function () {}, true);
        if (defaultsPhoto)
            Helper.exec(["setdefault-mimes", "batik-photo-viewer.desktop",
                         "image/jpeg", "image/png", "image/gif", "image/webp",
                         "image/svg+xml", "image/bmp", "image/x-icon",
                         "image/avif", "image/tiff"], function () {}, true);
        if (defaultsVideo)
            Helper.exec(["setdefault-mimes", "batik-video-player.desktop",
                         "video/mp4", "video/x-matroska", "video/webm",
                         "video/x-msvideo", "video/quicktime", "video/mpeg",
                         "video/ogg"], function () {}, true);
        if (defaultsArchive)
            Helper.exec(["setdefault-mimes", "batik-archive.desktop",
                         "application/zip", "application/x-7z-compressed",
                         "application/x-tar", "application/gzip",
                         "application/x-bzip2", "application/x-xz",
                         "application/zstd"], function () {}, true);
    }

    function showCompress(entry) {
        target = entry;
        // The whole selection is packed when the file of the menu is part
        // of it, otherwise only that file.
        var paths = [];
        if (entry && Fs.selected.length > 0 && Fs.isSelected(entry.path))
            paths = Fs.selected.slice();
        else if (entry)
            paths = [entry.path];
        compressSources = paths;
        // The archive of one file or folder is named after it, the
        // archive of many is named after the folder they stand in.
        var base = paths.length === 1 ? archiveBaseName(paths[0])
            : paths.length > 1 ? parentDirName(paths[0])
            : Fs.splitPath(Fs.path).name;
        compressFormat = "zip";
        // The ending of the archive comes from the format, so the name holds
        // only the name of the archive.
        compressName = base;
        compressLocation = Fs.path;
        compressPassword = "";
        compressPasswordInput.setValue("");
        nameError = "";
        type = "compress";
    }
}
