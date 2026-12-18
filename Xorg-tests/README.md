# CoreXNT Xorg tests

These tests run against an already-running Xorg server and do not require a
window manager. `draw-triangle` creates an undecorated client window itself;
`draw-root` draws directly to the root window. The tests are staged under
`/usr/bin/xorg-tests` when `usr/disk.sh` builds the POSIX images.

After booting the rebuilt image, Xorg is no longer started automatically. From
the `CoreXNT />` prompt, start the Xorg session:

```sh
lx /bin/sh /usr/bin/startX
```

Xorg opens an xterm window running Bash. Run the menu from that terminal:

```sh
/bin/sh /usr/bin/xorg-tests/run-tests.sh
```

The menu lists the individual checks and an option to run them all. You can
also run a test directly:

```sh
/bin/sh /usr/bin/xorg-tests/run-tests.sh info
/bin/sh /usr/bin/xorg-tests/run-tests.sh triangle
/bin/sh /usr/bin/xorg-tests/run-tests.sh root
/bin/sh /usr/bin/xorg-tests/run-tests.sh input
```

`info` runs both the host `xdpyinfo` utility and a small Xlib connection probe.
`triangle` waits up to 15 seconds for an `Expose` event, then paints a red,
green, and blue gradient triangle and leaves it visible for 10 seconds.
`root` paints directly to the X root window, without creating a client window.
`input` opens a window, selects keyboard and pointer events, and waits 15
seconds; move the pointer over the window and press a key or button. Add
`--require-input` to make the input test fail if it sees no input events.

Expected results:

- `info`: a successful display connection, screen geometry, visual/depth, and
  the list of X server extensions.
- `triangle`: `PASS` after `Expose` is received and the image is submitted.
  The window has no title bar or decorations because no WM is running.
- `root`: `PASS` after the server has processed the root-window drawing request.
- `input`: the event counts show whether Xorg delivered pointer/keyboard input.

Build and stage the tests manually with:

```sh
bash usr/posix/Xorg-tests/build.sh /path/to/xorg-test-runtime
```

The build requires a host C compiler, Xlib development files, `pkg-config`,
`ldd`, and `xdpyinfo`.
