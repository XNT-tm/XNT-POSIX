#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEST_ROOT=${1:-"$SCRIPT_DIR/../../build/xorg-tests-runtime"}
BUILD_DIR=$(mktemp -d "${TMPDIR:-/tmp}/corexnt-xorg-tests.XXXXXX")
trap 'rm -rf "$BUILD_DIR"' EXIT

CC=${CC:-cc}
for tool in "$CC" pkg-config ldd; do
    command -v "$tool" >/dev/null 2>&1 || {
        echo "Xorg tests: required build tool not found: $tool" >&2
        exit 1
    }
done
pkg-config --exists x11 || {
    echo "Xorg tests: Xlib development files are required (pkg-config x11)" >&2
    exit 1
}
XDPYINFO=$(command -v xdpyinfo 2>/dev/null || true)
if [ -z "$XDPYINFO" ]; then
    echo "Xorg tests: xdpyinfo is required" >&2
    exit 1
fi

read -r -a x11_cflags <<< "$(pkg-config --cflags x11)"
read -r -a x11_libs <<< "$(pkg-config --libs x11)"
for source in x11_info draw_test input_test; do
    "$CC" -std=c11 -O2 -Wall -Wextra -Werror \
        "${x11_cflags[@]}" "$SCRIPT_DIR/$source.c" \
        "${x11_libs[@]}" -o "$BUILD_DIR/$source"
done

BIN_DIR="$DEST_ROOT/usr/bin/xorg-tests"
mkdir -p "$BIN_DIR"
rm -f "$BIN_DIR/start-xorg.sh"
install -m 755 "$BUILD_DIR/x11_info" "$BIN_DIR/x11-info"
install -m 755 "$BUILD_DIR/draw_test" "$BIN_DIR/draw-triangle"
install -m 755 "$BUILD_DIR/draw_test" "$BIN_DIR/draw-root"
install -m 755 "$BUILD_DIR/input_test" "$BIN_DIR/input-probe"
install -m 755 "$XDPYINFO" "$BIN_DIR/xdpyinfo"
install -m 755 "$SCRIPT_DIR/run-tests.sh" "$BIN_DIR/run-tests.sh"

stage_dependencies() {
    local binary=$1
    while IFS=$'\t' read -r soname resolved; do
        [ -n "$resolved" ] && [ -f "$resolved" ] || continue
        if [[ "$soname" == ld-linux-*.so.* ]]; then
            install -D -m 755 "$resolved" "$DEST_ROOT/lib64/$soname"
        else
            install -D -m 755 "$resolved" "$DEST_ROOT/usr/lib/$soname"
        fi
    done < <(ldd "$binary" 2>/dev/null | awk '
        $2 == "=>" && $3 ~ /^\// { print $1 "\t" $3 }
        $1 ~ /^\// { count = split($1, path, "/"); print path[count] "\t" $1 }
    ')
}

for binary in "$BUILD_DIR/x11_info" "$BUILD_DIR/draw_test" \
              "$BUILD_DIR/input_test" "$XDPYINFO"; do
    stage_dependencies "$binary"
done

echo "Xorg tests staged at $DEST_ROOT/usr/bin/xorg-tests"
