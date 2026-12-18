#!/usr/bin/env bash
set -euo pipefail

# Assemble the host Xorg runtime in the POSIX-root layout consumed by disk.sh.
# This deliberately copies runtime artifacts only; it does not modify the host.

DEST_ROOT=${1:?usage: stage-host-xorg.sh DEST_ROOT}
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
XORG_BINARY=${XORG_BINARY:-}
XORG_MODULE_ROOT=${XORG_MODULE_ROOT:-/usr/lib/xorg/modules}
XORG_DATA_ROOT=${XORG_DATA_ROOT:-/usr/share}
TWM_SOURCE=${TWM_SOURCE:-$(command -v twm 2>/dev/null || true)}
XTERM_SOURCE=${XTERM_SOURCE:-$(command -v xterm 2>/dev/null || true)}
TWM_SOURCE_DIR=${TWM_SOURCE_DIR:-$SCRIPT_DIR/../../../../DATA/twm}
FBDEV_DRIVER=${FBDEV_DRIVER:-}
FBDEV_SOURCE_DIR=${FBDEV_SOURCE_DIR:-$SCRIPT_DIR/../../../../DATA/xf86-video-fbdev}
EVDEV_DRIVER=${EVDEV_DRIVER:-}

# ── Locate the X server ───────────────────────────────────────────
# Arch/Artix install the ELF as /usr/lib/Xorg; Debian/Ubuntu ship it as
# /usr/lib/xorg/Xorg and /usr/bin/Xorg is only a shell wrapper around it
# (Xorg.wrap). Prefer a real ELF so the staged runtime needs no host wrapper.
is_elf() {
    [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = "7f454c46" ]
}
if [ -z "$XORG_BINARY" ]; then
    for candidate in /usr/lib/Xorg /usr/lib/xorg/Xorg /usr/bin/Xorg; do
        [ -x "$candidate" ] || continue
        is_elf "$candidate" || continue
        XORG_BINARY=$candidate
        break
    done
fi

if [ -z "$XORG_BINARY" ] || [ ! -x "$XORG_BINARY" ]; then
    echo "Xorg staging: SKIPPED — no X server found (install xserver-xorg-core / xorg-server)" >&2
    exit 0
fi

# ── Prefer host Xorg modules, fall back to the bundled Artix builds ──
# The modules must match the server ABI. The copies under usr/posix/x11/modules
# were built against the custom 26.1 server ABI, so they are only a fallback
# when the host package does not provide the driver.
if [ -z "$FBDEV_DRIVER" ] && [ -f "$XORG_MODULE_ROOT/drivers/fbdev_drv.so" ]; then
    FBDEV_DRIVER="$XORG_MODULE_ROOT/drivers/fbdev_drv.so"
fi
if [ -z "$EVDEV_DRIVER" ] && [ -f "$XORG_MODULE_ROOT/input/evdev_drv.so" ]; then
    EVDEV_DRIVER="$XORG_MODULE_ROOT/input/evdev_drv.so"
fi
if [ -z "$FBDEV_DRIVER" ] && [ -f "$SCRIPT_DIR/modules/fbdev_drv.so" ]; then
    FBDEV_DRIVER="$SCRIPT_DIR/modules/fbdev_drv.so"
    echo "Xorg staging: host fbdev driver missing; using bundled Artix build (ABI may not match the host server)" >&2
fi
if [ -z "$EVDEV_DRIVER" ] && [ -f "$SCRIPT_DIR/modules/evdev_drv.so" ]; then
    EVDEV_DRIVER="$SCRIPT_DIR/modules/evdev_drv.so"
    echo "Xorg staging: host evdev driver missing; using bundled Artix build (ABI may not match the host server)" >&2
fi

if ! command -v ldd >/dev/null 2>&1; then
    echo "Xorg staging: ldd is required to collect shared libraries" >&2
    exit 1
fi

build_tmp=$(mktemp -d "${TMPDIR:-/tmp}/corexnt-xorg-stage.XXXXXX")
trap 'rm -rf "$build_tmp"' EXIT

# The reference TWM source is local to this developer workspace. Build it in
# /tmp so staging never writes into the external reference checkout.
if [ -z "$TWM_SOURCE" ] && [ -f "$TWM_SOURCE_DIR/meson.build" ] && \
   command -v meson >/dev/null 2>&1 && command -v ninja >/dev/null 2>&1; then
    if meson setup "$build_tmp/twm" "$TWM_SOURCE_DIR" --prefix=/usr --buildtype=release >/dev/null && \
       meson compile -C "$build_tmp/twm" >/dev/null; then
        TWM_SOURCE="$build_tmp/twm/src/twm"
    else
        echo "Xorg staging: building TWM failed; continuing without twm" >&2
    fi
fi

# Build the fbdev DDX only when the matching Xorg development ABI is installed.
# Current Xorg runtime-only systems commonly lack xorg-server.pc and headers.
if [ -z "$FBDEV_DRIVER" ] && [ -f "$FBDEV_SOURCE_DIR/configure.ac" ]; then
    if pkg-config --exists xorg-server; then
        cp -a "$FBDEV_SOURCE_DIR" "$build_tmp/xf86-video-fbdev"
        if (cd "$build_tmp/xf86-video-fbdev" && ./autogen.sh --with-xorg-module-dir="$DEST_ROOT/usr/lib/xorg/modules" >/dev/null && make -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)" >/dev/null); then
            FBDEV_DRIVER="$build_tmp/xf86-video-fbdev/src/.libs/fbdev_drv.so"
        else
            echo "Xorg staging: fbdev DDX build failed for the installed Xorg ABI" >&2
        fi
    else
        echo "Xorg staging: xf86-video-fbdev source found, but xorg-server development headers/pkg-config are missing" >&2
    fi
fi

mkdir -p "$DEST_ROOT/usr/bin" "$DEST_ROOT/usr/lib" "$DEST_ROOT/usr/lib/xorg/modules" \
    "$DEST_ROOT/usr/share" "$DEST_ROOT/lib64"

copy_file() {
    local src=$1 dst=$2
    [ -f "$src" ] || return 0
    mkdir -p "$(dirname "$dst")"
    cp -L "$src" "$dst"
    chmod --reference="$src" "$dst"
}

# FAT32 is case-insensitive: `/usr/lib/Xorg` collides with the
# `/usr/lib/xorg/` module directory. Keep the server at a distinct pathname
# and install a small wrapper that does not depend on the host distro layout.
rm -rf "$DEST_ROOT/usr/lib/Xorg"
copy_file "$XORG_BINARY" "$DEST_ROOT/usr/lib/xorg-server"
cat > "$DEST_ROOT/usr/bin/Xorg" <<'EOF'
#!/bin/sh
exec /usr/lib/xorg-server "$@"
EOF
chmod +x "$DEST_ROOT/usr/bin/Xorg"

# The executable plus loadable Xorg modules have independent ELF dependency
# closures. ldd reports their transitive dependencies; place each SONAME where
# the POSIX loader's /usr/lib lookup can find it.
declare -A seen_objects=()
declare -A copied_libs=()
objects=("$XORG_BINARY")
if [ -d "$XORG_MODULE_ROOT" ]; then
    while IFS= read -r -d '' object; do objects+=("$object"); done \
        < <(find "$XORG_MODULE_ROOT" -type f -name '*.so' -print0 | sort -z)
    cp -a "$XORG_MODULE_ROOT/." "$DEST_ROOT/usr/lib/xorg/modules/"
fi
if [ -x /usr/bin/xkbcomp ]; then objects+=(/usr/bin/xkbcomp); fi
if [ -n "$TWM_SOURCE" ] && [ -x "$TWM_SOURCE" ]; then objects+=("$TWM_SOURCE"); fi
if [ -n "$XTERM_SOURCE" ] && [ -x "$XTERM_SOURCE" ]; then objects+=("$XTERM_SOURCE"); fi
if [ -n "$FBDEV_DRIVER" ] && [ -f "$FBDEV_DRIVER" ]; then objects+=("$FBDEV_DRIVER"); fi
if [ -n "$EVDEV_DRIVER" ] && [ -f "$EVDEV_DRIVER" ]; then objects+=("$EVDEV_DRIVER"); fi

for object in "${objects[@]}"; do
    [ -f "$object" ] || continue
    [ -n "${seen_objects[$object]:-}" ] && continue
    seen_objects[$object]=1
    while IFS=$'\t' read -r soname resolved; do
        [ -n "$resolved" ] && [ -f "$resolved" ] || continue
        if [[ "$soname" == ld-linux-*.so.* || "$resolved" == */ld-linux-*.so.* ]]; then
            loader_name=$(basename "$soname")
            [[ "$loader_name" == ld-linux-*.so.* ]] || loader_name=$(basename "$resolved")
            if [ -z "${copied_libs[$loader_name]:-}" ]; then
                copy_file "$resolved" "$DEST_ROOT/lib64/$loader_name"
                copied_libs[$loader_name]=1
            fi
        fi
        if [ -z "${copied_libs[$soname]:-}" ]; then
            copy_file "$resolved" "$DEST_ROOT/usr/lib/$soname"
            copied_libs[$soname]=1
        fi
    done < <(ldd "$object" 2>/dev/null | awk '$2 == "=>" && $3 ~ /^\// { print $1 "\t" $3 } $1 ~ /^\// { print $1 "\t" $1 }')
done

# Xorg's keyboard setup and font paths are runtime data, not ELF dependencies.
# Follow the host's xkb symlink into its real data directory. The host also has
# a 247 MB Nerd Font collection; stage the small standard FreeFont family and
# the built-in core fonts instead of copying that unrelated bulk.
if [ -e "$XORG_DATA_ROOT/X11/xkb" ]; then
    mkdir -p "$DEST_ROOT/usr/share/X11"
    cp -Lr "$XORG_DATA_ROOT/X11/xkb" "$DEST_ROOT/usr/share/X11/xkb"
fi

# stage_fonts <source-dir> <relative-dest>: copy a font directory into the
# POSIX root. Debian/Ubuntu keep FreeFont under fonts/truetype/freefont while
# Arch/Artix use fonts/gnu-free; the guest xorg.conf expects the latter, so
# both layouts are normalised to usr/share/fonts/gnu-free.
stage_fonts() {
    local src=$1 rel=$2
    [ -e "$src" ] || return 0
    mkdir -p "$DEST_ROOT/$(dirname "$rel")"
    cp -aL "$src" "$DEST_ROOT/$rel"
}
if [ -e "$XORG_DATA_ROOT/fonts/gnu-free" ]; then
    stage_fonts "$XORG_DATA_ROOT/fonts/gnu-free" usr/share/fonts/gnu-free
elif [ -e "$XORG_DATA_ROOT/fonts/truetype/freefont" ]; then
    stage_fonts "$XORG_DATA_ROOT/fonts/truetype/freefont" usr/share/fonts/gnu-free
fi
for rel in fonts/X11/misc fonts/X11/encodings fonts/encodings; do
    [ -e "$XORG_DATA_ROOT/$rel" ] || continue
    stage_fonts "$XORG_DATA_ROOT/$rel" "usr/share/$rel"
done
if [ -x /usr/bin/xkbcomp ]; then copy_file /usr/bin/xkbcomp "$DEST_ROOT/usr/bin/xkbcomp"; fi

# protocol.txt is the X11 protocol name table the server reads at startup.
# Without it Xorg only warns, but the file is cheap and keeps the log clean.
if [ -f /usr/lib/xorg/protocol.txt ]; then
    mkdir -p "$DEST_ROOT/usr/lib/xorg"
    copy_file /usr/lib/xorg/protocol.txt "$DEST_ROOT/usr/lib/xorg/protocol.txt"
fi
if [ -n "$TWM_SOURCE" ] && [ -x "$TWM_SOURCE" ]; then
    copy_file "$TWM_SOURCE" "$DEST_ROOT/usr/bin/twm"
else
    echo "Xorg staging: twm executable not found (set TWM_SOURCE to its built binary)" >&2
fi
if [ -n "$XTERM_SOURCE" ] && [ -x "$XTERM_SOURCE" ]; then
    copy_file "$XTERM_SOURCE" "$DEST_ROOT/usr/bin/xterm"
else
    echo "Xorg staging: xterm executable not found (install xterm or set XTERM_SOURCE)" >&2
fi
if [ -n "$FBDEV_DRIVER" ] && [ -f "$FBDEV_DRIVER" ]; then
    fbdev_dest="$DEST_ROOT/usr/lib/xorg/modules/drivers/fbdev_drv.so"
    if [ "$(readlink -f "$FBDEV_DRIVER")" != "$(readlink -m "$fbdev_dest")" ]; then
        copy_file "$FBDEV_DRIVER" "$fbdev_dest"
    fi
    if [ -f "$SCRIPT_DIR/modules/COPYING" ]; then
        copy_file "$SCRIPT_DIR/modules/COPYING" "$DEST_ROOT/usr/share/licenses/xf86-video-fbdev/COPYING"
    fi
else
    echo "Xorg staging: fbdev_drv.so unavailable; Xorg cannot start with the supplied fbdev config yet" >&2
fi
if [ -n "$EVDEV_DRIVER" ] && [ -f "$EVDEV_DRIVER" ]; then
    evdev_dest="$DEST_ROOT/usr/lib/xorg/modules/input/evdev_drv.so"
    if [ "$(readlink -f "$EVDEV_DRIVER")" != "$(readlink -m "$evdev_dest")" ]; then
        copy_file "$EVDEV_DRIVER" "$evdev_dest"
    fi
    if [ -f "$SCRIPT_DIR/modules/COPYING.evdev" ]; then
        copy_file "$SCRIPT_DIR/modules/COPYING.evdev" "$DEST_ROOT/usr/share/licenses/xf86-input-evdev/COPYING"
    fi
else
    echo "Xorg staging: evdev_drv.so unavailable; configured keyboard/mouse input will not load" >&2
fi

echo "Xorg staging: staged $(du -sh "$DEST_ROOT" | awk '{print $1}') at $DEST_ROOT"
echo "Xorg staging: server=$(file -b "$XORG_BINARY"); module_dir=$XORG_MODULE_ROOT"
