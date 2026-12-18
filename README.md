# XNT-POSIX

POSIX runtime, compatibility tools, and graphical runtime assets for the
CoreXNT operating system. This repository is kept separate from the kernel
and native user-space applications so the POSIX environment can evolve as an
independent, pinned Git submodule.

## Purpose

CoreXNT exposes a Linux-like POSIX execution environment inside its own VFS.
The kernel translates POSIX paths such as `/bin/bash` and `/usr/lib/...` into
the CoreXNT POSIX root, while this repository supplies the user-space root
layout, toolchain helpers, shell runtime, Xorg configuration, and test tools.

## Repository layout

```text
XNT-POSIX/
├── sysroot/                 # Local Alpine/musl runtime root (ignored)
├── build_sysroot.sh         # Creates the Alpine POSIX sysroot
├── directfb/                # DirectFB build helpers and musl compatibility
├── x11/                     # Xorg, framebuffer, evdev, and launcher setup
├── Xorg-tests/              # X11 drawing and input regression tests
└── alpine-*.tar.gz          # Local Alpine bootstrap archive (ignored)
```

The tracked repository contains scripts, configuration, source tests, and
small compatibility libraries. Large generated assets and host-specific
binaries are intentionally ignored:

- `sysroot/` is generated from the Alpine mini rootfs;
- the Alpine bootstrap archive is downloaded on demand;
- host Xorg driver modules and locally staged DirectFB toolchain binaries are
  not portable repository content.

## Building the POSIX root

From this repository, run:

```sh
./build_sysroot.sh
```

The script downloads Alpine Linux v3.19 when needed, extracts the musl rootfs,
and adds the Bash, readline, and ncurses packages required by CoreXNT. The
result is written to `sysroot/`.

CoreXNT's `usr/disk.sh` consumes this directory and stages the runtime under
`/CoreXNT/POSIX` in the generated FAT32 and ext2 images.

## Xorg runtime

The `x11/` directory contains the fixed-mode Xorg configuration, launchers,
and host staging scripts. The runtime supports:

- the CoreXNT framebuffer through fbdev;
- keyboard and mouse input through evdev;
- an `xterm` session running Alpine Bash;
- optional TWM compatibility files and Xorg regression tests.

Start the graphical session from the CoreXNT shell with:

```sh
lx /bin/sh /usr/bin/startX
```

The Xorg tests are staged as `/usr/bin/xorg-tests` and can be run with:

```sh
/bin/sh /usr/bin/xorg-tests/run-tests.sh
```

See [`x11/README.md`](x11/README.md) and [`Xorg-tests/README.md`](Xorg-tests/README.md)
for host dependency and test details.

## DirectFB

`directfb/` provides build scripts and small musl compatibility headers for
building DirectFB against the CoreXNT POSIX environment. The scripts can use
the local `sysroot/` toolchain or a Docker-based build flow.

## CoreXNT integration

CoreXNT includes this repository as the `usr/posix` Git submodule. After a
fresh clone, initialize it with:

```sh
git submodule update --init --recursive
```

The expected layout is:

```text
CoreXNT/
└── usr/
    └── posix/              # this repository
```

Build the complete user-space image from CoreXNT with:

```sh
make -C usr
```

CoreXNT records the exact `XNT-POSIX` commit it uses, so POSIX runtime changes
can be reviewed and upgraded independently of kernel changes.

## Status

This is a CoreXNT-specific POSIX compatibility environment, not a complete
general-purpose Linux distribution. Unsupported POSIX behavior depends on the
kernel syscall surface and VFS implementation. Graphical support currently
uses the fixed framebuffer mode and a single synthetic virtual terminal.
