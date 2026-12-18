#!/usr/bin/env bash
set -euo pipefail

# Build DirectFB 1.7.7 for CoreXNT inside an Alpine container.
#
# Why a container: DirectFB needs a full musl C++ toolchain (libdirect and
# src/core use std::string/list/map) plus autoconf-generated Makefiles.  Alpine
# already ships exactly that (musl + g++), so nothing is installed on the host
# and the host Kubuntu stays untouched.  The container only mounts this
# directory and the source tarball.
#
# Source: the Debian "orig" tarball, which ships the fluxcomp-generated sources
# (src/core/CoreDFB.cpp, CoreSurface.cpp, ...).  The git tree does not, and
# fluxcomp itself is a dead upstream package.
#
# Usage: build-directfb-docker.sh [DEST_ROOT]
#   DEST_ROOT defaults to usr/build/directfb-runtime
#   DIRECTFB_TARBALL may point at a pre-downloaded orig tarball.
#   IMAGE overrides the container image (default alpine:latest).

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd "$SCRIPT_DIR/../../.." && pwd)
DEST_ROOT=${1:-$ROOT_DIR/usr/build/directfb-runtime}
BUILD_DIR=${DIRECTFB_BUILD_DIR:-$ROOT_DIR/usr/build/directfb-docker}
IMAGE=${IMAGE:-alpine:latest}
IMAGE_TAG=${IMAGE_TAG:-corexnt-directfb-build}
DFB_VERSION=1.7.7
DFB_URL="http://deb.debian.org/debian/pool/main/d/directfb/directfb_${DFB_VERSION}.orig.tar.gz"

log() { echo "[directfb] $*"; }
die() { echo "[directfb] ERROR: $*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || die "docker not found"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon (add yourself to the docker group)"

mkdir -p "$BUILD_DIR"

# ── Source tarball (fetched on the host so the container needs no network) ──
TARBALL=${DIRECTFB_TARBALL:-$BUILD_DIR/directfb-${DFB_VERSION}.orig.tar.gz}
if [ ! -f "$TARBALL" ]; then
    if [ -f "/tmp/dfb-src/directfb-${DFB_VERSION}.orig.tar.gz" ]; then
        log "using pre-downloaded /tmp/dfb-src/directfb-${DFB_VERSION}.orig.tar.gz"
        cp "/tmp/dfb-src/directfb-${DFB_VERSION}.orig.tar.gz" "$TARBALL"
    else
        log "downloading $DFB_URL"
        curl -fsSL --max-time 300 -o "$TARBALL.part" "$DFB_URL" \
            || die "download failed (set DIRECTFB_TARBALL to a local copy)"
        mv "$TARBALL.part" "$TARBALL"
    fi
fi

# ── Container build script ────────────────────────────────────────────────
# Only what CoreXNT provides: fbdev framebuffer + evdev input.  Everything
# else (X11, SDL, DRM/KMS, VNC, EGL, Mesa, gfx drivers, image codecs) is off.
cat > "$BUILD_DIR/in-container.sh" <<'INNER'
#!/bin/sh
set -eu

SRC=/work/src
PREFIX=/work/install

if [ ! -x "$SRC/configure" ]; then
    echo "[directfb] extracting tarball"
    rm -rf "$SRC"
    mkdir -p "$SRC"
    tar xzf /work/directfb-1.7.7.orig.tar.gz -C "$SRC" --strip-components=1
    # The tarball's mtimes make make want to re-run aclocal/autoconf/autoheader
    # (configure.in is older than aclocal.m4), which regenerates config.h.in and
    # the Makefile.in files with a newer autoconf and then fails on subdirs whose
    # Makefile was never re-created.  The shipped generated files are correct, so
    # give the whole tree one timestamp: nothing looks stale, nothing regenerates.
    find "$SRC" -exec touch -d '2020-01-01 00:00:00' {} +

    # The Debian tarball ships data/ at the top level, but src/Makefile.am still
    # lists "data" in SUBDIRS.  configure never generates src/data/Makefile, so
    # make dies with "No rule to make target 'all'" as soon as it enters it.
    # Drop the bogus entry: the real data/Makefile is built from the top level.
    for mk in "$SRC/src/Makefile.in" "$SRC/src/Makefile.am"; do
        sed -i '/^SUBDIRS = /,/^$/ s/^[[:space:]]*data[[:space:]]*\\$//' "$mk"
        sed -i '/^SUBDIRS = /,/^$/ { /^[[:space:]]*$/d }' "$mk"
    done
    find "$SRC" -exec touch -d '2020-01-01 00:00:00' {} +
fi
[ -f "$SRC/src/core/CoreDFB.cpp" ] \
    || { echo "[directfb] ERROR: tarball lacks fluxcomp-generated sources" >&2; exit 1; }

# musl has no <linux/unistd.h> and no glibc's sigval_t.  The shims are passed
# through the environment so configure picks them up for every compile.
export CPPFLAGS="-I/work/musl-shim -include /work/musl-shim/sigval_compat.h"
export CFLAGS="-O2 -fno-strict-aliasing -Wno-error"
export CXXFLAGS="-O2 -fno-strict-aliasing -Wno-error"

cd /work
if [ ! -f Makefile ]; then
    echo "[directfb] configuring"
    "$SRC/configure" \
        --prefix="$PREFIX" \
        --build=x86_64-alpine-linux-musl \
        --host=x86_64-alpine-linux-musl \
        --disable-x11 \
        --disable-x11vdpau \
        --disable-sdl \
        --disable-drmkms \
        --disable-vnc \
        --disable-egl \
        --disable-mesa \
        --disable-osx \
        --disable-pvr2d \
        --disable-voodoo \
        --disable-pure-voodoo \
        --disable-one \
        --disable-divine \
        --disable-sawman \
        --disable-fusiondale \
        --disable-fusionsound \
        --disable-unique \
        --disable-debug \
        --disable-trace \
        --disable-profiling \
        --disable-extra-warnings \
        --disable-devmem \
        --disable-network \
        --disable-dynload \
        --disable-jpeg \
        --disable-png \
        --disable-gif \
        --disable-tiff \
        --disable-webp \
        --disable-jpeg2000 \
        --disable-mpeg2 \
        --disable-video4linux \
        --disable-video4linux2 \
        --disable-freetype \
        --disable-linotype \
        --enable-fbdev \
        --with-gfxdrivers=none \
        --with-inputdrivers=linuxinput,keyboard \
        --without-tools \
        --without-tests \
        > /work/configure.log 2>&1 \
        || { tail -40 /work/configure.log >&2; exit 1; }
fi

echo "[directfb] building"
make -j"$(nproc)" > /work/build.log 2>&1 \
    || { grep -E "error:|Error [0-9]" /work/build.log | head -40 >&2; exit 1; }

echo "[directfb] installing"
make install > /work/install.log 2>&1 \
    || { tail -30 /work/install.log >&2; exit 1; }

echo "[directfb] build OK"
INNER
chmod +x "$BUILD_DIR/in-container.sh"

log "preparing image $IMAGE_TAG"
if ! docker image inspect "$IMAGE_TAG" >/dev/null 2>&1; then
    docker build -q -t "$IMAGE_TAG" -f - "$SCRIPT_DIR" <<DOCKERFILE || die "image build failed"
FROM $IMAGE
RUN apk add --no-cache build-base linux-headers perl pkgconf autoconf automake
DOCKERFILE
fi

log "running build in $IMAGE_TAG (build dir: $BUILD_DIR)"
docker run --rm \
    --user "$(id -u):$(id -g)" \
    -e HOME=/work \
    -v "$BUILD_DIR:/work" \
    -v "$SCRIPT_DIR/musl-shim:/work/musl-shim:ro" \
    -w /work \
    "$IMAGE_TAG" \
    sh /work/in-container.sh

# ── Stage into the POSIX-root layout ──────────────────────────────────────
PREFIX=$BUILD_DIR/install
log "staging into $DEST_ROOT"
rm -rf "$DEST_ROOT"
mkdir -p "$DEST_ROOT/usr/lib" "$DEST_ROOT/usr/bin" "$DEST_ROOT/etc"

cp -a "$PREFIX/lib/"*.so* "$DEST_ROOT/usr/lib/" 2>/dev/null || true
for moddir in "$PREFIX"/lib/directfb-*; do
    [ -d "$moddir" ] && cp -a "$moddir" "$DEST_ROOT/usr/lib/"
done
[ -d "$PREFIX/bin" ] && cp -a "$PREFIX/bin/." "$DEST_ROOT/usr/bin/" 2>/dev/null || true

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

log "staged files:"
find "$DEST_ROOT" \( -name "*.so*" -o -name "directfbrc" \) | sed "s|$DEST_ROOT|  |"

LIBDFB=$(find "$DEST_ROOT" -name "libdirectfb-*.so.*" -type f | head -1)
[ -n "$LIBDFB" ] || die "libdirectfb not staged"
if command -v readelf >/dev/null 2>&1; then
    NEEDED=$(readelf -d "$LIBDFB" 2>/dev/null | grep NEEDED | sed 's/.*\[\(.*\)\]/\1/' | tr '\n' ' ')
    log "libdirectfb NEEDED: ${NEEDED:-<none>}"
fi

log "done — runtime at $DEST_ROOT"
