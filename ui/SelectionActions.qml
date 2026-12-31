import QtQuick
import "../lib"

// The work that is at hand for the files and folders that are picked out: a
// small strip of icons that floats over the view, so that a file can be
// copied, pasted, cut, renamed or deleted without opening the menu or
// remembering the keys. It shows itself as soon as something is picked out
// and goes away again when the selection is empty.
Item {
    id: actions

    // The dialogs of the window. The rename and delete buttons ask through
    // them, the same as the menu and the keys of the window.
    property var dialogsHost: null

    // The size of the buttons follows the toolbar, so that the strip does not
    // look foreign next to the other icons of the window.
    readonly property int buttonSize: Math.max(24, Theme.toolbarIconSize)
    readonly property int padding: Math.max(3, Math.round(Theme.spacing * 0.5))
    readonly property int gap: Math.max(0, Math.round(Theme.spacing * 0.25))

    width: background.width
    height: background.height
    transformOrigin: Item.Bottom
    opacity: Fs.selectedCount > 0 ? 1 : 0
    scale: Fs.selectedCount > 0 ? 1 : 0.96
    visible: opacity > 0
    enabled: Fs.selectedCount > 0

    Behavior on opacity {
        NumberAnimation {
            duration: 110
        }
    }

    Behavior on scale {
        NumberAnimation {
            duration: 110
            easing.type: Easing.OutCubic
        }
    }

    // The strip is a floating layer: a soft shadow under it lifts it from the
    // files that lie behind it.
    Repeater {
        model: 3
        delegate: Rectangle {
            required property int index
            anchors.fill: background
            anchors.margins: -index
            radius: Theme.radius + index
            color: Qt.rgba(0, 0, 0, 0.09)
            z: -1
        }
    }

    Rectangle {
        id: background
        width: buttons.implicitWidth + actions.padding * 2
        height: buttons.implicitHeight + actions.padding * 2
        radius: Theme.radius
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
    }

    Row {
        id: buttons
        anchors.centerIn: background
        spacing: actions.gap
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

        AppButton {
            buttonSize: actions.buttonSize
            icon: "copy"
            mirrorIcon: false
            tooltip: I18n.t("address.copy")
            onClicked: Fs.copySelection()
        }

        AppButton {
            buttonSize: actions.buttonSize
            icon: "paste"
            mirrorIcon: false
            tooltip: I18n.t("address.paste")
            onClicked: Fs.paste()
        }

        AppButton {
            buttonSize: actions.buttonSize
            icon: "cut"
            mirrorIcon: false
            tooltip: I18n.t("address.cut")
            onClicked: Fs.cutSelection()
        }

        // A name belongs to one file: the button asks for one file only.
        AppButton {
            buttonSize: actions.buttonSize
            icon: "pencil"
            mirrorIcon: false
            tooltip: I18n.t("dialog.rename")
            enabled: Fs.selectedCount === 1
            onClicked: {
                var list = Fs.selectedEntries();
                if (list.length === 1 && actions.dialogsHost)
                    actions.dialogsHost.showRename(list[0]);
            }
        }

        AppButton {
            buttonSize: actions.buttonSize
            icon: "trash"
            mirrorIcon: false
            tooltip: I18n.t("dialog.delete")
            onClicked: {
                if (actions.dialogsHost)
                    actions.dialogsHost.showDelete(Fs.selected.slice());
            }
        }
    }
}
