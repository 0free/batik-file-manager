import QtQuick
import "../lib"

pragma Singleton

// Disks and partitions. The work is done by the helper: the list comes
// from lsblk, the partition table is changed with sgdisk and the
// filesystems are made with the tools of the system. A command that needs
// the administrator is asked for through the usual sudo question.
QtObject {
    id: disks

    property var items: []
    property var formats: []
    property var tools: ({})
    property bool loading: false
    property bool busy: false
    property string loadError: ""
    property string errorText: ""
    property string noticeText: ""

    // Only the newest listing and the newest action belong to the window.
    property int loadToken: 0
    property int actionToken: 0

    function clearMessages() {
        disks.loadError = "";
        disks.errorText = "";
        disks.noticeText = "";
    }

    function load() {
        var token = ++disks.loadToken;
        disks.loading = true;
        Helper.exec(["disks"], function (res) {
            if (token !== disks.loadToken)
                return;
            disks.loading = false;
            if (res && res.ok) {
                disks.items = res.disks || [];
                disks.formats = res.formats || [];
                disks.tools = res.tools || ({});
                disks.loadError = "";
            } else {
                disks.loadError = res && res.error
                    ? String(res.error) : "The disks could not be read.";
            }
        }, true);
    }

    function formatInfo(id) {
        var list = disks.formats || [];
        for (var i = 0; i < list.length; i++) {
            if (String(list[i].id) === String(id))
                return list[i];
        }
        return null;
    }

    function formatLabel(id) {
        var info = disks.formatInfo(id);
        return info ? String(info.label) : String(id);
    }

    function formatTool(id) {
        var info = disks.formatInfo(id);
        return info ? String(info.tool || "") : "";
    }

    function formatAvailable(id) {
        var info = disks.formatInfo(id);
        return !!(info && info.available === true);
    }

    function formatMissingText(id) {
        var info = disks.formatInfo(id);
        if (!info || info.available === true)
            return "";
        var tool = String(info.tool || id);
        return tool + " is not installed";
    }

    function run(args, successMessage, callback) {
        if (disks.busy)
            return false;
        disks.busy = true;
        disks.errorText = "";
        disks.noticeText = "";
        var token = ++disks.actionToken;
        // A full format can take much longer than a usual helper command.
        Helper.exec(args, function (res) {
            if (token !== disks.actionToken)
                return;
            disks.busy = false;
            var ok = !!(res && res.ok);
            if (ok) {
                disks.noticeText = successMessage;
            } else {
                disks.errorText = res && res.error
                    ? String(res.error) : "The disk operation failed.";
            }
            // An operation can fail after it already changed the disk, as
            // when a partition was made but its format failed. Refresh in
            // both cases so that what is there now is shown.
            disks.load();
            Fs.loadPlaces();
            if (callback)
                callback(ok, res);
        }, true, null, 600000);
        return true;
    }

    function initGpt(device, callback) {
        return disks.run(["disk-gpt", device],
            device + ": GPT partition table created.", callback);
    }

    function addPartition(device, size, filesystem, label, callback, sectorSize, blockSize) {
        var message = device + ": partition added.";
        var args = ["disk-add", device, String(size || ""),
            String(filesystem || ""), String(label || "")];
        var sector = String(sectorSize || "").trim();
        var block = String(blockSize || "").trim();
        if (sector.length > 0 || block.length > 0) {
            args.push(sector);
            args.push(block);
        }
        return disks.run(args, message, callback);
    }

    function deletePartition(device, callback) {
        return disks.run(["disk-delete", device],
            device + ": partition deleted.", callback);
    }

    function formatDevice(device, filesystem, label, callback) {
        var message = device + ": formatted as " + disks.formatLabel(filesystem) + ".";
        return disks.run(["disk-format", device, String(filesystem || ""),
            String(label || "")], message, callback);
    }
}
