# batik

A file manager for Wayland written entirely in **QuickShell QML**, with a tiny
**zero-dependency Rust** helper for filesystem access. No Python, no
TypeScript, no npm, no node_modules — the whole app is QML plus one static
binary.

## Features

* **Four views**
  * *List* – one row per entry. The columns are filled from top to bottom and
    continue in the next column; every column is as wide as the longest name
    it holds.
  * *Details* – rich rows with name, size, type, modified time and
    permissions. The columns can be switched on and off and re-ordered in the
    settings.
  * *Grid* – large tiles with optional image previews.
  * *Compact* – dense single line entries, also flowing into several columns.
* **Scroll direction** – the list, grid and compact views either arrange their
  columns next to each other (horizontal) or one below the other (vertical,
  like a newspaper, which is the default). The mouse wheel scrolls to the side
  when the columns stand next to each other, and the compact view fills the
  width with columns when they stand below each other. In the list view the
  columns stand next to each other as many as the window holds and the rest
  comes below them. In the vertical view the entries fill the rows of the
  columns that stand next to each other: the first entries stand side by side
  in the first row and the next ones in the row below. The columns are as wide
  as the longest name they hold, they fill the width of the window and every
  band of columns is the same, so that the columns stand in a straight line
  when the page is scrolled. In the horizontal view
  every column is filled from top to bottom, as in a newspaper. The entries
  keep their order: the folders come first and the files follow, so the
  folders never stand in a row or a column of their own.
* **Full file names** – names are never trimmed. Every column of the list
  and compact view is as wide as the longest name it holds, so a column is
  never wider than it needs to be and no name is cut off. The name column of
  the details view is as wide as the longest name too, but never wider than
  the room that is left in the window: when the names are longer than that,
  they are cut short in the middle, so that the table still fits the window.
  Every field column of the details view is as wide as the text it holds.
  When the table is wider than the view,
  a scroll bar appears below it and the table is scrolled to the side with
  it or with `Shift` + mouse wheel, so that the names and the fields can
  both be seen. Grid tiles widen or wrap the name.
* **Zoom** – `Ctrl` + mouse wheel walks through the sizes of the thumbnails in
  the grid tiles; in the other views it zooms the text and the icons.
* **Toolbar buttons** – every button can be dragged to reorder, toggled on and
  off, or hidden/shown from the settings panel. The strip can sit above the
  location bar, upright beside the side panel, or gather in a box under one
  button.
* **Settings panel** – the settings are grouped in sections; the arrows at the
  top of the panel walk from one section to the next: general, appearance,
  sizes, icons, spacing, layout, files, periods, toolbar and about. The panel
  holds the dark/light theme, nine accent colours, font size (10+), the sizes
  of the marks (the interface, the toolbar, the tree, the list and the
  compact view, the video, the photo and the archive viewer), spacing, title
  bar height (32+), row height (30+), corner radius (0+), default view,
  default sorting, filters, sidebar and status bar.
  Everything is stored in `~/.config/batik/settings.json`.
* **Thumbnails and grid tiles** – the size of the thumbnails and the width of
  the grid tiles that hold them stand in one table of the settings; every
  thumbnail size comes with the width of its tile, so a bigger thumbnail is
  shown in a bigger tile. The width of every size can be moved on its own
  with the bar beside it, and the tile of the size that is shown now follows
  the bar. The pixels of the table are the least width of a tile: the view
  puts as many tiles next to each other as fit into the window, and the room
  is shared between them, so a row of tiles fills the window. A tile that is
  wider than the window makes the view scroll to the side. A new
  size makes the pictures of the files again; they are made
  in the background, a few at a time, and the app stays quick meanwhile.
  The button *Reset the widths* under the table puts the widths back to the
  ones that belong to the sizes, so that every picture has the room it needs
  in its tile.
  The name of a file may stand beside the picture or below it. Every size of
  a thumbnail has a place of its own, and the button at the end of its row
  changes it: the picture of the button shows the place that is used now.
  The size of a thumbnail is the size of the picture in the tile, there is no
  zoom of its own: a tile that is too narrow for its picture shows it
  smaller.
* **Tabs in the title bar** – the tabs of the open folders stand in the title
  bar, the button that adds a tab follows the last one. When the title bar
  becomes too narrow for one row, the tabs are shared between two rows.
  Alt+1…9 and Alt+0 switch the first ten tabs (Alt+0 = tab 10). A window
  holds at most 20 tabs. Every tab keeps the files that were picked out in
  it, so a tab that is shown again shows the same files picked out.
* **Buttons of the strip** – the icon strip of the title bar can also stand
  upright beside the places or gather in a box under one button; the setting
  *Buttons of the strip* in the settings panel switches between *In the title
  bar*, *Beside the places* and *In one button*.
* **Keyboard shortcuts** – every action has a keyboard shortcut. Shortcuts can
  be customised in a dedicated shortcuts panel (open it from the toolbar or
  the settings panel). A shortcut must use at least one modifier key
  (Ctrl / Alt / Shift / Super) together with a key; F1–F12 and Escape may
  stand alone. Shortcuts are captured by clicking a row and pressing the key.
* **Editable location bar** – double-click the address bar, also on the empty
  space beside the path, to type a custom path. A single click on a part of
  the path walks to that folder. Auto-complete suggests folders as you type,
  from any typed path or relative to the folder shown; `~` stands for the home
  folder and dot folders appear after a dot is typed.
  A right click on the bar opens a menu: the path can be copied to the
  clipboard, a path from the clipboard can be pasted into it, and the bar can
  be made editable. While the path is written, the menu of the text holds
  *Select all*, *Cut*, *Copy* and *Paste*.
* **Type-to-select** – while the file views have focus, typing characters
  selects the visible entry whose name starts with the typed text
  (case-insensitive) and scrolls it into view. The entry keeps its place
  while the typed text still fits its name; only a letter or a digit that
  does not fit sends the search on to the next entry that matches, going
  round at the end of the folder.
* **Search in the whole tree** – the search field looks in the folder that is
  shown and, when *Include sub-folders* is on, in every folder below it, so a
  file that lies deep in the tree is found as well. The button at the left of
  the field opens the search options. *Search folders* and *Search files*
  choose which kinds of entry are shown; both are on at first. *Include
  sub-folders* walks the tree below the folder, and *Regular expression*
  reads the text as a pattern. A plain text is matched as text and without
  case, so ".pdf" finds the files with that ending.
  A result that lies in another folder than the one that is shown can be
  reached: right click on it and *Open folder* opens the folder that holds
  it, leaves the search and picks the file out in it.
* **Hidden files** – show or hide dot files, and when shown, place them at
  the top or bottom of the list.
* **Show extensions** – show or hide file extensions in file names.
* **Folders first** – folders are listed before files.
* **Image previews** – show thumbnails in grid view.
* **The photo viewer** – the pictures of a folder are shown beside the files, in
  the whole view or in a window of their own. The strip of the small pictures
  stands in a row under the picture, and in a column beside it when the
  viewer is the panel beside the files. The border between the picture and
  the strip can be taken with the mouse: the strip becomes smaller and the
  picture grows, or the other way round.
  A right click on a picture, or on a small picture in the strip, opens the
  menu of the picture: open it, edit it, copy the picture itself to the
  clipboard, copy its path, open it with another program, rename it, copy it
  to another folder, move it, throw it away or delete it for good.
  The delete key throws the picture that is shown away, with the shift key
  it removes it for good. When the viewer stands over the whole view, the
  picture that is shown is the one that goes and not a file of the list that
  is behind it.
  The pictures are read only when the viewer stands on the screen, and a
  small picture comes first: it is there at once, the sharp one follows
  when it is decoded. The strip of the small pictures waits for the sharp
  picture, so that the photo of the user comes first.
  When the picture that is shown is thrown away, deleted or moved away, the
  next picture is shown in its place.
* **The video player** – the video before and the video after in the folder are
  played with the two buttons beside the play button; the videos of the folder
  are walked through in a circle. The size of the frame of the video is changed
  with one button: the frame is shown as it is (a pixel of the video is a pixel
  of the screen), twice as big, fitted into the window, or the window takes the
  whole screen. The window takes the size of the frame with a small border
  around it and never grows beyond the screen. A video that is over keeps its
  last picture, without a word about an error; only a video that breaks in the
  middle says that it does not come any more.
* **Status bar** – show or hide the item count at the bottom of the view. While
  files are picked out, the bar tells what the selection holds: how many files
  and how many folders are in it and how big they are together. The folders are
  counted through, so a folder that is picked out is counted with everything
  that is in it.
* **Details** – right click on a folder and choose *Details* to see how big
  everything in it is together, how many files and folders it holds, where it
  lies, when it was changed or made and its permissions. The folder is counted
  through, so the size is the size of the whole tree. The same window shows
  the details of a file, with its own size and the dimensions, length and data
  rate of a picture, a video or a sound.
* **Progress** – while files are copied, moved or deleted, and while archives
  are packed or unpacked, a small picture floats over the files at the lower
  right corner and a line around it shows how far the work has come; while
  the bytes of a file are counted, the place the work has reached stands in
  the picture itself. When the mouse rests on the picture, a window opens
  with the name of the work, the number of files that are done, the file the
  work is on, its bytes, whether it is writing to the destination or
  removing data, and how fast the bytes go by. The work can be stopped at
  the cross in that window; the file that is being written is ended and
  what is already done stays done. A move first copies everything to the
  destination and only takes the source away when the copy is finished.
  The picture takes no room from the files and goes away when the work is
  over.
* **The theme of the desktop** – the light or the dark mode of the desktop can
  be followed instead of a fixed one, the accent colour of the desktop can be
  used instead of one of the nine colours, and the icon theme of the desktop
  can replace the icons of batik. The helper reads the configuration files of
  the desktop (Plasma, GNOME, GTK) and looks the icons up in the icon theme
  of the freedesktop icon theme specification, the icons of batik are the
  fallback.
* **The icon theme** – besides the marks of batik and the icon theme of the
  desktop, every icon theme that is installed on the system can be chosen by
  its name. A theme that is chosen by name is used as it is, only the theme
  of the desktop follows the colour scheme of the interface.
* **File operations** – rename, delete (permanent or to the XDG trash), move,
  copy, new folder, new file, open with the desktop handler.
  Every box says its thing once: the title names the box, the message tells
  what is done with the files, and the button says what happens when it is
  pressed.
  The name of a file and its ending stand in two fields of their own, so
  that the ending can be changed without touching the name. The box of the
  rename takes the whole width of the window and follows it when the window
  is made wider or narrower; the field of the name takes the room that is
  left beside the field of the ending, so the whole name is seen.
  When a file is thrown away, deleted or moved away, the file that takes
  its place is picked out, so that the hand stays where it was. A file that
  is renamed keeps the selection under its new name.
* **Picking many files** – many files can be picked out with a band of the
  mouse: hold the left button down on a file and drag it over the others.
  The files that lie in the band are highlighted while the button is held
  down, and they are picked out when the button is let go. With the control
  key they join the files that are already picked out, with the shift key the
  band stretches the selection from the file that was picked out last.
  A quick drag of the mouse carries the file instead, as it always did.
* **Dragging files** – a file that is dragged onto a folder is moved there,
  with the control key it is copied. Files that are dragged out of the
  window are carried to the other programs: their addresses are given to
  them, so that a file can be let go of in a chat, in a text editor or in
  another file manager. A file that is not picked is dragged on its own, the
  files that are picked are dragged together. The folders of the tree can be
  dragged out as well.
  Files that are dragged in from another program are copied into the folder
  that is shown, with the control key they are moved there.
* **Archives** – the entries *Extract to a new folder*, *Extract here* and
  *Extract to* of the menu only stand there for a file that is an archive; a
  file that cannot be unpacked does not offer them. *Extract to a new folder*
  makes a folder beside the archive that has the name of the archive and puts
  the files of the archive into it. Files that are already in the place are
  not replaced, and an archive that holds symbolic or hard links is refused.
  Beside the zips, the tars and the 7z
  archives, the rar archives are read as well. A rar archive can be made too,
  when the `rar` program is installed; the other formats are made with the
  tools the system already has. A zip, 7z or rar archive can be locked with a
  password when it is made, and an archive that is locked asks for its
  password when it is read or unpacked; the tar formats cannot hold one.
  *Open with* offers the archive viewer of batik
  for an archive as well. Picking it with *Always* keeps it as the choice for
  archives; when another application is the default of the kind of archive,
  opening the archive is handed to that application instead.
* **The text editor** – files are opened in a window of their own with the
  words of a program picked out in colours. Ctrl+S saves the file, Ctrl+W
  closes the window, Ctrl+Z takes a step back and Ctrl+Shift+Z or Ctrl+Y a
  step forward. Ctrl+F opens the search under the header and Ctrl+H opens it
  with the field for the words that take the place of the found words. Enter
  goes to the next place, F3 and Shift+F3 walk through the places in either
  direction, and Escape closes the search. The buttons of the search replace
  one place or all of them at once. Words are picked out with the mouse by
  dragging over them or with the shift key and the arrow keys; Shift and a
  click reaches from the cursor to the place of the pointer, Ctrl+A picks out
  the whole file, Ctrl+C and Ctrl+X put the picked words on the clipboard or
  take them out of the file, Ctrl+V writes the clipboard at the cursor, and
  Escape lets the selection go. A letter or Return takes the place of the
  picked words. Long lines are broken at the edge of the window; the button
  beside *Format* in the header or Alt+Z turns this off and on, and a line
  that is not broken can be read by moving the view to the side.
* **The viewer of the archives** – opening an archive shows what is in it, the
  files with the whole way they stand in the archive, their size and the date
  they were made, without unpacking it. A field above the list narrows the
  files down to those whose names hold the words that are typed; Ctrl+F goes
  to it and Escape lets the filter go. The columns of the list can be sorted
  by clicking on them. A click chooses one file, Ctrl adds or takes one, Shift
  chooses a range, and the arrow keys, Home, End, Page Up and Page Down walk
  through the files. Ctrl+A chooses every file that is shown, Ctrl+Shift+A
  lets them all go, Space chooses the file under the keys, and Return unpacks
  the chosen files into a folder of their own. The same can be done with the
  buttons above the list, and the archive as a whole can be unpacked into a
  folder of its own as well. *Save selected to…* asks the XDG desktop portal
  where to save: one chosen file opens the save dialog and lands under the
  exact name that is typed there, while a chosen folder or several chosen
  entries open a folder chooser and keep their places in the archive.
  Passwords, replacing files that are already there, safe names and links
  work the same way as for the other ways of unpacking.
* **Sorting** by name, size, modification time, type or extension, ascending
  or descending, with folders optionally kept on top. Sorting by type is the
  default. Under *Other* stand the sorts by the frame height, the frame width,
  the bit rate, the dimensions, the duration, the creation time, the place and
  the permissions. The sort button of the strip opens the same list.
* **Per folder view settings** – the view mode, the tree of the folders and
  the sort order are remembered for every folder that differs from the
  default; folders that match the default are not stored at all.
* **Tabs** – open several folders at once, drag tabs to arrange them, and keep
  each tab's folder and search query independently. The files that are picked
  out belong to the tab they were picked out in, so every tab shows its own
  files when it is shown again. Startup folders can be configured in Settings
  to open on the next launch only or on every launch.
* **Editable file types** – the sidebar filters are file types you own. Press
  the pencil next to *File types* to rename a type, change its icon, add or
  remove file extensions, or add and delete whole types. The types in the
  sidebar are switches: several of them can be on at the same time, so the
  files of more than one type are shown together. *All files* turns every
  type off again.
* **Date filter** – show only the files by the date they were created or by the
  date they were modified. Both dates can be used at the same time, each one
  with its own period of time: the last hour, the last 3, 12 or 24 hours,
  today, yesterday, the last 7, 30 or 90 days, this or last month, this or
  last year, or a custom range of dates that lies between two days, after one
  day or before one day. The filter is a panel next to the search field, the
  periods are listed in the sidebar where the active one can be picked.
* **Time periods editor** – add and edit time periods (last N minutes, hours,
  days, weeks or months) from the toolbar.
* **Tree of the folders** – a tree of the folders stands on the left of the
  views. The first button of the view switcher in the title bar turns it on
  and off, the setting *Default tree* decides what a folder that was never
  opened looks like. The tree holds the path to the folder that is shown and
  the folders below it, they are read when they are opened. The left and
  right arrow keys open and close the folders and move between the tree and
  the files, the up and down arrow keys move through the tree. The view that
  is picked – list, details, grid or compact – is always shown on the right.
* **Details view with the columns of the file type** – the columns of the
  details view follow the file types that are picked in the sidebar: pictures
  bring the size of the picture, videos the bitrate and the length, audio the
  bitrate, and every type the date the file was created. With several types
  on, the columns of all of them are shown. The size of the picture, the
  bitrate and the length are read from the header of the file.
  A right click on the title of a column opens its menu: the files can be
  put in order by that column, the column can be hidden or moved to the
  left or to the right, a column that is missing can be added from a list
  beside the menu, and the panel of the columns opens. The columns that
  hold a date always stand at the end of the view.
  The place of a file is not written under its name any more: the address
  bar says where the files are, and while searching the column of the place
  says where each result lives. A link still shows where it points to,
  that is told nowhere else.
* **Grid view with resizable tiles** – `Ctrl` + mouse wheel makes the tiles
  of the grid bigger or smaller.
* **Interface languages** – the whole interface can be switched between
  English, Arabic, German, Spanish, French, Italian, Portuguese, Russian,
  Turkish and Chinese (Settings → Language). Arabic is a right to left
  language: the text of the interface follows the writing direction while
  file names always stay aligned with the layout, never pushed to the other
  side by their own script.
* **Navigation** with breadcrumbs, back/forward/up history, sidebar places,
  mounted devices with free space, and a status bar. The mark and the name
  of the app stand at the beginning of the status bar.
* **Devices** – the sidebar shows the drives that are plugged in: the ones
  that are mounted, with the room they have left, and the ones that are not
  mounted yet. A click mounts a device that is not mounted, a right click
  offers to mount it, to unmount it or to take it out of the machine. The
  disk manager of the desktop does the work, so that the rules of the system
  are kept.
* **Disk manager** – the drive button in the devices panel opens the disk
  manager. It lists every NVMe, NGFF/M.2, SATA, SSD and USB drive with its
  partitions, size, filesystem, label and mount point. Unmounted disks can be
  given a GPT partition table, new partitions can be added with a size such
  as `512M`, `4G` or `25%` (or empty for the rest of the disk), partitions
  can be deleted, and a partition or an empty whole disk can be formatted.
  The filesystems are ext4, Btrfs, XFS, F2FS, NTFS, exFAT, FAT32, UDF, ZFS
  and bcacheFS. Every change asks for confirmation, needs the administrator
  password through the normal prompt, and is refused for the disk the system
  runs from or for mounted/swap partitions. Formatting uses the tools
  installed on the system; the dialog says which tool is missing.
* **File dialog for other apps** – with the optional portal backend in
  `portal/`, Batik can serve the `xdg-desktop-portal` file chooser of the
  whole desktop, so the save and open dialogs of browsers and other apps
  come from Batik. The save dialog holds the name and the extension in
  separate boxes.

## The portal file chooser (optional)

Run `./portal/install.sh` to let Batik answer the `FileChooser` portal
instead of the GTK backend. It installs `batik.portal` and a D-Bus service
file for the current user and sets `org.freedesktop.impl.portal.FileChooser=batik`
in `~/.config/xdg-desktop-portal/portals.conf`, then restarts the portal
frontend. Only the file chooser is taken over; every other portal keeps
its backend. The dialog itself is drawn with Quickshell, in Batik's own
look — a small Rust program only answers the portal on D-Bus and opens
the Quickshell window (the quickshell binary of this repository, under
`.vendor/`, is used when no `quickshell` is on the path). In the save dialog the file name
and its extension stand in separate boxes — the extension is prefilled
from the name the app suggests and can be edited on its own; a compound
ending such as `.tar.gz` is kept whole. To go back, set the `FileChooser` line in
`portals.conf` to `gtk` again and restart `xdg-desktop-portal`.
On systems where the session bus does not notice new service files at
once (dbus-broker), a fresh login may be needed before the backend can
be activated.

## Requirements

* [fish](https://fishshell.com) (the `start` launcher is a fish script) – `sudo pacman -S fish`
* [QuickShell](https://quickshell.org) (0.3 or newer) – `sudo pacman -S quickshell`
* Qt 6 with `qt6-declarative`, `qt6-controls` and `qt6-svg`
* Rust (to rebuild the helper and the portal backend): `sudo pacman -S rust`

The disk manager uses `lsblk` and `sgdisk` (from `util-linux` and `gptfdisk`).
Formatting uses `e2fsprogs`, `btrfs-progs`, `xfsprogs`, `f2fs-tools`,
`ntfs-3g`, `exfatprogs`, `dosfstools`, `udftools`, `zfs-utils` (ZFS) and
`bcachefs-tools` (bcacheFS) as needed; the disk manager reports when a tool
is not installed.

If quickshell is not installed system-wide, a copy is vendored in
`.vendor/` and `start` picks it up automatically.

## Running

```sh
~/file-manager/start
```

The first run builds the helper if `bin/batik-helper` is missing:

```sh
cd ~/file-manager/helper && cargo build --release
```

A desktop entry is provided in `batik.desktop`; copy it to
`~/.local/share/applications/` and adjust the path if you move the app.
The entry must run `start`, and `start` must be executable.

The mark of the app is `icons/batik.svg`. Copy it to
`~/.local/share/icons/hicolor/scalable/apps/batik.svg`, so that the
desktop can find it, and the entry of the app points to it with
`Icon=batik`.

The panel of the desktop looks for the mark of a running window by the
name the app has in the session. QuickShell carries the name
`org.quickshell`, so a small entry with that name tells the panel which
mark belongs to the windows of batik:

```desktop
[Desktop Entry]
Type=Application
Name=Batik
Icon=batik
Exec=/home/linux/file-manager/start
Terminal=false
NoDisplay=true
```

Save it as `~/.local/share/applications/org.quickshell.desktop`. It stays
out of the menus (`NoDisplay`); it is only there for the panel. When the
app is given another name in the session (`QS_APP_ID`), the entry has to
carry that name instead.

The settings are kept in `~/.config/batik/settings.json`. The previous
version is kept beside it as `settings.json.bak`, and is used when the
settings file is ever missing or cut short.

The settings are only written when they could be read. A program that
starts before the helper is ready keeps its values to itself rather than
writing the defaults over the ones of the user.

Only one copy of Batik runs at a time. Starting it again while it is open
does nothing, so a second copy cannot write the settings it has over the
settings of the copy you are using.

## Layout

```
file-manager/
├── shell.qml            root object of the QuickShell configuration
├── start                launcher (builds the helper on demand)
├── batik.desktop       desktop entry
├── bin/batik-helper     compiled helper (zero dependencies)
├── helper/              Rust sources for the helper
│   ├── src/main.rs      commands, file list, settings
│   ├── src/media.rs     size of pictures, bitrate and length of media files
│   └── src/theme.rs     colour scheme, accent colour and icon theme
├── lib/                 QML singletons
│   ├── Theme.qml        palette and metrics
│   ├── Config.qml       user preferences + persistence
│   ├── Helper.qml       process bridge to batik-helper
│   ├── Fs.qml           directory state, filtering, sorting, file operations
│   ├── Icons.qml        icon lookup
│   ├── System.qml       the theme of the desktop: colours and icons
│   ├── I18n.qml         interface languages and translations
│   ├── Measure.qml      text measurement for the views
│   └── Format.qml       size/date formatting
├── ui/                  windows and components
│   ├── MainWindow.qml   the application window
│   ├── TitleBar.qml     title bar, tabs, window controls, button strip
│   ├── AddressBar.qml   breadcrumbs, editable location bar and search
│   ├── Toolbar.qml      reorderable button strip of the title bar
│   ├── Sidebar.qml      places, file types, devices
│   ├── StatusBar.qml    the mark of the app, item counts and current path
│   ├── ViewArea.qml     the tree of the folders and the four views
│   ├── TreePane.qml     the tree of the folders
│   ├── ListMode.qml     DetailsMode.qml  GridMode.qml  CompactMode.qml
│   ├── SettingsPanel.qml
│   ├── ShortcutSettingsPanel.qml   keyboard shortcut management
│   ├── CategoryEditor.qml  editor for the sidebar file types
│   ├── PeriodEditor.qml    the date filter panel
│   ├── PeriodEditorWindow.qml  stand-alone time periods editor
│   ├── DateFilterRow.qml   one date of a period, with its period of time
│   ├── Dialogs.qml      rename / delete / move / copy / about
│   └── App*.qml         small reusable controls (button, slider, switch, …)
├── icons/               SVG icon set (ui, uiw, type) and batik.svg, the mark of the app
└── tools/gen-icons.sh   regenerates the icon set
```

## The helper binary

QML cannot list directories, so batik talks to `bin/batik-helper`, a small
Rust program that uses nothing but the standard library. It prints one line of
JSON per invocation:

```sh
batik-helper list ~/Pictures
batik-helper complete <text> <cwd> [limit]  # matching folders for the location bar
batik-helper stat ~/Pictures/a.png
batik-helper mkdir ~/Pictures/new
batik-helper newfile ~/Pictures/notes.txt
batik-helper rename <src> <dst>
batik-helper copy <src> <dst>
batik-helper move <src> <dst>
batik-helper edit <path>         # $EDITOR, falls back to xdg-open
batik-helper trash <path>        # XDG trash specification
batik-helper delete <path>       # permanent
batik-helper compress <format> <dest> <path>...  # zip, tar, tar.gz, 7z, rar
batik-helper extract-here <path>
batik-helper extract-to <path> <dest>
batik-helper extract-to-folder <path>   # a folder of its own beside it
batik-helper archive-list <path>        # the files an archive holds
batik-helper archive-save-conflicts <path> <dest> [names...]
batik-helper archive-save <path> <dest> [names...]
batik-helper archive-save-file-conflicts <path> <entry> <dest>
batik-helper archive-save-file <path> <entry> <dest>
batik-helper portal-save-file <title> <current-name> [current-folder]
batik-helper portal-save-folder <title> [current-folder]
batik-helper thumbnail <path> <out> [size]
batik-helper open <path>         # xdg-open
batik-helper places              # standard directories that exist
batik-helper mounts              # mounted volumes with free space
batik-helper devices             # the drives that are plugged in
batik-helper mount <device>      # mount a drive
batik-helper unmount <device>    # unmount a drive
batik-helper eject <device>      # take a drive out, it is powered off
batik-helper disks               # physical disks, partitions and format tools
batik-helper disk-gpt <disk>     # write a GPT partition table
batik-helper disk-add <disk> <size> [filesystem] [label]
batik-helper disk-delete <partition>
batik-helper disk-format <device> <filesystem> [label]
batik-helper system              # colour scheme, accent colour and icon theme
batik-helper icons <name>...     # the icons of the icon theme of the desktop
batik-helper icon-themes         # the icon themes that are installed
batik-helper config get settings
batik-helper config set settings '{"fontSize":14}'
```

`copy` and `move` take a directory as their destination, the files keep their
name in it. A destination that is not there is refused, it would put every
file of a selection in the same place.

`icons` looks the icons up in the icon theme of the desktop. With
`--theme=<name>` it looks them up in another theme, `--exact` uses that theme
as it is instead of taking the dark one of it when the interface is dark.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `Alt+Left` / `Alt+Right` / `Alt+Up` | back, forward, parent folder |
| `Left` / `Right` | tree: open and close folders, move between tree and files |
| `Up` / `Down` | tree: move through the tree |
| `Ctrl+1` … `Ctrl+4` | list, details, grid, compact view |
| `Ctrl+N` | new folder |
| `Ctrl+T` / `Ctrl+W` | new tab / close current tab |
| `Ctrl+F` | focus search |
| `F5` | refresh |
| `Ctrl+C` / `Ctrl+X` / `Ctrl+V` | copy / cut / paste |
| `Ctrl+Shift+C` / `Ctrl+Shift+X` | copy to… / move to… |
| `Ctrl+A` | select all |
| `Ctrl+Shift+H` | toggle hidden files |
| `Ctrl+,` | settings |
| `Ctrl+Q` | quit |
| `F2` | rename selection |
| `Delete` | delete selection (trash or permanently) |
| `Escape` | close dialog / clear selection |

All shortcuts are customisable in the shortcuts panel — open it from the
toolbar (shortcuts icon) or from Settings → Keyboard shortcuts.
