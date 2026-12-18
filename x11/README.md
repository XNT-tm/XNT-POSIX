# CoreXNT Xorg/twm runtime

The kernel side exposes the fixed boot framebuffer through Linux fbdev and
keyboard/mouse devices through evdev. When the local Xorg and fbdev source trees
are available, `disk.sh` builds a minimal Xorg with udev, systemd-logind/DBus,
and GLX disabled, rebuilds fbdev against its driver ABI, and stages the runtime
library closure, `xkbcomp`, XKB data, and compact fonts. This avoids starting
services CoreXNT does not provide. The generated runtime goes to
`usr/build/xorg-runtime` and is copied into both CoreXNT POSIX filesystem
images. Install the build dependencies with
`sudo pacman -S --needed xtrans xorg-util-macros`. Set
`XORG_MINIMAL_BUILD=0` to use the host Xorg instead, `XORG_AUTO_STAGE=0` to skip
automatic staging, or `XORG_RUNTIME_ROOT=/path/to/target-root` to stage a
preassembled tree.

On Debian/Ubuntu the host X server lives at `/usr/lib/xorg/Xorg` (Arch/Artix use
`/usr/lib/Xorg`); `stage-host-xorg.sh` probes both and prefers the host's
`fbdev_drv.so`/`evdev_drv.so` over the bundled Artix modules so the driver ABI
matches the server. Install everything with `pnpm install-deps` from `usr/`
(`xserver-xorg-core`, `xserver-xorg-video-fbdev`, `xserver-xorg-input-evdev`,
`xterm`, `twm`, `xkb-data`, `fonts-freefont-ttf`). FreeFont is staged from
`fonts/truetype/freefont` when the distro does not ship `fonts/gnu-free`.

For a prebuilt/custom target-root tree, set `XORG_AUTO_STAGE=0` and provide
`XORG_RUNTIME_ROOT`. At minimum that tree needs:

- `usr/bin/Xorg` and `usr/bin/twm`
- Xorg `fbdev_drv.so` under `usr/lib/xorg/modules/drivers/` and an input DDX
- the Xorg runtime libraries and the X11/Xt/Xmu/Xext/ICE/SM client libraries
- `xkbcomp`, XKB rules/keymaps, and at least one usable X font

The repository includes signed Artix `xf86-input-evdev` 2.11.0 (input ABI 24.4),
which is compatible with the custom server. The host fbdev binary targets the
older video ABI 25.2, so the build script recompiles fbdev from the local source
against the custom server's ABI 26.1 SDK. The driver's shared-library
requirements are collected with the rest of the runtime closure.

`usr/disk.sh` stages the runtime tree into both `corexnt.img` and `ext2.img`,
then adds the fixed-mode configuration and twm resource file. This step does
not boot QEMU. Start the Xorg session from the CoreXNT shell with:

```sh
lx /bin/sh /usr/bin/startX
```

The launcher starts Xorg, waits for its local socket, and opens an `xterm`
window running Bash. The terminal has no window-manager decorations. Closing
the terminal shuts down Xorg and returns to the CoreXNT shell. The host `xterm`
binary and its shared libraries are staged when available; install `xterm`
with the host package manager or set `XTERM_SOURCE` when building the image.
`/usr/bin/startxntwm` remains a compatibility alias; TWM is not started yet.

Alpine Bash is also staged at `/bin/bash`, including its musl-compatible
`readline` and `ncurses` libraries. Xterm uses it as its interactive shell.

```sh
lx /bin/bash /usr/bin/startX
```

Framebuffer mode changes and virtual-terminal switching are not implemented;
Xorg uses the current framebuffer mode and the single synthetic VT.
