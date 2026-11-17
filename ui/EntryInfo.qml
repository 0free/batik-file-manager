import QtQuick
import "../lib"

// The information about the file or the folder under the mouse. It comes
// when the mouse has rested a moment on an entry.
Rectangle {
    id: panel

    // The entry the information belongs to.
    property var entry: null

    // The lines of the information. The ones that have nothing to say are
    // left out, a plain file must not fill the box with empty lines.
    readonly property var rows: buildRows()

    width: 300
    height: 18 + nameText.implicitHeight + 8 + infoColumn.implicitHeight
    radius: Theme.radiusSmall
    color: Theme.surface
    border.width: 1
    border.color: Theme.border
    visible: false
    // Above the files, below the menu of the right button.
    z: 680

    // The name of the entry stands above the lines.
    Text {
        id: nameText
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 9
        text: panel.entry ? Format.fileName(panel.entry) : ""
        color: Theme.text
        font.pixelSize: Theme.fontSize
        font.bold: true
        elide: Text.ElideMiddle
    }

    Column {
        id: infoColumn
        anchors.top: nameText.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 9
        anchors.rightMargin: 9
        spacing: 3

        Repeater {
            model: panel.rows

            delegate: Item {
                required property var modelData

                width: infoColumn.width
                height: Math.max(valueText.implicitHeight, labelText.implicitHeight)

                Text {
                    id: labelText
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: I18n.rtl ? undefined : parent.left
                    anchors.right: I18n.rtl ? parent.right : undefined
                    anchors.rightMargin: I18n.rtl ? 0 : 8
                    width: 92
                    text: modelData.label
                    color: Theme.textDim
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideRight
                }

                Text {
                    id: valueText
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: I18n.rtl ? parent.left : labelText.right
                    anchors.right: I18n.rtl ? labelText.left : parent.right
                    anchors.leftMargin: 8
                    text: modelData.value
                    color: Theme.text
                    font.pixelSize: Theme.fontSizeSmall
                    elide: Text.ElideMiddle
                }
            }
        }
    }

    // The lines of the information. Everything that is not known is left
    // out, so that the box tells only what is true of the entry.
    function buildRows() {
        var lines = [];
        if (!panel.entry)
            return lines;
        var e = panel.entry;
        function add(label, value) {
            if (value === undefined || value === null || value === "")
                return;
            lines.push({ "label": label, "value": String(value) });
        }
        var kind = I18n.t("column.file");
        if (e.dir)
            kind = I18n.t("column.folder");
        else if (e.ext)
            kind = String(e.ext).toUpperCase();
        add(I18n.t("column.type"), kind);
        add(I18n.t("column.size"), Format.size(e.size));
        add(I18n.t("column.location"), parentOf(e.path));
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
        return lines;
    }

    // The folder that holds the entry.
    function parentOf(path) {
        var text = String(path || "");
        var cut = text.lastIndexOf("/");
        if (cut <= 0)
            return "/";
        return text.substring(0, cut);
    }
}
