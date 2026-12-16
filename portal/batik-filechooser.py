#!/usr/bin/env python3
"""Batik's xdg-desktop-portal FileChooser backend.

Implements org.freedesktop.impl.portal.FileChooser (OpenFile, SaveFile
and SaveFiles) so that applications asking the portal for a file dialog
— web browsers saving a download, for example — get a Batik dialog.

The dialog itself is drawn by Quickshell (ChooserWindow.qml next to
this file, in Batik's own look): this program only answers the D-Bus
call and opens that window with the ask in its environment. The
window's answer comes back on its stdout.

In the save dialog the file name is two boxes, a name box and an
extension box, so each can be edited on its own. The extension box
starts with the extension of the suggested name.

Run directly, this program only serves the session bus; it is normally
started by D-Bus activation (see the .service file next to it).

Testing hook: with BATIK_PORTAL_AUTO set in the environment the dialog
is skipped and a fixed answer is given ("cancel", "save:/path/file" or
"open:/path/file"). Nothing in a normal session sets this.
"""

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

import gi

gi.require_version("GLib", "2.0")
from gi.repository import GLib  # noqa: E402

import dbus  # noqa: E402
import dbus.service  # noqa: E402
from dbus.mainloop.glib import DBusGMainLoop  # noqa: E402

IMPL_IFACE = "org.freedesktop.impl.portal.FileChooser"
BUS_NAME = "org.freedesktop.impl.portal.desktop.batik"
OBJECT_PATH = "/org/freedesktop/portal/desktop"

HERE = Path(__file__).resolve().parent
REPO = HERE.parent

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")


def as_path(value):
    """A portal option path: a byte array, bytes or a string."""
    if value is None:
        return None
    if isinstance(value, str):
        return value
    try:
        return bytes(value).decode("utf-8", "surrogateescape")
    except (TypeError, ValueError):
        return None


def as_str_list(value):
    result = []
    for item in value or []:
        if isinstance(item, (list, tuple)):
            # A filter: (description, [patterns]); only its patterns matter.
            for pattern in item[1:] if len(item) > 1 else []:
                result.append(str(pattern))
        else:
            result.append(str(item))
    return result


def last_folder_file():
    """Where the folder last used in a dialog is remembered."""
    state = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(state) / "batik" / "portal-last-folder"


def read_last_folder():
    try:
        saved = last_folder_file().read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return saved if saved and Path(saved).is_dir() else None


def remember_folder(folder):
    if not folder or not Path(folder).is_dir():
        return
    try:
        target = last_folder_file()
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(str(folder) + "\n", encoding="utf-8")
    except OSError:
        pass


def auto_answer(mode):
    """The testing answer of BATIK_PORTAL_AUTO, or None for a real dialog."""
    spec = os.environ.get("BATIK_PORTAL_AUTO", "")
    if not spec:
        return None
    if spec == "cancel":
        return 1, {}
    kind, _, path = spec.partition(":")
    if kind == "save" and path:
        return 0, {"uris": [Path(path).as_uri()]}
    if kind == "open" and path:
        return 0, {"uris": [Path(path).as_uri()]}
    return None


def quickshell_binary():
    """The quickshell to draw the dialog with: the system's own when
    there is one, else the copy vendored with Batik."""
    found = shutil.which("quickshell")
    if found:
        return found
    vendored = REPO / ".vendor" / "root" / "usr" / "bin" / "quickshell"
    if vendored.is_file():
        return str(vendored)
    return found


def current_filter_patterns(options):
    """The glob patterns of the filter the caller asked to start with."""
    filters = options.get("filters")
    if not filters:
        return []
    try:
        index = int(options.get("current_filter", 0))
    except (TypeError, ValueError):
        index = 0
    if index < 0 or index >= len(filters):
        index = 0
    chosen = filters[index]
    return as_str_list([chosen])


def run_chooser(mode, title, options):
    auto = auto_answer(mode)
    if auto is not None:
        return auto

    # An app asking to *pick a folder* calls OpenFile with the
    # "directory" option set; that needs its own dialog mode, or the
    # app gets a file picker it cannot finish with a folder.
    if mode == "open" and options.get("directory"):
        mode = "directory"

    # NB only current_folder is a path. "directory" above is a
    # boolean option, not a place.
    start = as_path(options.get("current_folder"))
    if not start or not Path(start).is_dir():
        # No usable folder from the caller: where the last dialog was,
        # else the home folder.
        start = read_last_folder() or str(Path.home())
    suggested = str(options.get("current_name") or "")

    binary = quickshell_binary()
    if not binary:
        return 2, {}

    env = dict(os.environ)
    env["BATIK_CHOOSER_MODE"] = mode
    env["BATIK_CHOOSER_TITLE"] = str(title or "")
    env["BATIK_CHOOSER_DIR"] = start
    env["BATIK_CHOOSER_NAME"] = suggested
    env["BATIK_CHOOSER_MULTI"] = "1" if mode == "open" and options.get("multiple") else "0"
    env["BATIK_CHOOSER_FILTERS"] = json.dumps(current_filter_patterns(options))
    env["BATIK_CHOOSER_HELPER"] = str(REPO / "bin" / "batik-helper")

    try:
        done = subprocess.run(
            [binary, "-p", str(HERE / "ChooserWindow.qml")],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, env=env, timeout=600)
    except (OSError, subprocess.TimeoutExpired):
        return 2, {}

    response, uris = 1, []
    for line in done.stdout.splitlines():
        # Quickshell does not print console.log() bare: the line
        # arrives coloured and prefixed ("DEBUG qml: CHOOSERRESULT
        # {...}"), so look for the marker inside the cleaned line.
        # Matching only at the very start missed every answer and
        # every save looked like a cancel.
        clean = ANSI_RE.sub("", line)
        at = clean.find("CHOOSERRESULT ")
        if at < 0:
            continue
        try:
            answer = json.loads(clean[at + len("CHOOSERRESULT "):])
        except ValueError:
            continue
        response = int(answer.get("response", 1))
        uris = [str(u) for u in answer.get("uris") or []]
        remember_folder(as_path(answer.get("folder")))

    if response != 0 or not uris:
        return response, {}

    if mode == "savefiles":
        # The dialog answered with the folder; the files to save are
        # the basenames the caller handed over.
        names = []
        for item in options.get("files") or []:
            name = as_path(item)
            if name:
                names.append(Path(name).name)
        folder = uris[0]
        uris = [folder.rstrip("/") + "/" + name for name in names]

    return 0, {"uris": dbus.Array(uris, signature="s")}


class FileChooser(dbus.service.Object):
    @dbus.service.method(IMPL_IFACE, in_signature="osssa{sv}", out_signature="ua{sv}")
    def OpenFile(self, _handle, _app_id, _parent, title, options):
        return run_chooser("open", title, options)

    @dbus.service.method(IMPL_IFACE, in_signature="osssa{sv}", out_signature="ua{sv}")
    def SaveFile(self, _handle, _app_id, _parent, title, options):
        return run_chooser("save", title, options)

    @dbus.service.method(IMPL_IFACE, in_signature="osssa{sv}", out_signature="ua{sv}")
    def SaveFiles(self, _handle, _app_id, _parent, title, options):
        return run_chooser("savefiles", title, options)


def main():
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    # Keep both alive for the whole run: dropping the BusName would
    # give the name straight back.
    name = dbus.service.BusName(BUS_NAME, bus)
    service = FileChooser(bus, OBJECT_PATH)
    GLib.MainLoop().run()


if __name__ == "__main__":
    sys.exit(main())
