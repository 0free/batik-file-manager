import QtQuick

pragma Singleton

// Human readable formatting helpers.
QtObject {
    // Percent-encode a local path into a file:// URI (for drag and drop).
    function fileUrl(path) {
        return "file://" + String(path).split("/").map(encodeURIComponent).join("/");
    }

    function fileName(entry) {
        if (!entry || entry.dir || !I18n.rtl || !entry.ext)
            return entry ? entry.name : "";
        var name = String(entry.name || "");
        var suffix = "." + String(entry.ext);
        if (name.length <= suffix.length
                || name.substring(name.length - suffix.length).toLowerCase() !== suffix.toLowerCase())
            return name;
        var visibleSuffix = name.substring(name.length - suffix.length);
        return "\u200E" + visibleSuffix + " " + name.substring(0, name.length - suffix.length);
    }

    function fileNameAlignment(entry, rtlAlignment) {
        return entry && !entry.dir && I18n.rtl && entry.ext ? Text.AlignLeft : rtlAlignment;
    }

    // The size of a file. The number and the unit are kept together, also
    // when the text around them is written from right to left.
    function size(bytes) {
        if (bytes === undefined || bytes === null)
            return "";
        var b = Math.max(0, Number(bytes));
        if (b < 1024)
            return "\u200E" + Math.round(b) + " B\u200E";
        if (b < 1048576)
            return "\u200E" + (b / 1024).toFixed(1) + " KB\u200E";
        if (b < 1073741824)
            return "\u200E" + (b / 1048576).toFixed(1) + " MB\u200E";
        if (b < 1099511627776)
            return "\u200E" + (b / 1073741824).toFixed(1) + " GB\u200E";
        return "\u200E" + (b / 1099511627776).toFixed(1) + " TB\u200E";
    }

    function pad(n) {
        return n < 10 ? "0" + n : String(n);
    }

    // The calendar date using the configured date format.
    function formatDateCustom(epoch, fmt) {
        if (!epoch)
            return "—";
        var d = new Date(Number(epoch) * 1000);
        var y = d.getFullYear();
        var m = d.getMonth() + 1;
        var day = d.getDate();
        switch (fmt) {
        case "dmy":
            return pad(day) + "/" + pad(m) + "-" + y;
        case "mdy":
            return pad(m) + "/" + pad(day) + "-" + y;
        case "ymd":
            return y + "/" + pad(m) + "/" + pad(day);
        case "iso":
            return y + "-" + pad(m) + "-" + pad(day);
        case "locale":
            return d.toLocaleDateString(I18n.localeName());
        }
        return y + "-" + pad(m) + "-" + pad(day);
    }

    // The clock time using the configured time format.
    function formatTimeCustom(epoch, fmt) {
        if (!epoch)
            return "—";
        var d = new Date(Number(epoch) * 1000);
        var h = d.getHours();
        var mi = d.getMinutes();
        if (fmt === "12h") {
            var ap = h >= 12 ? "PM" : "AM";
            var h12 = h % 12;
            if (h12 === 0)
                h12 = 12;
            return h12 + ":" + pad(mi) + " " + ap;
        }
        return pad(h) + ":" + pad(mi);
    }

    function dateTime(epoch) {
        if (!epoch)
            return "—";
        return formatDateCustom(epoch, Config.dateFormat) + " "
            + formatTimeCustom(epoch, Config.timeFormat);
    }

    function dateShort(epoch) {
        if (!epoch)
            return "—";
        return formatDateCustom(epoch, Config.dateFormat) + " "
            + formatTimeCustom(epoch, Config.timeFormat);
    }

    function dateOnly(epoch) {
        if (!epoch)
            return "—";
        return formatDateCustom(epoch, Config.dateFormat);
    }

    function relative(epoch) {
        if (!epoch)
            return "—";
        var diff = Math.floor(Date.now() / 1000) - Number(epoch);
        if (diff < 60)
            return "just now";
        if (diff < 3600)
            return Math.floor(diff / 60) + " min ago";
        if (diff < 86400)
            return Math.floor(diff / 3600) + " h ago";
        if (diff < 604800)
            return Math.floor(diff / 86400) + " d ago";
        return dateOnly(epoch);
    }

    function percent(part, whole) {
        if (!whole)
            return "0%";
        return Math.round((part / whole) * 100) + "%";
    }

    // The size of the picture of an image or a video.
    function dimensions(entry) {
        if (!entry || !entry.width || !entry.height)
            return "—";
        return entry.width + " × " + entry.height;
    }

    // The data rate of a media file.
    function bitrate(bits) {
        if (!bits)
            return "—";
        var value = Number(bits);
        if (value >= 1000000)
            return (value / 1000000).toFixed(value >= 10000000 ? 0 : 1) + " Mb/s";
        if (value >= 1000)
            return Math.round(value / 1000) + " kb/s";
        return Math.round(value) + " b/s";
    }

    // The length of a media file as minutes and seconds.
    function duration(seconds) {
        if (!seconds)
            return "—";
        return timecode(seconds);
    }

    // A length of time as minutes and seconds, an empty time is 0:00.
    function timecode(seconds) {
        var total = Math.max(0, Math.round(Number(seconds) || 0));
        var hours = Math.floor(total / 3600);
        var minutes = Math.floor((total % 3600) / 60);
        var rest = total % 60;
        if (hours > 0)
            return hours + ":" + (minutes < 10 ? "0" + minutes : minutes) + ":" + (rest < 10 ? "0" + rest : rest);
        return minutes + ":" + (rest < 10 ? "0" + rest : rest);
    }
}
