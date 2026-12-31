#!/bin/sh
# Install Batik as the xdg-desktop-portal FileChooser backend.
# Browsers and other apps then get Batik's save dialog, with the file
# name and the extension in boxes of their own. Only the FileChooser
# interface is taken over; everything else keeps its backend.
# Run again to update. To undo, put "gtk" back on the FileChooser
# line of ~/.config/xdg-desktop-portal/portals.conf and restart
# xdg-desktop-portal (or log out and back in).
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root_dir=$(CDPATH= cd -- "$here/.." && pwd)
portals_dir="$HOME/.local/share/xdg-desktop-portal/portals"
services_dir="$HOME/.local/share/dbus-1/services"
conf="$HOME/.config/xdg-desktop-portal/portals.conf"

tmp_conf=""
cleanup() {
    [ -z "$tmp_conf" ] || rm -f "$tmp_conf"
}
trap cleanup 0 1 2 15

mkdir -p "$portals_dir" "$services_dir" "$(dirname -- "$conf")"

# The dialog asks bin/batik-helper for folders, places and mounts. Build
# it beside the backend when this is a fresh source tree.
helper_bin="$root_dir/bin/batik-helper"
helper_dir="$root_dir/helper"
helper_needs_build=0
if [ ! -x "$helper_bin" ]; then
    helper_needs_build=1
elif [ -f "$helper_dir/Cargo.toml" ]; then
    for source in "$helper_dir/src/"*.rs "$helper_dir/Cargo.toml" "$helper_dir/Cargo.lock"; do
        [ -f "$source" ] || continue
        if [ "$source" -nt "$helper_bin" ]; then
            helper_needs_build=1
            break
        fi
    done
fi
if [ "$helper_needs_build" -eq 1 ]; then
    if [ ! -f "$helper_dir/Cargo.toml" ]; then
        echo "batik: helper binary is missing and helper sources were not found" >&2
        exit 1
    fi
    if ! command -v cargo >/dev/null 2>&1; then
        echo "batik: helper binary is missing and cargo is unavailable" >&2
        exit 1
    fi
    (cd "$helper_dir" && cargo build --release --locked)
    mkdir -p "$root_dir/bin"
    tmp_bin="$(mktemp "$root_dir/bin/.batik-helper.XXXXXX")"
    cp "$helper_dir/target/release/batik-helper" "$tmp_bin"
    chmod 755 "$tmp_bin"
    mv -f "$tmp_bin" "$helper_bin"
fi

# The backend is a Rust program; build it when it is missing or its
# sources are newer than the copy the service starts.
needs_build=0
if [ ! -x "$here/batik-filechooser" ]; then
    needs_build=1
else
    for source in "$here/batik-filechooser.rs" "$here/Cargo.toml" "$here/Cargo.lock"; do
        [ -f "$source" ] || continue
        if [ "$source" -nt "$here/batik-filechooser" ]; then
            needs_build=1
            break
        fi
    done
fi
if [ "$needs_build" -eq 1 ]; then
    if ! command -v cargo >/dev/null 2>&1; then
        echo "batik: cargo is unavailable, cannot build the portal backend" >&2
        exit 1
    fi
    (cd "$here" && cargo build --release --locked)
    tmp_bin="$(mktemp "$here/.batik-filechooser.XXXXXX")"
    cp "$here/target/release/batik-filechooser" "$tmp_bin"
    chmod 755 "$tmp_bin"
    mv -f "$tmp_bin" "$here/batik-filechooser"
fi

cp "$here/batik.portal" "$portals_dir/batik.portal"
escaped_here=$(printf '%s' "$here" | sed 's/[\\"]/\\&/g')
{
    printf '[D-BUS Service]\n'
    printf 'Name=org.freedesktop.impl.portal.desktop.batik\n'
    printf 'Exec="%s/batik-filechooser"\n' "$escaped_here"
} > "$services_dir/org.freedesktop.impl.portal.desktop.batik.service"

# Add or update the key inside [preferred], creating the group when the
# file is new or lacks one. Keys in any other group are left untouched.
touch "$conf"
tmp_conf="$(mktemp "$conf.XXXXXX")"
awk -v setting='org.freedesktop.impl.portal.FileChooser=batik' '
function close_pref() {
    if (in_pref && !set)
        print setting
    in_pref = 0
}
BEGIN { in_pref = 0; seen_pref = 0; set = 0 }
/^[[:space:]]*\[/ {
    if (in_pref)
        close_pref()
    if ($0 ~ /^[[:space:]]*\[preferred\][[:space:]]*$/) {
        in_pref = 1
        seen_pref = 1
    }
    print
    next
}
in_pref && /^[[:space:]]*org\.freedesktop\.impl\.portal\.FileChooser[[:space:]]*=/ {
    print setting
    set = 1
    next
}
{ print }
END {
    if (in_pref && !set)
        print setting
    if (!seen_pref) {
        print "[preferred]"
        print setting
    }
}
' "$conf" > "$tmp_conf"
chmod 644 "$tmp_conf"
mv -f "$tmp_conf" "$conf"
tmp_conf=""

# The portal reads its configuration at startup; starting it again
# picks the new backend up without a new login. It comes back on its
# own when the next app asks.
restarted=0
if command -v systemctl >/dev/null 2>&1; then
    if systemctl --user try-restart xdg-desktop-portal.service >/dev/null 2>&1; then
        restarted=1
    fi
fi
if [ "$restarted" -eq 0 ]; then
    pkill -f '(^|/)xdg-desktop-portal$' 2>/dev/null || true
fi

echo "Batik is now the file dialog of other apps (FileChooser=batik)."
echo "Undo: set FileChooser=gtk in $conf and restart xdg-desktop-portal."
