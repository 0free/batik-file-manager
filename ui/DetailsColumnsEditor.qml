import QtQuick
import QtQuick.Controls
import "../lib"

Rectangle {
    id: editor

    property bool open: false
    property string scope: "all"
    width: Math.min(Config.settingsPanelWidth, parent ? parent.width : Config.settingsPanelWidth)
    height: parent ? parent.height : 0
    color: Theme.bgAlt
    z: 850
    visible: editor.open

    transform: Translate {
        x: editor.open ? 0 : (I18n.rtl ? -editor.width : editor.width)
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
        scope = Config.filters && Config.filters.length === 1 ? Config.filters[0] : "all";
        open = true;
    }

    function close() {
        open = false;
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
            anchors.right: I18n.rtl ? parent.right : closeButton.left
            anchors.rightMargin: I18n.rtl ? 14 : 8
            anchors.verticalCenter: parent.verticalCenter
            text: I18n.t("settings.detailColumns")
            color: Theme.text
            font.pixelSize: Theme.fontSize + 2
            font.bold: true
            elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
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
            onClicked: editor.close()
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Theme.borderSoft
        }
    }

    // Escape closes the panel.
    Keys.onEscapePressed: editor.close()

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

            AppSelect {
                id: scopeSelect
                width: body.width
                height: 30
                model: Config.detailColumnScopeOptions()
                currentValue: editor.scope
                onActivated: (value) => editor.scope = value
            }

            Text {
                width: body.width
                text: I18n.t("settings.detailColumnsHint")
                color: Theme.textDim
                font.pixelSize: Theme.fontSizeSmall
                wrapMode: Text.Wrap
            }

            Column {
                id: columnList
                width: body.width
                spacing: 6

                Repeater {
                    model: Config.detailColumnCatalog

                    delegate: AppSwitch {
                        required property var modelData
                        width: columnList.width
                        label: I18n.t(modelData.label)
                        checked: Config.detailColumnVisible(modelData.key, editor.scope)
                        onToggled: (value) => Config.setDetailColumnVisibleForScope(
                            editor.scope, modelData.key, value)
                    }
                }
            }
        }

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
        }
    }
}
