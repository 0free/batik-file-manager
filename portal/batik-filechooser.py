#!/usr/bin/env python3
"""Batik's xdg-desktop-portal FileChooser backend.

Implements org.freedesktop.impl.portal.FileChooser (OpenFile, SaveFile
and SaveFiles) so that applications asking the portal for a file dialog
— web browsers saving a download, for example — get a Batik dialog.

In the save dialog the file name is two boxes, a name box and an
extension box, so each can be edited on its own. The extension box
starts with the extension of the suggested name.

Run directly, this program only serves the session bus; it is normally
started by D-Bus activation (see the .service file next to it).

Testing hook: with BATIK_PORTAL_AUTO set in the environment the dialog
is skipped and a fixed answer is given ("cancel", "save:/path/file" or
"open:/path/file"). Nothing in a normal session sets this.
"""

import fnmatch
import os
import sys
from pathlib import Path

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Pango", "1.0")
from gi.repository import GLib, Gtk, Pango  # noqa: E402

import dbus  # noqa: E402
import dbus.service  # noqa: E402
from dbus.mainloop.glib import DBusGMainLoop  # noqa: E402

IMPL_IFACE = "org.freedesktop.impl.portal.FileChooser"
BUS_NAME = "org.freedesktop.impl.portal.desktop.batik"
OBJECT_PATH = "/org/freedesktop/portal/desktop"

# Extensions kept whole when a name is split into its two boxes.
COMPOUND_EXTENSIONS = (".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz")


def split_name_ext(name):
    """Split a file name into (name, extension); the extension keeps its dot."""
    lower = name.lower()
    for ext in COMPOUND_EXTENSIONS:
        if lower.endswith(ext) and len(name) > len(ext):
            return name[: -len(ext)], name[-len(ext) :]
    dot = name.rfind(".")
    if dot > 0:
        return name[:dot], name[dot:]
    return name, ""


def join_name_ext(name, ext):
    """Put the two boxes back into one file name."""
    ext = ext.strip()
    if ext and not ext.startswith("."):
        ext = "." + ext
    if ext and name.lower().endswith(ext.lower()):
        return name
    return name + ext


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


def _unescape_mount(text):
    # /proc/mounts writes a space in a path as \040, and friends.
    return (text.replace("\\040", " ").replace("\\011", "\t")
                .replace("\\012", "\n").replace("\\134", "\\"))


def _fs_label(device):
    """The volume label of a device, from /dev/disk/by-label."""
    base = device.rsplit("/", 1)[-1]
    if not base:
        return None
    folder = Path("/dev/disk/by-label")
    try:
        for link in folder.glob("*"):
            try:
                if link.resolve().name == base:
                    return link.name
            except OSError:
                continue
    except OSError:
        pass
    return None


class Chooser(Gtk.Window):
    """One portal question: save one file, open file(s), or save several."""

    def __init__(self, mode, title, options):
        super().__init__()
        self.mode = mode
        self.decision = (1, {})  # cancelled until the work says otherwise
        self._loop = None
        self.multiple = bool(options.get("multiple", False)) if mode == "open" else False

        start = as_path(options.get("directory")) or as_path(options.get("current_folder"))
        self.folder = Path(start).expanduser() if start else Path.home()
        if not self.folder.is_dir():
            self.folder = self.folder.parent if self.folder.parent.is_dir() else Path.home()

        # Patterns of the chosen filter, for opening. Folders always show.
        self.patterns = []
        if mode == "open":
            filters = options.get("filters") or []
            try:
                index = int(options.get("current_filter", 0))
            except (TypeError, ValueError):
                index = 0
            if 0 <= index < len(filters):
                wanted = filters[index]
                if isinstance(wanted, (list, tuple)) and len(wanted) > 1:
                    self.patterns = [
                        str(p) for p in wanted[1] if str(p).startswith("*")
                    ]

        self.set_title(title or self._default_title())
        self.set_default_size(940, 540)
        self.set_modal(True)
        # Set by the sidebar sync in _fill(): while it is on, a selection
        # change in a sidebar list must not start another navigation.
        self._sidebar_syncing = False

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        root.set_margin_top(12)
        root.set_margin_bottom(12)
        root.set_margin_start(12)
        root.set_margin_end(12)
        self.set_child(root)

        head = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        root.append(head)
        up = Gtk.Button(label="Up")
        up.connect("clicked", self._on_up)
        head.append(up)
        self.path_label = Gtk.Label(label=str(self.folder), ellipsize=Pango.EllipsizeMode.MIDDLE)
        self.path_label.set_xalign(0)
        self.path_label.set_hexpand(True)
        head.append(self.path_label)

        scroll = Gtk.ScrolledWindow()
        scroll.set_vexpand(True)
        root.append(scroll)
        self.listbox = Gtk.ListBox()
        self.listbox.set_selection_mode(
            Gtk.SelectionMode.MULTIPLE if self.multiple else Gtk.SelectionMode.SINGLE
        )
        self.listbox.connect("row-activated", self._on_row_activated)
        self.listbox.connect("row-selected", self._on_selection_changed)
        scroll.set_child(self.listbox)

        self.message = Gtk.Label(label="")
        self.message.set_xalign(0)
        self.message.set_visible(False)
        root.append(self.message)

        if mode == "save":
            self._build_save_row(root, options)
        elif mode == "open":
            self._build_open_row(root)
        else:  # directory and savefiles: the folder in hand is the answer
            self.folder_label = Gtk.Label(label="")
            self.folder_label.set_xalign(0)
            root.append(self.folder_label)
            buttons = self._button_row(root)
            self._add_cancel(buttons)
            choose = Gtk.Button(label="Choose" if mode == "directory" else "Save")
            choose.get_style_context().add_class("suggested-action")
            choose.connect("clicked", lambda _b: self._accept_folder(options))
            buttons.append(choose)

        # The places and devices panel stands beside the list, as in
        # Batik itself. The box built above (`root`) is the main column.
        outer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        outer.append(self._build_sidebar())
        outer.append(Gtk.Separator(orientation=Gtk.Orientation.VERTICAL))
        root.set_hexpand(True)
        outer.append(root)
        self.set_child(outer)

        self._fill()

    # ------------------------------------------------------------- sidebar

    def _build_sidebar(self):
        """The panel of places and devices beside the list."""
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        box.set_size_request(195, -1)
        box.set_margin_top(10)
        box.set_margin_bottom(10)
        box.set_margin_start(8)
        box.set_margin_end(8)

        places_title = Gtk.Label(label="Places")
        places_title.set_markup("<b>Places</b>")
        places_title.set_xalign(0)
        box.append(places_title)
        self.places_list = Gtk.ListBox()
        box.append(self.places_list)

        devices_title = Gtk.Label(label="Devices")
        devices_title.set_markup("<b>Devices</b>")
        devices_title.set_xalign(0)
        devices_title.set_margin_top(10)
        box.append(devices_title)
        self.devices_list = Gtk.ListBox()
        box.append(self.devices_list)

        scroll = Gtk.ScrolledWindow()
        scroll.set_child(box)
        scroll.set_vexpand(True)
        self._build_sidebar_rows()
        return scroll

    def _build_sidebar_rows(self):
        for lst in (self.places_list, self.devices_list):
            while True:
                child = lst.get_first_child()
                if child is None:
                    break
                lst.remove(child)
        for label, path in self._place_entries():
            self.places_list.append(
                self._sidebar_row(label, None, path, "folder-symbolic"))
        for label, path in self._device_entries():
            self.devices_list.append(
                self._sidebar_row(label, str(path), path, "drive-harddisk-symbolic"))

    def _sidebar_row(self, label, sublabel, path, icon_name):
        row = Gtk.ListBoxRow()
        row._path = path
        box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        box.set_margin_top(4)
        box.set_margin_bottom(4)
        box.set_margin_start(6)
        box.set_margin_end(6)
        box.append(Gtk.Image.new_from_icon_name(icon_name))
        texts = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        name = Gtk.Label(label=label)
        name.set_xalign(0)
        name.set_ellipsize(Pango.EllipsizeMode.END)
        texts.append(name)
        if sublabel:
            sub = Gtk.Label(label=sublabel)
            sub.set_xalign(0)
            sub.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
            sub.get_style_context().add_class("dim-label")
            texts.append(sub)
        box.append(texts)
        row.set_child(box)
        # Navigation listens to real clicks on the row, not to the
        # row-selected signal: GTK also sends that one, late and
        # queued, for the selection the sidebar itself makes while it
        # is rebuilt, and following those would jump to their folder.
        click = Gtk.GestureClick(button=1)
        click.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        click.connect("pressed",
                      lambda _g, _n, _x, _y, p=path: self._navigate_sidebar(p))
        row.add_controller(click)
        return row

    def _place_entries(self):
        entries = [("Home", Path.home())]
        dirs = [
            ("Desktop", GLib.UserDirectory.DIRECTORY_DESKTOP, "Desktop"),
            ("Documents", GLib.UserDirectory.DIRECTORY_DOCUMENTS, "Documents"),
            ("Downloads", GLib.UserDirectory.DIRECTORY_DOWNLOAD, "Downloads"),
            ("Music", GLib.UserDirectory.DIRECTORY_MUSIC, "Music"),
            ("Pictures", GLib.UserDirectory.DIRECTORY_PICTURES, "Pictures"),
            ("Videos", GLib.UserDirectory.DIRECTORY_VIDEOS, "Videos"),
        ]
        for label, kind, fallback in dirs:
            where = GLib.get_user_special_dir(kind)
            # Without an xdg-user-dirs setup every special folder is
            # reported as the home folder itself; then the usual names
            # under it are the places to offer.
            if where and Path(where) != Path.home():
                path = Path(where)
            else:
                path = Path.home() / fallback
            if path.is_dir() and path != Path.home():
                entries.append((label, path))
        return entries

    def _device_entries(self):
        """The mounted devices, root first: the mounts of the kernel
        without the virtual filesystems, each with the label of its
        volume when the system gives it one."""
        virtual = {
            "squashfs", "autofs", "tmpfs", "cgroup2", "efivarfs", "debugfs",
            "tracefs", "configfs", "fusectl", "bpf", "securityfs", "pstore",
            "mqueue", "hugetlbfs", "binfmt_misc", "devtmpfs", "proc", "sysfs",
        }
        entries = []
        seen = set()
        try:
            lines = Path("/proc/mounts").read_text().splitlines()
        except OSError:
            return entries
        for line in lines:
            parts = line.split()
            if len(parts) < 3 or parts[2] in virtual:
                continue
            device = _unescape_mount(parts[0])
            mount = _unescape_mount(parts[1])
            if mount in seen or not Path(mount).is_dir():
                continue
            seen.add(mount)
            name = mount.rstrip("/").rsplit("/", 1)[-1]
            label = _fs_label(device) or name or device.rsplit("/", 1)[-1]
            entries.append((mount != "/", label, Path(mount)))
        # Root is a device like the others, and it stands first.
        entries.sort(key=lambda e: (e[0], str(e[2])))
        return [(label, path) for _not_root, label, path in entries]

    def _sync_sidebar(self):
        for lst in (self.places_list, self.devices_list):
            chosen = None
            for row in lst:
                if getattr(row, "_path", None) == self.folder:
                    chosen = row
                    break
            lst.select_row(chosen)

    def _navigate_sidebar(self, path):
        if path is not None and path.is_dir() and path != self.folder:
            self.folder = path
            self._fill()

    # ------------------------------------------------------------- building

    def _default_title(self):
        return {"save": "Save", "open": "Open", "directory": "Choose a folder",
                "savefiles": "Save"}[self.mode]

    def _button_row(self, root):
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        row.set_halign(Gtk.Align.END)
        root.append(row)
        return row

    def _add_cancel(self, row):
        cancel = Gtk.Button(label="Cancel")
        cancel.connect("clicked", lambda _b: self._finish((1, {})))
        row.append(cancel)
        return cancel

    def _build_save_row(self, root, options):
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        root.append(row)

        name_label = Gtk.Label(label="Name:")
        row.append(name_label)
        self.name_entry = Gtk.Entry()
        self.name_entry.set_hexpand(True)
        self.name_entry.connect("activate", lambda _e: self._accept_save())
        row.append(self.name_entry)

        ext_label = Gtk.Label(label="Extension:")
        row.append(ext_label)
        self.ext_entry = Gtk.Entry()
        self.ext_entry.set_width_chars(10)
        self.ext_entry.connect("activate", lambda _e: self._accept_save())
        row.append(self.ext_entry)

        suggested = str(options.get("current_name") or "")
        base, ext = split_name_ext(suggested)
        self.name_entry.set_text(base)
        self.ext_entry.set_text(ext)

        buttons = self._button_row(root)
        self._add_cancel(buttons)
        save_button = Gtk.Button(label="Save")
        save_button.get_style_context().add_class("suggested-action")
        save_button.connect("clicked", lambda _b: self._accept_save())
        buttons.append(save_button)

    def _build_open_row(self, root):
        self.chosen_label = Gtk.Label(label="")
        self.chosen_label.set_xalign(0)
        self.chosen_label.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
        root.append(self.chosen_label)
        buttons = self._button_row(root)
        self._add_cancel(buttons)
        open_button = Gtk.Button(label="Open")
        open_button.get_style_context().add_class("suggested-action")
        open_button.connect("clicked", lambda _b: self._accept_open())
        buttons.append(open_button)

    # ------------------------------------------------------------- the list

    def _fill(self):
        while True:
            child = self.listbox.get_first_child()
            if child is None:
                break
            self.listbox.remove(child)
        self.path_label.set_text(str(self.folder))
        # The places and devices panel follows the folder in hand; its
        # rows are read again so that a device mounted meanwhile stands
        # in it too.
        self._sidebar_syncing = True
        try:
            self._build_sidebar_rows()
            self._sync_sidebar()
        finally:
            self._sidebar_syncing = False
        if self.mode in ("directory", "savefiles"):
            self.folder_label.set_text(str(self.folder))
        try:
            entries = sorted(
                self.folder.iterdir(),
                key=lambda p: (not p.is_dir(), p.name.lower()),
            )
        except OSError:
            entries = []
            self._show_message("This folder cannot be opened.")
        for path in entries:
            if path.name.startswith("."):
                continue
            is_dir = path.is_dir()
            if not is_dir and self.mode == "open" and self.patterns:
                if not any(fnmatch.fnmatch(path.name, pat) for pat in self.patterns):
                    continue
            row = Gtk.ListBoxRow()
            row._path = path
            row._is_dir = is_dir
            box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
            icon = Gtk.Image.new_from_icon_name(
                "folder-symbolic" if is_dir else "text-x-generic-symbolic"
            )
            box.append(icon)
            label = Gtk.Label(label=path.name)
            label.set_xalign(0)
            label.set_hexpand(True)
            box.append(label)
            if not is_dir:
                try:
                    size = path.stat().st_size
                except OSError:
                    size = 0
                size_label = Gtk.Label(label=_size_text(size))
                size_label.get_style_context().add_class("dim-label")
                box.append(size_label)
            row.set_child(box)
            self.listbox.append(row)

    def _on_up(self, _button):
        if self.folder.parent != self.folder:
            self.folder = self.folder.parent
            self._fill()

    def _on_row_activated(self, _box, row):
        path = getattr(row, "_path", None)
        if path is None:
            return
        if path.is_dir():
            self.folder = path
            self._fill()
        elif self.mode == "save":
            self._fill_name_boxes(path.name)
        elif self.mode == "open" and not self.multiple:
            self._finish((0, {"uris": [path.as_uri()]}))

    def _on_selection_changed(self, _box, _row=None):
        # Selection alone never changes the save name. Browsing into a
        # folder rebuilds the list and GTK selects its first row, which
        # used to overwrite the typed/suggested name with that first
        # file's name. Only activating a file (double click or Enter,
        # see _on_row_activated) fills the name boxes.
        if self.mode == "open":
            rows = self.listbox.get_selected_rows()
            names = [r._path.name for r in rows if not r._is_dir]
            self.chosen_label.set_text(", ".join(names))

    def _fill_name_boxes(self, filename):
        base, ext = split_name_ext(filename)
        self.name_entry.set_text(base)
        self.ext_entry.set_text(ext)

    # ------------------------------------------------------------- answers

    def _show_message(self, text):
        self.message.set_text(text)
        self.message.set_visible(True)

    def _finish(self, decision):
        self.decision = decision
        if self._loop is not None:
            self._loop.quit()

    def _accept_save(self):
        name = self.name_entry.get_text().strip()
        if not name:
            self._show_message("Type a name first.")
            self.name_entry.grab_focus()
            return
        filename = join_name_ext(name, self.ext_entry.get_text())
        target = self.folder / filename
        if target.exists() and not self._confirm_overwrite(filename):
            return
        self._finish((0, {"uris": [target.as_uri()]}))

    def _accept_open(self):
        uris = [
            row._path.as_uri()
            for row in self.listbox.get_selected_rows()
            if not row._is_dir
        ]
        if uris:
            self._finish((0, {"uris": uris}))
        else:
            self._show_message("Pick a file first.")

    def _accept_folder(self, options):
        if self.mode == "savefiles":
            names = [as_path(p) for p in options.get("files") or []]
            names = [n for n in names if n]
            uris = [
                (self.folder / Path(n).name).as_uri() for n in names
            ] or [self.folder.as_uri()]
        else:
            uris = [self.folder.as_uri()]
        self._finish((0, {"uris": uris}))

    def _confirm_overwrite(self, filename):
        """Ask before replacing a file that is already here."""
        window = Gtk.Window()
        window.set_title("Replace the file?")
        window.set_modal(True)
        window.set_transient_for(self)
        window.set_default_size(420, 160)
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        root.set_margin_top(16)
        root.set_margin_bottom(16)
        root.set_margin_start(16)
        root.set_margin_end(16)
        window.set_child(root)
        label = Gtk.Label(label=f"“{filename}” is already in this folder.\nReplacing it loses the file that is here.")
        label.set_wrap(True)
        root.append(label)
        buttons = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        buttons.set_halign(Gtk.Align.END)
        root.append(buttons)
        answer = []

        def done(value):
            answer.append(value)
            loop.quit()

        def on_close(_w):
            done(False)
            return True

        loop = GLib.MainLoop()
        cancel = Gtk.Button(label="Cancel")
        cancel.connect("clicked", lambda _b: done(False))
        buttons.append(cancel)
        replace = Gtk.Button(label="Overwrite")
        replace.get_style_context().add_class("destructive-action")
        replace.connect("clicked", lambda _b: done(True))
        buttons.append(replace)
        window.connect("close-request", on_close)
        window.present()
        loop.run()
        window.destroy()
        return bool(answer and answer[0])

    # ------------------------------------------------------------- running

    def run(self):
        """Show the window and wait inside a nested loop for its answer."""

        def on_close(_window):
            self._finish((1, {}))
            return True

        self.connect("close-request", on_close)
        self._loop = GLib.MainLoop()
        self.present()
        self._loop.run()
        self.destroy()
        return self.decision


def _size_text(size):
    value = float(size)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if value < 1024 or unit == "TiB":
            return f"{value:.0f} {unit}" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{size} B"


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


def run_chooser(mode, title, options):
    auto = auto_answer(mode)
    if auto is not None:
        return auto
    window = Chooser(mode, title, options)
    response, results = window.run()
    uris = results.get("uris") or []
    return response, {"uris": dbus.Array(uris, signature="s")} if uris else {}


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
