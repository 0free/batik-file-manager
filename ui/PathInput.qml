import QtQuick
import "../lib"

Item {
    id: control
    property string text: ""
    property string placeholder: ""
    property string basePath: Fs.path
    property bool directoriesOnly: true
    property alias input: editor.input

    signal edited(string value)
    signal accepted(string value)

    implicitHeight: 32
    implicitWidth: 200
    // The width that shows the whole path without cutting it off.
    readonly property int fittedWidth: editor.fittedWidth
    z: suggestionsVisible ? 600 : 0

    property var suggestions: []
    property int requestToken: 0
    readonly property bool suggestionsVisible: editor.input.activeFocus && suggestions.length > 0

    function setValue(value) {
        editor.setValue(value);
        text = value;
        scheduleSuggestions();
    }

    function focusInput() {
        editor.focusInput();
    }

    function normalized(value) {
        var path = String(value || "").trim();
        var home = Fs.homeDir();
        if (path === "~")
            path = home;
        else if (path.indexOf("~/") === 0)
            path = home + path.substring(1);
        if (path.length === 0)
            return basePath || home;
        if (path.charAt(0) !== "/")
            path = (basePath || home).replace(/\/+$/, "") + "/" + path;
        return path;
    }

    function scheduleSuggestions() {
        suggestionTimer.restart();
    }

    function dismissSuggestions() {
        suggestionTimer.stop();
        requestToken++;
        suggestions = [];
    }

    function loadSuggestions() {
        var value = normalized(text);
        var directory;
        var prefix;
        if (value.endsWith("/")) {
            directory = value.length > 1 ? value.replace(/\/+$/, "") : "/";
            prefix = "";
        } else {
            var slash = value.lastIndexOf("/");
            directory = slash <= 0 ? "/" : value.substring(0, slash);
            prefix = value.substring(slash + 1).toLowerCase();
        }
        var token = ++requestToken;
        Helper.exec(["list", directory], function (result) {
            if (token !== requestToken)
                return;
            var matches = [];
            var entries = result && result.ok ? result.entries || [] : [];
            for (var i = 0; i < entries.length; i++) {
                var entry = entries[i];
                if (directoriesOnly && !entry.dir)
                    continue;
                if (prefix.length > 0 && entry.name.toLowerCase().indexOf(prefix) !== 0)
                    continue;
                matches.push({
                    "name": entry.name,
                    "dir": entry.dir,
                    "path": (directory === "/" ? "/" : directory + "/") + entry.name
                });
            }
            suggestions = matches.slice(0, 8);
        }, true);
    }

    function chooseSuggestion(item) {
        var value = item.path + (item.dir ? "/" : "");
        setValue(value);
        edited(value);
        editor.focusInput();
        if (item.dir)
            suggestionTimer.restart();
    }

    AppInput {
        id: editor
        anchors.left: I18n.rtl ? undefined : parent.left
        anchors.right: I18n.rtl ? parent.right : undefined
        anchors.top: parent.top
        height: control.implicitHeight
        placeholder: control.placeholder
        text: control.text
        onEdited: (value) => {
            control.text = value;
            control.edited(value);
            control.scheduleSuggestions();
        }
        onAccepted: control.accepted(control.text)
    }

    TapHandler {
        parent: control.parent
        enabled: control.suggestionsVisible
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onTapped: (eventPoint) => {
            var point = eventPoint.position;
            var insideInput = point.x >= control.x && point.x <= control.x + control.width
                && point.y >= control.y && point.y <= control.y + control.height;
            var popupTop = control.y + control.height + suggestionPopup.anchors.topMargin;
            var insidePopup = point.x >= control.x && point.x <= control.x + control.width
                && point.y >= popupTop && point.y <= popupTop + suggestionPopup.height;
            if (!insideInput && !insidePopup)
                control.dismissSuggestions();
        }
    }

    Rectangle {
        id: suggestionPopup
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: editor.bottom
        anchors.topMargin: 3
        visible: control.suggestionsVisible
        height: Math.min(8, control.suggestions.length) * 30 + 8
        radius: Theme.radiusSmall
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        z: 700

        ListView {
            anchors.fill: parent
            anchors.margins: 4
            clip: true
            model: control.suggestions

            delegate: Item {
                required property int index
                required property var modelData
                width: ListView.view.width
                height: 30

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 1
                    radius: Theme.radiusSmall
                    color: suggestionMouse.containsMouse ? Theme.surfaceHover : "transparent"
                }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.name + (modelData.dir ? "/" : "")
                    color: modelData.dir ? Theme.text : Theme.textDim
                    font.pixelSize: Theme.fontSize
                    elide: Text.ElideMiddle
                    horizontalAlignment: I18n.alignment
                }

                MouseArea {
                    id: suggestionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: control.chooseSuggestion(modelData)
                }
            }
        }
    }

    Timer {
        id: suggestionTimer
        interval: 180
        repeat: false
        onTriggered: control.loadSuggestions()
    }

    Component.onCompleted: {
        if (text.length > 0)
            scheduleSuggestions();
    }
}
