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
portals_dir="$HOME/.local/share/xdg-desktop-portal/portals"
services_dir="$HOME/.local/share/dbus-1/services"
conf="$HOME/.config/xdg-desktop-portal/portals.conf"

mkdir -p "$portals_dir" "$services_dir" "$(dirname -- "$conf")"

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
    (cd "$here" && cargo build --release)
    tmp_bin="$(mktemp "$here/.batik-filechooser.XXXXXX")"
    cp "$here/target/release/batik-filechooser" "$tmp_bin"
    chmod 755 "$tmp_bin"
    mv -f "$tmp_bin" "$here/batik-filechooser"
fi

cp "$here/batik.portal" "$portals_dir/batik.portal"
sed "s|%DIR%|$here|g" \
    "$here/org.freedesktop.impl.portal.desktop.batik.service.template" \
    > "$services_dir/org.freedesktop.impl.portal.desktop.batik.service"

touch "$conf"
if grep -q '^org\.freedesktop\.impl\.portal\.FileChooser=' "$conf"; then
    sed -i 's|^org\.freedesktop\.impl\.portal\.FileChooser=.*|org.freedesktop.impl.portal.FileChooser=batik|' "$conf"
else
    printf 'org.freedesktop.impl.portal.FileChooser=batik\n' >> "$conf"
fi

# The portal reads its configuration at startup; starting it again
# picks the new backend up without a new login. It comes back on
# its own when the next app asks.
pkill -f '^/usr/lib/xdg-desktop-portal$' 2>/dev/null || true

echo "Batik is now the file dialog of other apps (FileChooser=batik)."
echo "Undo: set FileChooser=gtk in $conf and restart xdg-desktop-portal."
