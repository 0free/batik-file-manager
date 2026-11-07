import QtQuick
import "../lib"

// The tabs of the open folders. They stand in the title bar.
Item {
    id: bar

    signal tabSelected(int index)
    signal tabCloseRequested(int index)
    signal addRequested()

    implicitHeight: 34

    function ensureActiveTabVisible() {
        if (Config.openTabs.length === 0 || scroller.width <= 0)
            return;
        var index = Math.max(0, Math.min(Config.activeTabIndex, Config.openTabs.length - 1));
        var tabLeft = I18n.rtl
            ? tabRow.width - (index + 1) * 164
            : index * 164;
        var extraBefore = I18n.rtl && index === Config.openTabs.length - 1 ? 32 : 0;
        var extraAfter = !I18n.rtl && index === Config.openTabs.length - 1 ? 32 : 0;
        var nextX = scroller.contentX;
        if (tabLeft - extraBefore < nextX)
            nextX = tabLeft - extraBefore;
        else if (tabLeft + 164 + extraAfter > nextX + scroller.width)
            nextX = tabLeft + 164 + extraAfter - scroller.width;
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
            width: Math.max(scroller.width, Config.openTabs.length * 164 + 32)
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

                    x: I18n.rtl ? (tabRow.width - (index + 1) * tabWidth + dragOffset) : (index * tabWidth + dragOffset)
                    y: 3
                    width: tabWidth - 3
                    height: 28
                    radius: Theme.radiusSmall
                    color: active ? Theme.surface : (tabMouse.containsMouse ? Theme.surfaceHover : "transparent")
                    border.width: active ? 1 : 0
                    border.color: Theme.border

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: I18n.rtl && closeButton.visible ? 30 : 10
                        anchors.right: parent.right
                        anchors.rightMargin: !I18n.rtl && closeButton.visible ? 30 : 8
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
                        anchors.leftMargin: I18n.rtl && closeButton.visible ? 30 : 0
                        anchors.rightMargin: !I18n.rtl && closeButton.visible ? 30 : 0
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
                                    Math.round(index + (I18n.rtl ? -tab.dragOffset : tab.dragOffset) / tab.tabWidth)));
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
                        anchors.leftMargin: 2
                        anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24
                        height: 24
                        buttonSize: 22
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
                    ? tabRow.width - Config.openTabs.length * 164 - width - 4
                    : Config.openTabs.length * 164 + 4
                anchors.verticalCenter: parent.verticalCenter
                width: 28
                height: 28
                buttonSize: 26
                icon: "plus"
                tooltip: I18n.t("tabs.add")
                enabled: Config.openTabs.length < Config.maxTabs
                onClicked: bar.addRequested()
            }
        }
    }
}
