#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARBALL="$SCRIPT_DIR/alpine-minirootfs-3.19.1-x86_64.tar.gz"
SYSROOT="$SCRIPT_DIR/sysroot"

if [ ! -f "$TARBALL" ]; then
    echo "Downloading Alpine Linux mini rootfs..."
    curl -L -o "$TARBALL" "https://dl-cdn.alpinelinux.org/alpine/v3.19/releases/x86_64/alpine-minirootfs-3.19.1-x86_64.tar.gz"
fi

if [ ! -d "$SYSROOT" ]; then
    echo "Extracting Alpine sysroot to $SYSROOT..."
    mkdir -p "$SYSROOT"
    tar -xzf "$TARBALL" -C "$SYSROOT"
fi

# Bash is not part of Alpine's minirootfs. Install the matching v3.19 musl
# packages so `lx /bin/bash` works in the CoreXNT POSIX root on clean builds.
if [ ! -x "$SYSROOT/bin/bash" ] || \
   [ ! -e "$SYSROOT/usr/lib/libreadline.so.8" ] || \
   [ ! -e "$SYSROOT/usr/lib/libncursesw.so.6" ]; then
    APK_TMP="$(mktemp -d)"
    APK_BASE="https://dl-cdn.alpinelinux.org/alpine/v3.19/main/x86_64"
    for package in \
        bash-5.2.21-r0.apk \
        readline-8.2.1-r2.apk \
        libncursesw-6.4_p20231125-r0.apk; do
        curl -L --fail --silent --show-error \
            "$APK_BASE/$package" -o "$APK_TMP/$package"
        tar -xzf "$APK_TMP/$package" -C "$SYSROOT" \
            --exclude='.SIGN*' --exclude='.PKGINFO' \
            --exclude='.post-*' --exclude='.pre-*'
    done
    rm -rf "$APK_TMP"
fi

echo "Alpine sysroot ready at $SYSROOT"
ls -la "$SYSROOT/lib/ld-musl-x86_64.so.1"
ls -la "$SYSROOT/bin/busybox"
ls -la "$SYSROOT/bin/bash"
