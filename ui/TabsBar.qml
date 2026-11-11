import QtQuick
import "../lib"

// The tabs of the open folders. They stand in the title bar.
Item {
    id: bar

    signal tabSelected(int index)
    signal tabCloseRequested(int index)
    signal addRequested()

    implicitHeight: Theme.toolbarSize

    // Horizontal distance between the left edges of two tabs.
    readonly property int tabStride: 164 + Config.tabsSpacing

    function ensureActiveTabVisible() {
        if (Config.openTabs.length === 0 || scroller.width <= 0)
            return;
        var index = Math.max(0, Math.min(Config.activeTabIndex, Config.openTabs.length - 1));
        var tabLeft = I18n.rtl
            ? tabRow.width - (index + 1) * bar.tabStride
            : index * bar.tabStride;
        var extraBefore = I18n.rtl && index === Config.openTabs.length - 1 ? 32 : 0;
        var extraAfter = !I18n.rtl && index === Config.openTabs.length - 1 ? 32 : 0;
        var nextX = scroller.contentX;
        if (tabLeft - extraBefore < nextX)
            nextX = tabLeft - extraBefore;
        else if (tabLeft + bar.tabStride + extraAfter > nextX + scroller.width)
            nextX = tabLeft + bar.tabStride + extraAfter - scroller.width;
        scroller.contentX = Math.max(0, Math.min(scroller.contentWidth - scroller.width, nextX));
    }

    Connections {
        target: Config
        function onActiveTabIndexChanged() { Qt.callLater(bar.ensureActiveTabVisible); }
        function onOpenTabsChanged() { Qt.callLater(bar.ensureActiveTabVisible); }
    }

    Flickable {
        id: scroller
        x: 0
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: bar.width
        contentWidth: tabRow.width
        contentHeight: height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Component.onCompleted: Qt.callLater(bar.ensureActiveTabVisible)
        onWidthChanged: Qt.callLater(bar.ensureActiveTabVisible)

        Item {
            id: tabRow
            width: Math.max(scroller.width, Config.openTabs.length * bar.tabStride + 32)
            height: scroller.height

            Repeater {
                model: Config.openTabs

                delegate: Rectangle {
                    id: tab
                    required property var modelData
                    required property int index

                    property real dragOffset: 0
                    readonly property bool active: index === Config.activeTabIndex
                    readonly property int tabWidth: 164

                    x: I18n.rtl ? (tabRow.width - (index + 1) * bar.tabStride + dragOffset) : (index * bar.tabStride + dragOffset)
                    anchors.verticalCenter: parent.verticalCenter
                    width: tabWidth - 3
                    height: Math.round(Theme.toolbarSize * 0.72)
                    radius: Theme.radiusSmall
                    // Every tab is a box. The active one is filled and has
                    // the accent colour, the other ones are dimmer and get
                    // brighter when the pointer is over them.
                    color: active ? Theme.surface
                        : (tabMouse.containsMouse ? Theme.surfaceHover : Theme.surfaceAlt)
                    border.width: 1
                    border.color: active ? Theme.accent : Theme.border

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: I18n.rtl && closeButton.visible ? closeButton.width + 6 : 10
                        anchors.right: parent.right
                        anchors.rightMargin: !I18n.rtl && closeButton.visible ? closeButton.width + 6 : 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: Config.tabLabel(tab.modelData)
                        color: tab.active ? Theme.text : Theme.textDim
                        font.pixelSize: Theme.fontSizeSmall
                        font.bold: tab.active
                        elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                        horizontalAlignment: I18n.rtl ? Text.AlignRight : Text.AlignLeft
                    }

                    MouseArea {
                        id: tabMouse
                        anchors.fill: parent
                        anchors.leftMargin: I18n.rtl && closeButton.visible ? closeButton.width + 6 : 0
                        anchors.rightMargin: !I18n.rtl && closeButton.visible ? closeButton.width + 6 : 0
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        z: 1
                        onClicked: bar.tabSelected(tab.index)
                    }

                    DragHandler {
                        id: dragHandler
                        target: null
                        onTranslationChanged: {
                            if (active)
                                tab.dragOffset = translation.x;
                        }
                        onActiveChanged: {
                            if (!active && Math.abs(tab.dragOffset) > 24) {
                                var destination = Math.max(0, Math.min(Config.openTabs.length - 1,
                                    Math.round(index + (I18n.rtl ? -tab.dragOffset : tab.dragOffset) / bar.tabStride)));
                                Config.moveTab(index, destination);
                            }
                            if (!active)
                                tab.dragOffset = 0;
                        }
                    }

                    AppButton {
                        id: closeButton
                        anchors.left: I18n.rtl ? parent.left : undefined
                        anchors.right: I18n.rtl ? undefined : parent.right
                        anchors.leftMargin: 4
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: tab.height * 0.75
                        height: tab.height * 0.75
                        buttonSize: tab.height * 0.65
                        icon: "close"
                        tooltip: I18n.t("tabs.close")
                        visible: Config.openTabs.length > 1
                        z: 3
                        onClicked: bar.tabCloseRequested(tab.index)
                    }
                }
            }

            AppButton {
                id: addButton
                x: I18n.rtl
                    ? tabRow.width - Config.openTabs.length * bar.tabStride - width - 4
                    : Config.openTabs.length * bar.tabStride + 4
                anchors.verticalCenter: parent.verticalCenter
                width: bar.height
                height: bar.height
                buttonSize: Math.round(bar.height * 0.72)
                icon: "plus"
                tooltip: I18n.t("tabs.add")
                enabled: Config.openTabs.length < Config.maxTabs
                onClicked: bar.addRequested()
            }
        }
    }
}
