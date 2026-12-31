# Batik

**A modern file manager for Wayland**, built with [Quickshell](https://quickshell.org) QML and a small, zero-dependency Rust helper.

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Latest release](https://img.shields.io/github/v/release/0free/batik-file-manager?label=release)](https://github.com/0free/batik-file-manager/releases)
[![Platform: Linux / Wayland](https://img.shields.io/badge/platform-Linux%20%7C%20Wayland-informational)](https://wayland.freedesktop.org/)

Batik is a complete file-management workspace: a fast four-view file manager, photo and video viewers, an archive viewer with portal-aware saving, a syntax-highlighted text editor, a guarded disk and partition manager, and an optional XDG desktop portal file chooser — all in one application.

The interface is QML; filesystem access, media probing, archive handling and disk operations live in the Rust `batik-helper` binary. There is no Python, Node.js, npm or `node_modules` in the stack.

## Highlights

- **Four file views** — List, Details, Grid and Compact, with configurable scroll direction, zoom, resizable tiles, per-type detail columns and full-name layout.
- **Fast navigation** — tabs, editable breadcrumbs with path auto-completion, folder tree, history, type-to-select and whole-tree search with filters.
- **Complete file operations** — copy, move, rename, new folder/file, trash and permanent delete, drag-and-drop in and out of the window, band selection, overwrite confirmation and a persistent background transfer queue with progress and speed.
- **Rich organization** — editable file types as multi-select sidebar filters, date filters and custom time periods, sorting, hidden-file handling, and per-folder view/sort/tree settings.
- **Built-in viewers and tools** — photo viewer, video player, archive browser/extractor, text editor and recursive folder details.
- **Disk manager** — GPT initialization, partition creation/deletion and filesystem formatting with system-disk protections and administrator prompts.
- **Desktop integration** — system light/dark mode, accent colour and icon-theme following; selectable icon themes; 10 interface languages with right-to-left support; optional `xdg-desktop-portal` file chooser.

## Features

### File manager

- **Views**
  - **List** — one row per entry, flowing into columns.
  - **Details** — name, size, type, modified time, permissions and file-type-specific columns such as image dimensions, video duration/bitrate and creation time. Columns can be shown, hidden, reordered or sorted from their header menu.
  - **Grid** — tiles with optional image previews; tile widths follow the selected thumbnail size and `Ctrl` + mouse wheel zooms the grid.
  - **Compact** — dense, multi-column rows.
- **Navigation**
  - Clickable breadcrumb path bar; double-click or right-click to edit or paste a path.
  - Path auto-completion for absolute/relative paths, `~` and dot-folders.
  - Back/forward/up history, sidebar places, mounts and devices.
  - Folder tree with keyboard navigation.
- **Tabs** — up to 20 open folders, drag to reorder, independent search and selection per tab; `Alt+1`–`Alt+9` and `Alt+0` switch the first ten tabs.
- **Search** — search the current folder or include all sub-folders; filter folders/files, use plain case-insensitive text or regular expressions, and open a result's containing folder from its context menu.
- **Type-to-select** — typing selects matching visible entries case-insensitively and cycles around the folder.
- **Selection and dragging**
  - Rubber-band selection with `Ctrl` to add and `Shift` to extend.
  - Drag files onto folders to move them (`Ctrl` copies); drag files or tree folders out to other applications.
  - Drag files or folders in from other applications to copy them into the current folder (`Ctrl` moves).
- **File operations**
  - Rename, new folder, new file, copy, move, trash and permanent delete, open with, and details.
  - Rename dialogs split name and extension into separate fields.
  - Protected files/folders and disk operations request the administrator password when needed.
  - Background copy/move/delete queue continues when the window closes; the floating progress indicator shows file count, current file, bytes, phase, speed, pause/resume and cancel actions, and waiting operations can be cancelled, reordered or forced to perform in parallel.
- **Details view and columns**
  - File-type columns follow the filters active in the sidebar; several filters can be combined.
  - Date columns stay at the end; the place column appears while searching; links show their target.
- **Sidebar**
  - Places, mounted devices with free space, and unmounted drives that can be mounted, unmounted or ejected.
  - Editable file types: rename types, change icons, add/remove extensions, create or delete types.
  - Date filters with built-in periods and custom ranges (`last hour`, `today`, `last 7/30/90 days`, months, years, custom before/after/between).
  - Time-period editor for custom periods.
- **Views and settings**
  - Per-folder view mode, folder-tree and sort settings; folders matching the default are not stored.
  - Startup folders for next launch or every launch.
  - Toolbar buttons can be reordered, toggled or hidden, and placed in the title bar, beside places, or under one menu button.
  - Dark/light theme, nine accent colours, font/icon sizes, spacing, title-bar/row heights, corner radius, default view/sort, filters, sidebar, status bar and more.
  - Hide/show dot-files (top or bottom), show/hide extensions, folders-first, status bar and image previews.

### Viewers and tools

- **Photo viewer** — pictures beside the files or in their own window, thumbnail strip, quick low-resolution preview followed by the sharp image, resizable strip, previous/next navigation and a context menu for opening, editing, copying the image/path, opening with another app, renaming, copying, moving, trashing or deleting. Deleting/moving the current picture advances to the next one. Drop images onto the viewer to navigate through those images.
- **Video player** — previous/next looping through the folder, frame-size modes (native, 2×, fit, fullscreen) and clean end-of-video handling. Drop videos onto the player to play them as a list.
- **Archive viewer**
  - Browse zip, tar, tar.gz/bz2/xz, 7z, rar and single compressed files without unpacking.
  - Folders implied by archive paths are shown as real folder rows with icons and item counts.
  - Filter, sort, select ranges or all, extract selected or whole archive, extract here, or extract to a new folder.
  - Drop files or folders onto the window to add them to the open archive; entries with the same name are updated. Drag selected entries out of the archive window onto a folder in the file view to extract them there. Rename a selected entry with `F2` or the toolbar button, and delete selected entries with `Delete` or the toolbar button.
  - *Save selected to…* uses the XDG desktop portal: a single file keeps the exact name chosen in the save dialog; folders and multiple selections use a folder chooser and preserve archive paths.
  - Passwords for encrypted archives, conflict confirmation on existing files, safe-path checks and links validation.
- **Text editor** — standalone editor window with syntax highlighting, `Ctrl+S` save, undo/redo, find/replace, next/previous match, selection shortcuts and line-wrap toggle.
- **Details** — recursive folder size and counts, permissions, timestamps, plus media metadata (dimensions, duration, bitrate) for files.

### Disk manager and devices

- Lists physical NVMe, SATA/SSD/HDD and USB drives with partitions, sizes, filesystems, labels and mount points.
- Unmounted disks can be initialized with GPT, partitions can be added with sizes such as `512M`, `4G`, `25%` or empty for the remaining space, and deleted.
- New partitions can choose an optional sector/LBA size and block size from menus where the chosen filesystem supports them; Automatic uses each formatting tool's default.
- Partitions or empty whole disks can be formatted as **ext4, Btrfs, XFS, F2FS, NTFS, exFAT, FAT32, UDF, ZFS**, **bcacheFS** or **ReFS**.
- Changes require confirmation and the administrator password. The system disk/partition, mounted volumes, swap and holders (such as LUKS/LVM descendants) are protected.
- Missing formatting tools are reported by name.
- Newly formatted internal disks and partitions appear in the sidebar/devices panel, including unmounted volumes; formatting triggers a udev/udisks refresh.
- The disk manager stays open when clicking outside and closes with its **X** button or `Escape`.
- Mount, unmount and eject actions use the desktop's `udisks2`/`udisksctl` integration.

### Desktop integration

- Follows the desktop's light/dark colour scheme, accent colour and icon theme through freedesktop configuration and icon-theme lookup, with Batik's icons as fallback.
- Any installed icon theme can also be selected explicitly.
- Interface languages: English, Arabic, German, Spanish, French, Italian, Portuguese, Russian, Turkish and Chinese; Arabic switches layout direction to right-to-left while file names keep layout alignment.
- Optional XDG desktop portal backend for file open/save dialogs.

## Installation

### Arch Linux package

Download the latest package from the [v1.0 release](https://github.com/0free/batik-file-manager/releases/tag/v1.0) — **`batik-1.0-10-x86_64.pkg.tar.zst`** — and install it:

```sh
sudo pacman -U batik-1.0-10-x86_64.pkg.tar.zst
```

The package installs `/usr/bin/batik`, desktop entries, icons, the helper binary and the portal backend under `/usr/lib/batik/portal/`. Launch Batik from your application menu or with `batik`.

### From source

```sh
git clone https://github.com/0free/batik-file-manager.git
cd batik-file-manager
./start
```

`start` is a POSIX `sh` launcher that works directly or when invoked from bash, fish, ash, zsh or any other shell. It builds `bin/batik-helper` on demand when it is missing or older than its Rust sources:

```sh
cargo build --release --locked --manifest-path helper/Cargo.toml
```

If Quickshell is not installed system-wide, `start` automatically uses the vendored copy in `.vendor/` when present. The desktop entries in the repository contain local paths; adjust `Exec`, `Path` and icon paths if you install them manually instead of using the package.

### Requirements

- Linux with a Wayland session.
- A POSIX shell (`/bin/sh`). The `start` launcher works from bash, fish, ash, zsh and other shells.
- [Quickshell](https://quickshell.org) 0.3 or newer, or the vendored copy.
- Qt 6 with `qt6-declarative`, `qt6-controls` and `qt6-svg`.
- Rust and Cargo to build the helper and portal backend.

Optional tools enable additional features:

| Feature | Tools |
| --- | --- |
| Mount/unmount/eject and device labels | `udisks2` (`udisksctl`), `lsblk` from `util-linux` |
| Archives | `unzip`, `zip`, `tar`, `p7zip`, `rar` (optional, for RAR creation) |
| Video thumbnails and metadata | `ffmpeg`, `ffprobe`, optional `ffmpegthumbnailer` |
| Disk manager | `gptfdisk` (`sgdisk`), `e2fsprogs`, `btrfs-progs`, `xfsprogs`, `f2fs-tools`, `ntfs-3g`, `exfatprogs`, `dosfstools`, `udftools`, `zfs-utils`, `bcachefs-tools`, ReFS tools (`mkfs.refs`) |
| Portal file chooser | `xdg-desktop-portal` |

Batik reports missing tools in dialogs instead of failing silently.

## Portal file chooser

To make Batik answer the `org.freedesktop.portal.FileChooser` interface for all applications, run:

```sh
./portal/install.sh
```

The script:

- builds the Rust portal backend if it is missing or out of date;
- installs `batik.portal` and a per-user D-Bus service;
- configures the `FileChooser` portal to use Batik in `~/.config/xdg-desktop-portal/portals.conf`;
- restarts the portal frontend.

Only the file chooser is taken over; every other portal keeps its existing backend. The dialog is drawn by Quickshell in Batik's style. In the save dialog, the file name and extension are separate fields; compound extensions such as `.tar.gz` stay together.

To restore your previous file chooser, set `FileChooser` back to `gtk` (or your original backend) in `~/.config/xdg-desktop-portal/portals.conf` and restart `xdg-desktop-portal`. On `dbus-broker` systems, a fresh login may be needed before a newly installed service is activated.

## Configuration

Settings are stored in:

```text
~/.config/batik/settings.json
```

- The previous version is kept as `settings.json.bak` and used if the main file is missing or truncated.
- Settings are only written when they could be read, so an early startup cannot overwrite user values with defaults.
- Only one copy of Batik runs at a time; starting it again while open does nothing.

## Keyboard shortcuts

All shortcuts can be changed in **Settings → Keyboard shortcuts** or from the shortcuts button in the toolbar.

| Shortcut | Action |
| --- | --- |
| `Alt+Left` / `Alt+Right` / `Alt+Up` | Back / forward / parent folder |
| `Left` / `Right` | Tree: open/close folders or move between tree and files |
| `Up` / `Down` | Tree: move through the tree |
| `Ctrl+1` … `Ctrl+4` | List, Details, Grid, Compact view |
| `Ctrl+N` | New folder |
| `Ctrl+T` / `Ctrl+W` | New tab / close current tab |
| `Ctrl+F` | Focus search |
| `F5` | Refresh |
| `Ctrl+C` / `Ctrl+X` / `Ctrl+V` | Copy / cut / paste |
| `Ctrl+Shift+C` / `Ctrl+Shift+X` | Copy to… / move to… |
| `Ctrl+A` | Select all |
| `Ctrl+Shift+H` | Toggle hidden files |
| `Ctrl+,` | Open settings |
| `Ctrl+Q` | Quit |
| `F2` | Rename selection |
| `Delete` | Trash or delete selection |
| `Escape` | Close dialog/popup or clear selection |

Shortcuts require at least one modifier (`Ctrl`, `Alt`, `Shift` or `Super`) together with a key; `F1`–`F12` and `Escape` may be used alone.

## The helper binary

QML cannot perform filesystem operations directly, so Batik calls `bin/batik-helper` — a Rust binary that uses only the standard library and prints one line of JSON per invocation.

```sh
batik-helper list ~/Pictures
batik-helper complete <text> <cwd> [limit]      # folder suggestions for the location bar
batik-helper stat ~/Pictures/a.png
batik-helper mkdir ~/Pictures/new
batik-helper newfile ~/Pictures/notes.txt
batik-helper rename <src> <dst>
batik-helper copy <src> <dst>
batik-helper move <src> <dst>
batik-helper edit <path>                       # $EDITOR, falls back to xdg-open
batik-helper trash <path>                      # XDG trash specification
batik-helper delete <path>                     # permanent delete
batik-helper compress <format> <dest> <path>...  # zip, tar, tar.gz, 7z, rar
batik-helper extract-here <path>
batik-helper extract-to <path> <dest>
batik-helper extract-to-folder <path>          # new folder beside the archive
batik-helper archive-list <path>
batik-helper archive-add <archive> <paths...>
batik-helper archive-rename <archive> <old> <new>
batik-helper archive-delete <archive> <names...>
batik-helper archive-save-conflicts <path> <dest> [names...]
batik-helper archive-save <path> <dest> [names...]
batik-helper archive-save-file-conflicts <path> <entry> <dest>
batik-helper archive-save-file <path> <entry> <dest>
batik-helper portal-save-file <title> <current-name> [current-folder]
batik-helper portal-save-folder <title> [current-folder]
batik-helper thumbnail <path> <out> [size]
batik-helper open <path>                       # xdg-open
batik-helper places                            # existing standard directories
batik-helper mounts                            # mounted volumes with free space
batik-helper devices                           # removable and formatted volumes
batik-helper mount <device>
batik-helper unmount <device>
batik-helper eject <device>
batik-helper disks                             # physical disks, partitions and tools
batik-helper disk-gpt <disk>
batik-helper disk-add <disk> <size> [filesystem] [label] [sector-size] [block-size]
batik-helper disk-delete <partition>
batik-helper disk-format <device> <filesystem> [label]
batik-helper system                            # desktop colour scheme and icon theme
batik-helper icons <name>...                   # lookup in desktop icon theme
batik-helper icon-themes                       # installed icon themes
batik-helper config get settings
batik-helper config set settings '{"fontSize":14}'
```

`copy` and `move` take a directory as destination and keep each file's name; a missing destination is refused. `icons` accepts `--theme=<name>` and `--exact` to use a specific theme as-is instead of its dark variant.

## Project layout

```text
.
├── shell.qml                 # Quickshell root configuration
├── start                     # POSIX sh launcher (bash/fish/ash/zsh); builds helper on demand
├── batik*.desktop            # desktop entries
├── PKGBUILD, .SRCINFO        # Arch package definition
├── helper/
│   ├── src/main.rs           # helper commands, listing, settings, file operations
│   ├── src/archive.rs        # archive listing and validation
│   ├── src/disks.rs          # disk detection, safety checks and formatting
│   ├── src/editor.rs, media.rs, video.rs, image.rs, ffmpeg.rs, apps.rs, theme.rs, portal.rs
│   └── Cargo.toml            # no external runtime dependencies
├── lib/                      # QML singletons: Theme, Config, Helper, Fs, Icons,
│                             # System, I18n, Format, Measure, Archive, Photos,
│                             # Videos, Editor, Disks, etc.
├── ui/                       # windows and components: MainWindow, TitleBar,
│                             # AddressBar, Toolbar, Sidebar, StatusBar, ViewArea,
│                             # List/Details/Grid/Compact modes, Dialogs, Settings,
│                             # viewers, DiskManager, editors, dialogs, controls
├── portal/                   # optional XDG portal FileChooser backend
│   ├── batik-filechooser.rs  # Rust D-Bus backend
│   ├── ChooserWindow.qml     # portal dialog
│   ├── batik.portal          # portal definition
│   └── install.sh            # per-user installer
├── icons/                    # SVG icon set and application mark
└── tools/gen-icons.sh        # icon generator
```

## Development and testing

```sh
# Helper unit tests
cargo test --locked --manifest-path helper/Cargo.toml

# Lints
cargo clippy --locked --manifest-path helper/Cargo.toml
cargo clippy --locked --manifest-path portal/Cargo.toml
qmllint lib/*.qml ui/*.qml shell.qml portal/ChooserWindow.qml

# Release builds
cargo build --release --locked --manifest-path helper/Cargo.toml
cargo build --release --locked --manifest-path portal/Cargo.toml
```

## License

Batik is licensed under the **GNU General Public License v3.0 or later** (`GPL-3.0-or-later`). See [LICENSE](LICENSE).
