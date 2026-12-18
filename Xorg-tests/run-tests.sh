#!/bin/sh
set -eu

TEST_DIR=/usr/bin/xorg-tests
DISPLAY="${DISPLAY:-:0}"
export DISPLAY

run_menu_command() {
    label=$1
    shift
    if "$@"; then
        printf 'PASS: %s finished successfully\n' "$label"
    else
        status=$?
        printf 'FAIL: %s exited with status %s\n' "$label" "$status"
    fi
}

show_menu() {
    while :; do
        printf '\nCoreXNT Xorg tests (DISPLAY=%s)\n' "$DISPLAY"
        printf '  1) Server info and xdpyinfo\n'
        printf '  2) RGB triangle window (waits for Expose)\n'
        printf '  3) RGB triangle on root window\n'
        printf '  4) Keyboard and pointer input\n'
        printf '  5) Run all tests\n'
        printf '  0) Exit\n'
        printf 'Select a test: '
        if ! IFS= read -r choice; then
            printf '\n'
            return 0
        fi

        case "$choice" in
            1)
                run_menu_command "X11 connection" "$TEST_DIR/x11-info" "$DISPLAY"
                run_menu_command "xdpyinfo" "$TEST_DIR/xdpyinfo" -display "$DISPLAY"
                ;;
            2) run_menu_command "RGB triangle window" "$TEST_DIR/draw-triangle" --window ;;
            3) run_menu_command "RGB triangle root drawing" "$TEST_DIR/draw-root" --root ;;
            4) run_menu_command "input probe" "$TEST_DIR/input-probe" ;;
            5)
                run_menu_command "X11 connection" "$TEST_DIR/x11-info" "$DISPLAY"
                run_menu_command "xdpyinfo" "$TEST_DIR/xdpyinfo" -display "$DISPLAY"
                run_menu_command "RGB triangle window" "$TEST_DIR/draw-triangle" --window
                run_menu_command "RGB triangle root drawing" "$TEST_DIR/draw-root" --root
                run_menu_command "input probe" "$TEST_DIR/input-probe"
                ;;
            0|q|Q) return 0 ;;
            *) printf 'Invalid choice: %s\n' "$choice" ;;
        esac
        printf '\nPress Enter to return to the menu, or Ctrl-D to exit.'
        if ! IFS= read -r _; then
            printf '\n'
            return 0
        fi
    done
}

case "${1:-}" in
    ""|menu)
        show_menu
        ;;
    info)
        "$TEST_DIR/x11-info" "$DISPLAY"
        exec "$TEST_DIR/xdpyinfo" -display "$DISPLAY"
        ;;
    triangle)
        exec "$TEST_DIR/draw-triangle" --window
        ;;
    root)
        exec "$TEST_DIR/draw-root" --root
        ;;
    input)
        shift
        exec "$TEST_DIR/input-probe" "$@"
        ;;
    all)
        "$TEST_DIR/x11-info" "$DISPLAY"
        "$TEST_DIR/xdpyinfo" -display "$DISPLAY"
        "$TEST_DIR/draw-triangle" --window
        "$TEST_DIR/draw-root" --root
        "$TEST_DIR/input-probe"
        ;;
    *)
        echo "Usage: $0 [menu|info|triangle|root|input [--require-input]|all]" >&2
        exit 2
        ;;
esac
