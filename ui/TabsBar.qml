import QtQuick
import "../lib"

// The tabs of the open folders. They stand in the title bar. A row of tabs
// that would be narrower than the least width is shared between two rows.
Item {
    id: bar

    signal tabSelected(int index)
    signal tabCloseRequested(int index)
    signal addRequested()

    // The least width a tab keeps before the tabs are put in two rows.
    readonly property int minTabWidth: 120
    readonly property int addSize: 32
    readonly property int tabHeight: Math.round(Theme.toolbarSize * 0.72)
    readonly property int rowGap: 4
    readonly property int rowStride: tabHeight + rowGap
    readonly property int tabCount: Config.openTabs.length

    // The number of tabs that stand beside each other. They stay in one
    // row while every tab can be as wide as the least width. Otherwise
    // they are dealt into two rows.
    readonly property int columns: {
        if (tabCount <= 0)
            return 1;
        var oneRow = tabCount * (minTabWidth + Config.tabsSpacing) + addSize + 8;
        if (oneRow <= width)
            return tabCount;
        return Math.ceil(tabCount / 2);
    }
    readonly property int rows: tabCount > columns ? 2 : 1
    // The width of one place in the row. The button that adds a tab takes
    // its own place after the last tab.
    readonly property real cellWidth: {
        var room = Math.max(1, width - addSize - 8
            - columns * Config.tabsSpacing);
        return Math.min(164, room / columns);
    }
    readonly property int tabStride: Math.round(cellWidth + Config.tabsSpacing)
    // The rows are put in the middle of the bar, also when there are two.
    readonly property real contentTop: Math.round(
        (height - rows * tabHeight - (rows - 1) * rowGap) / 2)
    readonly property int lastIndex: tabCount - 1
    readonly property int addColumn: tabCount > 0 ? lastIndex % columns + 1 : 0
    readonly property int addRow: tabCount > 0 ? Math.floor(lastIndex / columns) : 0

    implicitHeight: rows === 2 ? tabHeight * 2 + rowGap + 4 : Theme.toolbarSize

    Item {
        id: tabRow
        width: bar.width
        height: bar.height
        clip: true

        Repeater {
            model: Config.openTabs

            delegate: Rectangle {
                id: tab
                required property var modelData
                required property int index

                property real dragOffsetX: 0
                property real dragOffsetY: 0
                readonly property bool active: index === Config.activeTabIndex
                // While Alt is held, the first ten tabs carry the number
                // of the key that switches to them where the close button
                // stands. Tabs past the tenth have no key and keep theirs.
                readonly property bool showNumber: Fs.altKeyHeld && index < 10
                readonly property string numberKey: index === 9 ? "0" : String(index + 1)
                readonly property bool endShown: closeButton.visible || numberBubble.visible
                readonly property int column: index % bar.columns
                readonly property int row: Math.floor(index / bar.columns)

                x: (I18n.rtl
                    ? tabRow.width - (column + 1) * bar.tabStride
                    : column * bar.tabStride) + dragOffsetX
                y: bar.contentTop + row * bar.rowStride + dragOffsetY
                width: Math.max(1, bar.cellWidth - 3)
                height: bar.tabHeight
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
                    anchors.leftMargin: I18n.rtl && tab.endShown ? closeButton.width + 6 : 10
                    anchors.right: parent.right
                    anchors.rightMargin: !I18n.rtl && tab.endShown ? closeButton.width + 6 : 10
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
                    anchors.leftMargin: I18n.rtl && tab.endShown ? closeButton.width + 6 : 0
                    anchors.rightMargin: !I18n.rtl && tab.endShown ? closeButton.width + 6 : 0
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    z: 1
                    onClicked: bar.tabSelected(tab.index)
                }

                DragHandler {
                    id: dragHandler
                    target: null
                    onTranslationChanged: {
                        if (active) {
                            tab.dragOffsetX = translation.x;
                            tab.dragOffsetY = translation.y;
                        }
                    }
                    onActiveChanged: {
                        if (!active) {
                            var moved = Math.abs(tab.dragOffsetX) > 24
                                || (bar.rows === 2 && Math.abs(tab.dragOffsetY) > 24);
                            if (moved) {
                                var column = tab.column
                                    + (I18n.rtl ? -1 : 1)
                                        * Math.round(tab.dragOffsetX / bar.tabStride);
                                var row = tab.row
                                    + Math.round(tab.dragOffsetY / bar.rowStride);
                                column = Math.max(0, Math.min(bar.columns - 1, column));
                                row = Math.max(0, Math.min(bar.rows - 1, row));
                                var destination = Math.min(Config.openTabs.length - 1,
                                    row * bar.columns + column);
                                Config.moveTab(index, destination);
                            }
                            tab.dragOffsetX = 0;
                            tab.dragOffsetY = 0;
                        }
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
                    closeButton: true
                    tooltip: I18n.t("tabs.close")
                    visible: Config.openTabs.length > 1 && !tab.showNumber
                    z: 3
                    onClicked: bar.tabCloseRequested(tab.index)
                }

                // The key that switches to this tab, while Alt is held.
                // It stands where the close button stands; pressing the
                // number key does the switching, and so does clicking it.
                Rectangle {
                    id: numberBubble
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.leftMargin: 4
                    anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    width: tab.height * 0.75
                    height: tab.height * 0.75
                    radius: width / 2
                    color: Theme.accent
                    visible: tab.showNumber
                    z: 2

                    Text {
                        anchors.centerIn: parent
                        text: tab.numberKey
                        color: Theme.accentText
                        font.pixelSize: Theme.fontSizeSmall
                        font.bold: true
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bar.tabSelected(tab.index)
                    }
                }
            }
        }

        AppButton {
            id: addButton
            x: I18n.rtl
                ? tabRow.width - bar.addColumn * bar.tabStride - width - 4
                : bar.addColumn * bar.tabStride + 4
            y: bar.contentTop + bar.addRow * bar.rowStride + (bar.tabHeight - height) / 2
            width: bar.addSize
            height: bar.addSize
            buttonSize: Math.round(bar.addSize * 0.72)
            icon: "plus"
            tooltip: I18n.t("tabs.add")
            enabled: Config.openTabs.length < Config.maxTabs
            onClicked: bar.addRequested()
        }
    }
}
