#!/bin/sh
# Start Xorg with a terminal client. Exiting the terminal tears down the server.
set -eu

export DISPLAY="${DISPLAY:-:0}"
export XORG="${XORG:-/usr/lib/xorg-server}"

echo "startX: begin DISPLAY=$DISPLAY XORG=$XORG"
echo "startX: launching Xorg in the background"

"$XORG" "$DISPLAY" -config /etc/X11/xorg.conf -logfile /var/log/Xorg.0.log \
    -verbose 3 -logverbose 3 -nolisten tcp -noreset -nolock &
xorg_pid=$!

# Probe the display with the smallest available X11 tool. The xorg-tests build
# can fail independently of the server staging, so startX must not depend on a
# single probe binary.
PROBE=/usr/bin/xorg-tests/x11-info
if [ ! -x "$PROBE" ]; then
    PROBE=/usr/bin/xorg-tests/xdpyinfo
    [ -x "$PROBE" ] || PROBE=
fi
if [ -z "$PROBE" ]; then
    echo "startX: no X11 probe found; giving the server 3 seconds" >&2
fi

attempt=0
while :; do
    if [ -n "$PROBE" ]; then
        "$PROBE" "$DISPLAY" >/dev/null 2>&1 && break
    elif [ "$attempt" -ge 3 ]; then
        break
    fi

    if ! kill -0 "$xorg_pid" 2>/dev/null; then
        if wait "$xorg_pid"; then
            xorg_status=0
        else
            xorg_status=$?
        fi
        echo "startX: Xorg exited before accepting X11 connections (status $xorg_status)" >&2
        [ -n "$PROBE" ] && "$PROBE" "$DISPLAY" >&2 || true
        exit 1
    fi
    if [ "$attempt" -ge 60 ]; then
        echo "startX: timed out waiting for X11 connections" >&2
        [ -n "$PROBE" ] && "$PROBE" "$DISPLAY" >&2 || true
        kill "$xorg_pid" 2>/dev/null || true
        wait "$xorg_pid" 2>/dev/null || true
        exit 1
    fi
    /bin/sleep 1
    attempt=$((attempt + 1))
done

echo "startX: Xorg is accepting X11 connections"

if [ ! -x /usr/bin/xterm ]; then
    echo "startX: /usr/bin/xterm is missing; cannot provide an X terminal" >&2
    kill "$xorg_pid" 2>/dev/null || true
    wait "$xorg_pid" 2>/dev/null || true
    exit 1
fi

echo "startX: launching the CoreXNT terminal"
if /usr/bin/xterm -display "$DISPLAY" -title "CoreXNT Terminal" \
    -geometry 100x32+12+12 -tn xterm -e /bin/bash --login; then
    terminal_status=0
else
    terminal_status=$?
fi

kill "$xorg_pid" 2>/dev/null || true
wait "$xorg_pid" 2>/dev/null || true
exit "$terminal_status"
