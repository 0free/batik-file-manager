import QtQuick
import "../lib"

Item {
    id: picker

    property bool twoBounds: false
    property int fromDate: 0
    property int toDate: 0
    property bool fromHasTime: false
    property bool toHasTime: false
    property string target: "from"
    property bool open: false
    property bool includeTime: false
    property int hour: 12
    property int minute: 0
    property int viewYear: new Date().getFullYear()
    property int viewMonth: new Date().getMonth()

    signal fromPicked(int value, bool hasTime)
    signal toPicked(int value, bool hasTime)

    readonly property int panelHeight: open ? 290 : 0
    implicitHeight: 32 + panelHeight
    z: open ? 900 : 0

    function currentValue(which) {
        return which === "from" ? fromDate : toDate;
    }

    function currentHasTime(which) {
        return which === "from" ? fromHasTime : toHasTime;
    }

    function showPicker(which) {
        if (open && target === which) {
            open = false;
            return;
        }
        target = which;
        var value = currentValue(which);
        var date = value ? new Date(value * 1000) : new Date();
        viewYear = date.getFullYear();
        viewMonth = date.getMonth();
        includeTime = currentHasTime(which);
        hour = date.getHours();
        minute = date.getMinutes();
        open = true;
    }

    function adjustMonth(delta) {
        var date = new Date(viewYear, viewMonth + delta, 1);
        viewYear = date.getFullYear();
        viewMonth = date.getMonth();
    }

    function calendarDays() {
        var first = new Date(viewYear, viewMonth, 1);
        var mondayOffset = (first.getDay() + 6) % 7;
        var start = new Date(viewYear, viewMonth, 1 - mondayOffset);
        var days = [];
        for (var i = 0; i < 42; i++)
            days.push(new Date(start.getFullYear(), start.getMonth(), start.getDate() + i));
        return days;
    }

    function commitDate(date) {
        var value = Math.floor(new Date(date.getFullYear(), date.getMonth(), date.getDate(),
            includeTime ? hour : 0, includeTime ? minute : 0, 0, 0).getTime() / 1000);
        if (target === "from")
            fromPicked(value, includeTime);
        else
            toPicked(value, includeTime);
    }

    function commitTime() {
        var value = currentValue(target);
        if (!value)
            return;
        var date = new Date(value * 1000);
        var updated = Math.floor(new Date(date.getFullYear(), date.getMonth(), date.getDate(),
            includeTime ? hour : 0, includeTime ? minute : 0, 0, 0).getTime() / 1000);
        if (target === "from")
            fromPicked(updated, includeTime);
        else
            toPicked(updated, includeTime);
    }

    function selectedDay(date) {
        var value = currentValue(target);
        if (!value)
            return false;
        var selected = new Date(value * 1000);
        return selected.getFullYear() === date.getFullYear()
            && selected.getMonth() === date.getMonth()
            && selected.getDate() === date.getDate();
    }

    Row {
        id: dateButtons
        anchors.left: parent.left
        anchors.right: parent.right
        height: 28
        spacing: 6
        LayoutMirroring.enabled: I18n.rtl

        Repeater {
            model: picker.twoBounds ? ["from", "to"] : ["from"]

            delegate: Rectangle {
                required property string modelData
                readonly property bool active: picker.target === modelData
                width: picker.twoBounds ? (dateButtons.width - dateButtons.spacing) / 2 : dateButtons.width
                height: 28
                radius: Theme.radiusSmall
                color: active ? Theme.surfaceHover : Theme.surface
                border.width: active && picker.open ? 1 : 0
                border.color: Theme.accent

                Text {
                    anchors.left: I18n.rtl ? calendarIcon.right : parent.left
                    anchors.right: I18n.rtl ? parent.right : calendarIcon.left
                    anchors.leftMargin: I18n.rtl ? 4 : 8
                    anchors.rightMargin: I18n.rtl ? 8 : 4
                    anchors.verticalCenter: parent.verticalCenter
                    text: I18n.t(modelData === "from" ? "periods.from" : "periods.to") + ": "
                        + (picker.currentValue(modelData)
                            ? Config.formatDateTime(picker.currentValue(modelData), picker.currentHasTime(modelData))
                            : I18n.t("periods.pickDate"))
                    color: parent.active ? Theme.text : Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                    horizontalAlignment: I18n.alignment
                }

                Icon {
                    id: calendarIcon
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.leftMargin: I18n.rtl ? 6 : 0
                    anchors.rightMargin: I18n.rtl ? 0 : 6
                    anchors.verticalCenter: parent.verticalCenter
                    width: 16
                    height: 16
                    iconSize: 14
                    source: Icons.file("clock")
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: picker.showPicker(modelData)
                }
            }
        }
    }

    Rectangle {
        id: calendarPanel
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: dateButtons.bottom
        anchors.topMargin: 4
        height: picker.panelHeight
        visible: picker.open
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Column {
            anchors.fill: parent
            anchors.margins: 8
            spacing: 4

            Item {
                width: parent.width
                height: 28

                AppButton {
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.right: I18n.rtl ? parent.right : undefined
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 26
                    buttonSize: 24
                    icon: "back"
                    tooltip: I18n.t("periods.previousMonth")
                    onClicked: picker.adjustMonth(-1)
                }

                Text {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 34
                    anchors.rightMargin: 34
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: new Date(picker.viewYear, picker.viewMonth, 1).toLocaleDateString(I18n.localeName(), {
                        "month": "long", "year": "numeric"
                    })
                    color: Theme.text
                    font.pixelSize: Theme.fontSize
                    font.bold: true
                    elide: I18n.rtl ? Text.ElideLeft : Text.ElideRight
                }

                AppButton {
                    anchors.right: I18n.rtl ? undefined : parent.right
                    anchors.left: I18n.rtl ? parent.left : undefined
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28
                    height: 26
                    buttonSize: 24
                    icon: "chevright"
                    tooltip: I18n.t("periods.nextMonth")
                    onClicked: picker.adjustMonth(1)
                }
            }

            Row {
                width: parent.width
                height: 20
                LayoutMirroring.enabled: I18n.rtl
                Repeater {
                    model: [1, 2, 3, 4, 5, 6, 7]
                    delegate: Text {
                        required property int modelData
                        width: parent.width / 7
                        height: 20
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: I18n.locale().dayName(modelData, Locale.NarrowFormat)
                        color: Theme.textFaint
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }
            }

            Grid {
                width: parent.width
                height: 6 * 28
                columns: 7
                LayoutMirroring.enabled: I18n.rtl
                Repeater {
                    model: picker.calendarDays()
                    delegate: Rectangle {
                        required property int index
                        required property var modelData
                        width: parent.width / 7
                        height: 28
                        radius: Theme.radiusSmall
                        readonly property bool inMonth: modelData.getMonth() === picker.viewMonth
                        readonly property bool selected: picker.selectedDay(modelData)
                        color: selected ? Theme.accent : dayMouse.containsMouse ? Theme.surfaceHover : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: modelData.getDate()
                            color: parent.selected ? Theme.accentText : (parent.inMonth ? Theme.text : Theme.textFaint)
                            font.pixelSize: Theme.fontSizeSmall
                        }

                        MouseArea {
                            id: dayMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: picker.commitDate(modelData)
                        }
                    }
                }
            }

            Row {
                width: parent.width
                height: 38
                spacing: 6
                LayoutMirroring.enabled: I18n.rtl

                AppSwitch {
                    width: 110
                    height: 26
                    label: I18n.t("periods.includeTime")
                    checked: picker.includeTime
                    onToggled: (value) => {
                        picker.includeTime = value;
                        picker.commitTime();
                    }
                }

                Item { width: 1; height: 1 }

                AppButton {
                    width: 24
                    height: 24
                    buttonSize: 22
                    icon: "up"
                    enabled: picker.includeTime
                    onClicked: {
                        picker.hour = (picker.hour + 1) % 24;
                        picker.commitTime();
                    }
                }

                Text {
                    width: 24
                    height: 28
                    text: (picker.hour < 10 ? "0" : "") + picker.hour
                    color: picker.includeTime ? Theme.text : Theme.textFaint
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }

                AppButton {
                    width: 24
                    height: 24
                    buttonSize: 22
                    icon: "down"
                    enabled: picker.includeTime
                    onClicked: {
                        picker.hour = (picker.hour + 23) % 24;
                        picker.commitTime();
                    }
                }

                Text {
                    width: 8
                    height: 28
                    text: ":"
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }

                AppButton {
                    width: 24
                    height: 24
                    buttonSize: 22
                    icon: "up"
                    enabled: picker.includeTime
                    onClicked: {
                        picker.minute = (picker.minute + 1) % 60;
                        picker.commitTime();
                    }
                }

                Text {
                    width: 24
                    height: 28
                    text: (picker.minute < 10 ? "0" : "") + picker.minute
                    color: picker.includeTime ? Theme.text : Theme.textFaint
                    font.pixelSize: Theme.fontSize
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }

                AppButton {
                    width: 24
                    height: 24
                    buttonSize: 22
                    icon: "down"
                    enabled: picker.includeTime
                    onClicked: {
                        picker.minute = (picker.minute + 59) % 60;
                        picker.commitTime();
                    }
                }
            }
        }
    }
}
