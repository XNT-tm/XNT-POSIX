#!/usr/bin/env bash
set -euo pipefail

DEST_ROOT=${1:?usage: build-minimal-xorg.sh DEST_ROOT}
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd "$SCRIPT_DIR/../../.." && pwd)
XORG_SOURCE_DIR=${XORG_SOURCE_DIR:-$ROOT_DIR/../DATA/xorg-server}
FBDEV_SOURCE_DIR=${FBDEV_SOURCE_DIR:-$ROOT_DIR/../DATA/xf86-video-fbdev}
BUILD_ROOT=${XORG_BUILD_ROOT:-$ROOT_DIR/usr/build/xorg-minimal}
BUILD_DIR="$BUILD_ROOT/build"
INSTALL_ROOT="$BUILD_ROOT/install-root"
MODULE_ROOT="$BUILD_ROOT/modules"
BUILD_JOBS=${XORG_BUILD_JOBS:-2}

if [ ! -f "$XORG_SOURCE_DIR/meson.build" ]; then
    echo "Minimal Xorg build: Xorg source not found at $XORG_SOURCE_DIR" >&2
    exit 1
fi
if [ ! -f "$FBDEV_SOURCE_DIR/configure.ac" ]; then
    echo "Minimal Xorg build: fbdev source not found at $FBDEV_SOURCE_DIR" >&2
    exit 1
fi
for tool in meson ninja pkg-config autoconf autoreconf aclocal libtoolize make; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Minimal Xorg build: required tool '$tool' is missing" >&2
        exit 1
    fi
done
if [ ! -x "$FBDEV_SOURCE_DIR/autogen.sh" ]; then
    echo "Minimal Xorg build: fbdev autogen.sh is missing or not executable" >&2
    exit 1
fi
for dependency in xtrans xorg-macros; do
    if ! pkg-config --exists "$dependency"; then
        echo "Minimal Xorg build: missing pkg-config dependency '$dependency'" >&2
        exit 1
    fi
done

XORG_SOURCE_DIR=$(cd "$XORG_SOURCE_DIR" && pwd)
FBDEV_SOURCE_DIR=$(cd "$FBDEV_SOURCE_DIR" && pwd)
mkdir -p "$BUILD_ROOT"

meson_options=(
    --prefix=/usr
    --buildtype=release
    --wrap-mode=nodownload
    -Dudev=false
    -Dudev_kms=false
    -Dsystemd_logind=false
    -Dhal=false
    -Dglx=false
    -Ddefault_font_path=/usr/share/fonts/gnu-free,built-ins
    -Ddocs=false
    -Ddevel-docs=false
)
if [ -f "$BUILD_DIR/meson-private/coredata.dat" ]; then
    meson setup --reconfigure "$BUILD_DIR" "$XORG_SOURCE_DIR" "${meson_options[@]}"
else
    meson setup "$BUILD_DIR" "$XORG_SOURCE_DIR" "${meson_options[@]}"
fi
meson compile -C "$BUILD_DIR" -j "$BUILD_JOBS"
meson install -C "$BUILD_DIR" --destdir "$INSTALL_ROOT" --no-rebuild

XORG_BINARY="$INSTALL_ROOT/usr/bin/Xorg"
XORG_SDK_PC="$INSTALL_ROOT/usr/lib/pkgconfig/xorg-server.pc"
if [ ! -x "$XORG_BINARY" ] || [ ! -f "$XORG_SDK_PC" ]; then
    echo "Minimal Xorg build: server or SDK was not installed" >&2
    exit 1
fi
sed -i "s|^prefix=/usr\$|prefix=$INSTALL_ROOT/usr|" "$XORG_SDK_PC"
rm -f "$INSTALL_ROOT/usr/lib/xorg/modules/extensions/libglx.so"

driver_tmp=$(mktemp -d "$BUILD_ROOT/fbdev.XXXXXX")
trap 'rm -rf "$driver_tmp"' EXIT
driver_source="$driver_tmp/xf86-video-fbdev"
cp -a "$FBDEV_SOURCE_DIR" "$driver_source"

# This legacy driver uses a macro removed from current xorg-util-macros.
if grep -q '^XORG_DRIVER_CHECK_EXT(' "$driver_source/configure.ac"; then
    sed -i \
        -e 's/^# Store the list of server defined optional extensions in REQUIRED_MODULES/REQUIRED_MODULES="randrproto renderproto videoproto"/' \
        -e '/^XORG_DRIVER_CHECK_EXT(/d' \
        "$driver_source/configure.ac"
fi

export PKG_CONFIG_PATH="$INSTALL_ROOT/usr/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
(
    cd "$driver_source"
    ./autogen.sh --with-xorg-module-dir="$INSTALL_ROOT/usr/lib/xorg/modules"
    make -s -j "$BUILD_JOBS"
)
FBDEV_DRIVER="$driver_source/src/.libs/fbdev_drv.so"
EVDEV_DRIVER=${EVDEV_DRIVER:-$SCRIPT_DIR/modules/evdev_drv.so}
if [ ! -f "$FBDEV_DRIVER" ] || [ ! -f "$EVDEV_DRIVER" ]; then
    echo "Minimal Xorg build: fbdev or evdev driver is missing" >&2
    exit 1
fi

mkdir -p "$MODULE_ROOT"
cp -a "$INSTALL_ROOT/usr/lib/xorg/modules/." "$MODULE_ROOT/"
mkdir -p "$MODULE_ROOT/drivers" "$MODULE_ROOT/input"
cp "$FBDEV_DRIVER" "$MODULE_ROOT/drivers/fbdev_drv.so"
cp "$EVDEV_DRIVER" "$MODULE_ROOT/input/evdev_drv.so"
rm -f "$MODULE_ROOT/extensions/libglx.so"

XORG_BINARY="$XORG_BINARY" \
XORG_MODULE_ROOT="$MODULE_ROOT" \
FBDEV_DRIVER="$FBDEV_DRIVER" \
EVDEV_DRIVER="$EVDEV_DRIVER" \
    bash "$SCRIPT_DIR/stage-host-xorg.sh" "$DEST_ROOT"
rm -f "$DEST_ROOT/usr/lib/xorg/modules/extensions/libglx.so"
