#!/usr/bin/env bash
set -euo pipefail

# Build DirectFB 1.7.7 (fbdev system + linux_input driver) against musl so the
# resulting .so files can run inside the CoreXNT POSIX root.
#
# Uses the official distribution tarball, which already ships the fluxcomp
# generated sources (src/core/CoreDFB.cpp, CoreSurface.cpp, ...).  Building
# from the git tree is NOT supported: it needs fluxcomp, which is a separate
# package whose upstream repository is dead.
#
# Toolchain: the Alpine sysroot at usr/posix/sysroot (musl gcc/g++ 13.2.1).
# DirectFB needs C++ (libdirect and src/core use std::string/list/map), and
# musl-tools only ships a C compiler, so the sysroot g++ is used instead.
# Nothing is installed system-wide; the sysroot is gitignored.
#
#   usr/posix/sysroot/usr/bin/g++ --sysroot=usr/posix/sysroot
#
# If g++ is missing from the sysroot:
#   cd usr/posix/sysroot && LD_LIBRARY_PATH=$PWD/lib ./sbin/apk --root $PWD \
#       --no-cache --allow-untrusted add g++
#
# Usage: build-directfb.sh [DEST_ROOT]
#   DEST_ROOT defaults to usr/build/directfb-runtime
#   DIRECTFB_TARBALL may point at a pre-downloaded orig tarball.

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd "$SCRIPT_DIR/../../.." && pwd)
DEST_ROOT=${1:-$ROOT_DIR/usr/build/directfb-runtime}
BUILD_DIR=${DIRECTFB_BUILD_DIR:-$ROOT_DIR/usr/build/directfb-build}
SRC_DIR=$BUILD_DIR/src
PREFIX=$BUILD_DIR/install
JOBS=${JOBS:-$(nproc)}
DFB_VERSION=1.7.7
DFB_URL="http://deb.debian.org/debian/pool/main/d/directfb/directfb_${DFB_VERSION}.orig.tar.gz"

log() { echo "[directfb] $*"; }
die() { echo "[directfb] ERROR: $*" >&2; exit 1; }

# ── Toolchain checks ─────────────────────────────────────────────
SYSROOT=${SYSROOT:-$ROOT_DIR/usr/posix/sysroot}
MUSL_GXX=$SYSROOT/usr/bin/g++
MUSL_GCC=$SYSROOT/usr/bin/gcc
[ -x "$MUSL_GXX" ] || die "musl g++ not found at $MUSL_GXX (see header for the apk command)"
[ -x "$MUSL_GCC" ] || die "musl gcc not found at $MUSL_GCC"
command -v make >/dev/null 2>&1 || die "make not found"

# The sysroot binaries are dynamically linked against the sysroot's own musl,
# which lives in lib/. Do NOT add usr/lib wholesale: it holds glibc copies that
# break host tools (mkdir: undefined symbol __pointer_chk_guard). Only the GCC
# support libraries cc1/cc1plus need are copied into toolchain-libs/.
export LD_LIBRARY_PATH="$SYSROOT/lib:$SCRIPT_DIR/toolchain-libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# ── Source tarball ───────────────────────────────────────────────
mkdir -p "$BUILD_DIR"
TARBALL=${DIRECTFB_TARBALL:-$BUILD_DIR/directfb-${DFB_VERSION}.orig.tar.gz}
if [ ! -f "$TARBALL" ]; then
    log "downloading $DFB_URL"
    curl -fsSL --max-time 300 -o "$TARBALL.part" "$DFB_URL" \
        || die "download failed (set DIRECTFB_TARBALL to a local copy)"
    mv "$TARBALL.part" "$TARBALL"
fi

if [ ! -x "$SRC_DIR/configure" ]; then
    log "extracting $TARBALL"
    rm -rf "$SRC_DIR"
    mkdir -p "$SRC_DIR"
    tar xzf "$TARBALL" -C "$SRC_DIR" --strip-components=1
fi
[ -x "$SRC_DIR/configure" ] || die "configure missing in $SRC_DIR"
[ -f "$SRC_DIR/src/core/CoreDFB.cpp" ] \
    || die "tarball lacks fluxcomp-generated sources (CoreDFB.cpp)"

# ── Configure flags ──────────────────────────────────────────────
# Only what CoreXNT provides: fbdev framebuffer + evdev input.
# Everything else (X11, SDL, DRM/KMS, VNC, EGL, Mesa, gfx drivers) is off.
CONFIGURE_FLAGS=(
    --prefix="$PREFIX"
    --build=x86_64-pc-linux-gnu
    --host=x86_64-pc-linux-gnu
    --disable-x11
    --disable-x11vdpau
    --disable-sdl
    --disable-drmkms
    --disable-vnc
    --disable-egl
    --disable-mesa
    --disable-osx
    --disable-pvr2d
    --disable-voodoo
    --disable-pure-voodoo
    --disable-one
    --disable-divine
    --disable-sawman
    --disable-fusiondale
    --disable-fusionsound
    --disable-unique
    --disable-debug
    --disable-trace
    --disable-profiling
    --disable-extra-warnings
    --disable-devmem
    --disable-network
    --disable-dynload
    --disable-jpeg
    --disable-png
    --disable-gif
    --disable-tiff
    --disable-webp
    --disable-jpeg2000
    --disable-mpeg2
    --disable-video4linux
    --disable-video4linux2
    --disable-freetype
    --disable-linotype
    --enable-fbdev
    --with-gfxdrivers=none
    --with-inputdrivers=linuxinput,keyboard
    --without-tools
    --without-tests
)

# ── Configure + build ────────────────────────────────────────────
mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

if [ ! -f Makefile ]; then
    log "configuring (CC=$MUSL_GCC, CXX=$MUSL_GXX)"
    CC="$MUSL_GCC" CXX="$MUSL_GXX" \
    CFLAGS="--sysroot=$SYSROOT -O2 -fno-strict-aliasing -Wno-error -I$SCRIPT_DIR/musl-shim -include $SCRIPT_DIR/musl-shim/sigval_compat.h" \
    CXXFLAGS="--sysroot=$SYSROOT -O2 -fno-strict-aliasing -Wno-error -I$SCRIPT_DIR/musl-shim -include $SCRIPT_DIR/musl-shim/sigval_compat.h" \
    LDFLAGS="--sysroot=$SYSROOT" \
    "$SRC_DIR/configure" "${CONFIGURE_FLAGS[@]}" \
        > "$BUILD_DIR/configure.log" 2>&1 \
        || { tail -40 "$BUILD_DIR/configure.log" >&2; die "configure failed"; }
fi

log "building with $JOBS jobs"
make -j"$JOBS" > "$BUILD_DIR/build.log" 2>&1 \
    || { grep -E "error:|Error [0-9]" "$BUILD_DIR/build.log" | head -30 >&2; die "build failed (full log: $BUILD_DIR/build.log)"; }

make install > "$BUILD_DIR/install.log" 2>&1 \
    || { tail -30 "$BUILD_DIR/install.log" >&2; die "install failed"; }

# ── Stage into the POSIX-root layout ─────────────────────────────
log "staging into $DEST_ROOT"
rm -rf "$DEST_ROOT"
mkdir -p "$DEST_ROOT/usr/lib" "$DEST_ROOT/usr/bin" "$DEST_ROOT/etc"

cp -a "$PREFIX/lib/"*.so* "$DEST_ROOT/usr/lib/" 2>/dev/null || true
for moddir in "$PREFIX"/lib/directfb-*; do
    [ -d "$moddir" ] && cp -a "$moddir" "$DEST_ROOT/usr/lib/"
done
[ -d "$PREFIX/bin" ] && cp -a "$PREFIX/bin/." "$DEST_ROOT/usr/bin/" 2>/dev/null || true

# Minimal directfbrc: fbdev on /dev/fb0, evdev input.
cat > "$DEST_ROOT/etc/directfbrc" <<'EOF'
# DirectFB configuration for CoreXNT
system=fbdev
fbdev=/dev/fb0
input=linux_input
no-vt
no-hardware
no-cursor
no-banner
no-debug
no-sighandler
EOF

# ── Verify the result ────────────────────────────────────────────
log "staged files:"
find "$DEST_ROOT" \( -name "*.so*" -o -name "directfbrc" \) | sed "s|$DEST_ROOT|  |"

LIBDFB=$(find "$DEST_ROOT" -name "libdirectfb-*.so.*" -type f | head -1)
[ -n "$LIBDFB" ] || die "libdirectfb not staged"
if command -v readelf >/dev/null 2>&1; then
    NEEDED=$(readelf -d "$LIBDFB" 2>/dev/null | grep NEEDED | sed 's/.*\[\(.*\)\]/\1/' | tr '\n' ' ')
    log "libdirectfb NEEDED: ${NEEDED:-<none>}"
fi

log "done — runtime at $DEST_ROOT"
