# Maintainer: Batik <noreply@github.com>
pkgname=batik
pkgver=1.0
pkgrel=11
pkgdesc="Batik file manager with photo, video and archive viewers and an xdg-desktop-portal file chooser"
arch=('x86_64')
url="https://github.com/0free/batik-file-manager"
license=('GPL-3.0-or-later')
depends=('quickshell' 'hicolor-icon-theme')
makedepends=('cargo' 'rust')
optdepends=(
    'ffmpeg: video thumbnails and video playback'
    'ffprobe: video and audio information'
    'ffmpegthumbnailer: faster video thumbnails'
    'p7zip: 7z archives'
    'unzip: extract zip archives'
    'zip: create zip archives'
    'tar: tar archives'
    'xdg-desktop-portal: let other applications use the Batik file dialog'
    'gptfdisk: partition disks in the disk manager (GPT)'
    'e2fsprogs: ext4 formatting and filesystem tools'
    'btrfs-progs: Btrfs formatting and management'
    'xfsprogs: XFS formatting and management'
    'f2fs-tools: F2FS formatting and management'
    'ntfs-3g: NTFS formatting and mounting'
    'exfatprogs: exFAT formatting and repair'
    'dosfstools: FAT32 formatting'
    'udftools: UDF formatting'
    'zfs-utils: ZFS pools and formatting'
    'bcachefs-tools: bcacheFS formatting'
)
source=("$pkgname-$pkgver.tar.gz::https://github.com/0free/batik-file-manager/archive/refs/tags/v$pkgver.tar.gz")
sha256sums=('7a492ca79e64c9c0bed7497c898bd83fb5bb8171e7c15bd5b7dcad8d300fff79')

build() {
    cd "$srcdir/batik-file-manager-$pkgver"
    cargo build --release --locked --manifest-path helper/Cargo.toml
    cargo build --release --locked --manifest-path portal/Cargo.toml
}

package() {
    cd "$srcdir/batik-file-manager-$pkgver"

    install -Dm755 start "$pkgdir/usr/lib/batik/start"
    install -d "$pkgdir/usr/bin"
    ln -s /usr/lib/batik/start "$pkgdir/usr/bin/batik"

    install -Dm755 helper/target/release/batik-helper \
        "$pkgdir/usr/lib/batik/bin/batik-helper"

    install -Dm644 shell.qml "$pkgdir/usr/lib/batik/shell.qml"

    cp -r lib "$pkgdir/usr/lib/batik/lib"
    cp -r ui "$pkgdir/usr/lib/batik/ui"
    cp -r icons "$pkgdir/usr/lib/batik/icons"

    install -Dm644 README.md "$pkgdir/usr/share/doc/$pkgname/README.md"
    install -Dm644 LICENSE "$pkgdir/usr/share/licenses/$pkgname/LICENSE"

    install -Dm644 icons/batik.svg \
        "$pkgdir/usr/share/icons/hicolor/scalable/apps/batik.svg"
    install -Dm644 icons/ui/archive.svg \
        "$pkgdir/usr/share/icons/hicolor/scalable/apps/batik-archive.svg"
    install -Dm644 icons/ui/image.svg \
        "$pkgdir/usr/share/icons/hicolor/scalable/apps/batik-photo.svg"
    install -Dm644 icons/ui/videoframe.svg \
        "$pkgdir/usr/share/icons/hicolor/scalable/apps/batik-video.svg"

    for entry in batik.desktop batik-photo-viewer.desktop \
        batik-video-player.desktop batik-archive.desktop; do
        name=${entry%.desktop}
        sed -e 's|/home/linux/file-manager/start|/usr/bin/batik|g' \
            -e '/^Path=/d' \
            -e 's|Icon=/home/linux/file-manager/icons/ui/archive.svg|Icon=batik-archive|' \
            -e 's|Icon=/home/linux/file-manager/icons/ui/image.svg|Icon=batik-photo|' \
            -e 's|Icon=/home/linux/file-manager/icons/ui/videoframe.svg|Icon=batik-video|' \
            "$entry" > "$srcdir/$name.desktop"
        install -Dm644 "$srcdir/$name.desktop" \
            "$pkgdir/usr/share/applications/$entry"
    done

    # The portal backend and its dialog. Run /usr/lib/batik/portal/install.sh
    # to make Batik the file dialog of the user's session.
    install -Dm755 portal/target/release/batik-filechooser \
        "$pkgdir/usr/lib/batik/portal/batik-filechooser"
    install -Dm755 portal/install.sh \
        "$pkgdir/usr/lib/batik/portal/install.sh"
    install -m644 portal/ChooserWindow.qml portal/batik.portal \
        portal/org.freedesktop.impl.portal.desktop.batik.service.template \
        "$pkgdir/usr/lib/batik/portal/"
}
