#!/bin/sh

set -eu

APP_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
DEFAULT_HELPER="$APP_DIR/bin/batik-helper"
HELPER_BIN="${BATIK_HELPER:-$DEFAULT_HELPER}"
export BATIK_HELPER="$HELPER_BIN"

if [ "$HELPER_BIN" = "$DEFAULT_HELPER" ]; then
	NEEDS_BUILD=0
	if [ ! -x "$HELPER_BIN" ]; then
		NEEDS_BUILD=1
	else
		for source in "$APP_DIR"/helper/src/*.rs "$APP_DIR/helper/Cargo.toml" "$APP_DIR/helper/Cargo.lock"; do
			[ -f "$source" ] || continue
			if [ "$source" -nt "$HELPER_BIN" ]; then
				NEEDS_BUILD=1
				break
			fi
		done
	fi

	if [ "$NEEDS_BUILD" -eq 1 ]; then
		if [ ! -f "$APP_DIR/helper/Cargo.toml" ] || ! command -v cargo >/dev/null 2>&1; then
			echo "batik: helper binary is missing and cargo is unavailable" >&2
			echo "batik: install Rust or provide BATIK_HELPER=/path/to/batik-helper" >&2
			exit 1
		fi

		echo "batik: building helper…" >&2
		# Serialize concurrent launches that would otherwise build at once.
		if command -v flock >/dev/null 2>&1; then
			exec 9>"$APP_DIR/helper/.build.lock"
			flock 9
		fi
		BUILD_LOG="$(mktemp "${TMPDIR:-/tmp}/batik-build.XXXXXX")"
		trap 'rm -f "$BUILD_LOG"' EXIT HUP INT TERM
		if ! (cd "$APP_DIR/helper" && cargo build --release) >"$BUILD_LOG" 2>&1; then
			echo "batik: helper build failed:" >&2
			cat "$BUILD_LOG" >&2
			exit 1
		fi
		mkdir -p "$APP_DIR/bin"
		TMP_BIN="$(mktemp "$APP_DIR/bin/.batik-helper.XXXXXX")"
		cp "$APP_DIR/helper/target/release/batik-helper" "$TMP_BIN"
		chmod 755 "$TMP_BIN"
		mv -f "$TMP_BIN" "$HELPER_BIN"
	fi
elif [ ! -x "$HELPER_BIN" ]; then
	echo "batik: BATIK_HELPER is not executable: $HELPER_BIN" >&2
	exit 1
fi

QS=""

BUILD_LOG=""

if command -v qs >/dev/null 2>&1; then
	QS="$(command -v qs)"
elif [ -x "$APP_DIR/.vendor/root/usr/bin/quickshell" ]; then
	QS="$APP_DIR/.vendor/root/usr/bin/quickshell"
	LD_LIBRARY_PATH="$APP_DIR/.vendor/root/usr/lib:${LD_LIBRARY_PATH:-}"
	export LD_LIBRARY_PATH
	QML_IMPORT_PATH="$APP_DIR/.vendor/root/usr/lib/qt6/qml:${QML_IMPORT_PATH:-}"
	export QML_IMPORT_PATH
fi

if [ -z "$QS" ]; then
	echo "batik: quickshell not found. Install quickshell or place it in .vendor." >&2
	exit 1
fi

rm -f "$BUILD_LOG"
exec "$QS" -p "$APP_DIR/shell.qml" "$@"
