import QtQuick
import "../lib"

// Custom title bar: the tabs of the open folders, the editable button
// strip and the window controls. The mark of the app stands in the status
// bar at the bottom.
Item {
    id: bar

    signal closeRequested()

    // The box of the gathered buttons counts as an open menu as well.
    readonly property bool menuOpen: strip.menuOpen

    function closeMenus() {
        strip.closeMenus();
        strip.boxOpen = false;
    }

    // The bar grows when the tabs need a second row.
    implicitHeight: Math.max(34, Theme.toolbarSize, tabs.implicitHeight)

    Rectangle {
        anchors.fill: parent
        color: Theme.bgAlt
    }

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Theme.borderSoft
    }

    // Drag area: covers the whole title bar so the window can be moved
    // from anywhere.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        onPressed: window.startSystemMove()
    }

    // Window close button: the top-left corner in left-to-right languages,
    // mirrored to the top-right in right-to-left ones.
    AppButton {
        id: windowClose
        anchors.left: I18n.rtl ? undefined : parent.left
        anchors.right: I18n.rtl ? parent.right : undefined
        anchors.leftMargin: I18n.rtl ? 0 : Theme.spacingSmall
        anchors.rightMargin: I18n.rtl ? Theme.spacingSmall : 0
        anchors.verticalCenter: parent.verticalCenter
        icon: "close"
        closeButton: true
        mirrorIcon: false
        tooltip: I18n.t("window.close")
        buttonSize: 28
        onClicked: bar.closeRequested()
    }

    // TabsBar ---------------------------------------------------------------
    TabsBar {
        id: tabs
        anchors.left: I18n.rtl ? undefined : windowClose.right
        anchors.right: I18n.rtl ? windowClose.left : undefined
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        anchors.verticalCenter: parent.verticalCenter
        height: implicitHeight
        width: I18n.rtl
            ? Math.max(0, parent.width - Theme.spacingSmall - windowClose.width - 4
                - (strip.visible ? strip.x + strip.width + 8 : controls.x + controls.width + 8))
            : Math.max(0, (strip.visible ? strip.x : controls.x) - 8
                - windowClose.width - Theme.spacingSmall - 4)
        onTabSelected: (index) => window.activateTab(index)
        onTabCloseRequested: (index) => window.closeTab(index)
        onAddRequested: window.addTab()
    }

    // Button strip ----------------------------------------------------------
    Toolbar {
        id: strip
        anchors.left: I18n.rtl ? controls.right : undefined
        anchors.right: I18n.rtl ? undefined : controls.left
        anchors.rightMargin: 8
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        height: parent.height
        width: contentWidth
        wanted: Config.toolbarPosition === "titlebar" || Config.toolbarPosition === "box"
        away: Config.toolbarAway
        collapsed: Config.toolbarPosition === "box"
    }

    // Controls --------------------------------------------------------------
    Row {
        id: controls
        anchors.right: I18n.rtl ? undefined : parent.right
        anchors.left: I18n.rtl ? parent.left : undefined
        anchors.rightMargin: I18n.rtl ? 0 : Theme.spacingSmall
        anchors.leftMargin: I18n.rtl ? Theme.spacingSmall : 0
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: false
        layoutDirection: I18n.rtl ? Qt.RightToLeft : Qt.LeftToRight

        Rectangle {
            width: 1
            height: 18
            color: Theme.borderSoft
        }

        AppButton {
            icon: "minus"
            tooltip: I18n.t("window.minimise")
            buttonSize: 28
            onClicked: window.minimized = true
        }

        AppButton {
            icon: "window"
            tooltip: I18n.t("window.maximise")
            buttonSize: 28
            onClicked: window.maximized = !window.maximized
        }
    }
}
