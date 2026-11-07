import QtQuick

// Measures the width of entry names so that the views can size their
// columns instead of trimming names.
Item {
    id: root

    property int pixelSize: 13

    FontMetrics {
        id: regularMetrics
        font.pixelSize: root.pixelSize
    }

    FontMetrics {
        id: boldMetrics
        font.pixelSize: root.pixelSize
        font.bold: true
    }

    // Width of the longest entry name and the name itself. Directory names
    // are measured with the bold font they are drawn with.
    function measure(entries) {
        var result = { "width": 0, "name": "" };
        if (!entries || entries.length === 0)
            return result;
        var max = 0;
        var longest = "";
        var dirs = [];
        for (var i = 0; i < entries.length; i++) {
            var entry = entries[i];
            var name = Format.fileName(entry);
            var w = regularMetrics.advanceWidth(name);
            if (w > max) {
                max = w;
                longest = name;
            }
            if (entry.dir)
                dirs.push(entry.name);
        }
        for (var j = 0; j < dirs.length; j++) {
            var bold = boldMetrics.advanceWidth(dirs[j]);
            if (bold > max) {
                max = bold;
                longest = dirs[j];
            }
        }
        result.width = Math.ceil(max);
        result.name = longest;
        return result;
    }

    // Width of the longest name of every column. The entries are laid out
    // column by column, so the first rowsPerColumn entries form the first
    // column and so on.
    function columns(entries, rowsPerColumn) {
        var result = [];
        if (!entries || entries.length === 0 || rowsPerColumn < 1)
            return result;
        var count = Math.ceil(entries.length / rowsPerColumn);
        for (var c = 0; c < count; c++) {
            var start = c * rowsPerColumn;
            var end = Math.min(start + rowsPerColumn, entries.length);
            var max = 0;
            var dirs = [];
            for (var i = start; i < end; i++) {
                var entry = entries[i];
                var name = Format.fileName(entry);
                var w = regularMetrics.advanceWidth(name);
                if (w > max)
                    max = w;
                if (entry.dir)
                    dirs.push(entry.name);
            }
            for (var j = 0; j < dirs.length; j++) {
                var bold = boldMetrics.advanceWidth(dirs[j]);
                if (bold > max)
                    max = bold;
            }
            result.push({ "width": Math.ceil(max), "start": start, "count": end - start });
        }
        return result;
    }

    // Measure the advance width of a text string at the current pixel size.
    function measureText(text, bold) {
        if (!text || text.length === 0)
            return 0;
        var metrics = bold ? boldMetrics : regularMetrics;
        return Math.ceil(metrics.advanceWidth(text));
    }
}
