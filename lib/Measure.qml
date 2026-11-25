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

    // The numbers and the dates are drawn with a font of their own, whose
    // letters are all of the same width.
    FontMetrics {
        id: monoMetrics
        font.family: Theme.monoFamily
        font.pixelSize: root.pixelSize
    }

    // The widths that were measured before. A window resize measures all the
    // names of the folder again for every step; remembering them keeps a big
    // folder smooth.
    property var widthCache: ({})
    // How many widths are in the cache. It stands in an object of its own so
    // that counting a width does not tell the bindings that read the cache
    // to measure everything again.
    property var widthCacheStats: ({ "size": 0 })

    onPixelSizeChanged: {
        widthCache = ({});
        widthCacheStats.size = 0;
    }

    // The width of the name of an entry, measured with the font it is drawn
    // with: the folders are bold in the list and the details view.
    function widthOf(entry) {
        var name = Format.fileName(entry);
        var key = (entry.dir ? "d" : "f") + name;
        var known = root.widthCache[key];
        if (known !== undefined)
            return known;
        // A search over a whole tree can bring in a lot of names, the cache
        // must not grow without end.
        if (root.widthCacheStats.size > 20000) {
            root.widthCache = ({});
            root.widthCacheStats.size = 0;
        }
        var width = Math.ceil((entry.dir ? boldMetrics : regularMetrics).advanceWidth(name));
        root.widthCache[key] = width;
        root.widthCacheStats.size++;
        return width;
    }

    // Width of the longest entry name and the name itself.
    function measure(entries) {
        var result = { "width": 0, "name": "" };
        if (!entries || entries.length === 0)
            return result;
        var max = 0;
        var longest = "";
        for (var i = 0; i < entries.length; i++) {
            var entry = entries[i];
            var w = root.widthOf(entry);
            if (w > max) {
                max = w;
                longest = Format.fileName(entry);
            }
        }
        result.width = max;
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
            for (var i = start; i < end; i++) {
                var w = root.widthOf(entries[i]);
                if (w > max)
                    max = w;
            }
            result.push({ "width": max, "start": start, "count": end - start });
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

    // The width of a text that is drawn with the font of the numbers and the
    // dates. It is measured with that font, so that the column is wide
    // enough for the text it holds.
    function measureMono(text) {
        if (!text || text.length === 0)
            return 0;
        return Math.ceil(monoMetrics.advanceWidth(text));
    }
}
