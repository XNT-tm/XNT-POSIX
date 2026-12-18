#include <X11/Xlib.h>
#include <X11/keysym.h>

#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#define INPUT_TEST_SECONDS 15

static int x_error_code;

static int record_x_error(Display* display, XErrorEvent* event) {
    (void)display;
    x_error_code = event->error_code;
    fprintf(stderr, "X11 error: code=%u request=%u minor=%u\n",
            event->error_code, event->request_code, event->minor_code);
    return 0;
}

int main(int argc, char** argv) {
    int require_input = argc > 1 && strcmp(argv[1], "--require-input") == 0;
    if (argc > 1 && !require_input) {
        fprintf(stderr, "Usage: %s [--require-input]\n", argv[0]);
        return 2;
    }

    XSetErrorHandler(record_x_error);
    Display* display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "FAIL: cannot connect to DISPLAY=%s\n",
                XDisplayName(NULL));
        return 1;
    }

    int screen = DefaultScreen(display);
    Window window = XCreateSimpleWindow(
        display, RootWindow(display, screen), 80, 80, 400, 180, 0,
        BlackPixel(display, screen), WhitePixel(display, screen));
    XSelectInput(display, window,
                 ExposureMask | KeyPressMask | ButtonPressMask |
                 PointerMotionMask);
    XStoreName(display, window, "CoreXNT input probe (no WM required)");
    XMapWindow(display, window);
    XSync(display, False);
    XSetInputFocus(display, window, RevertToParent, CurrentTime);
    XFlush(display);

    printf("Move the pointer over the window; click and press a key "
           "within %d seconds.\n", INPUT_TEST_SECONDS);
    fflush(stdout);

    int key_events = 0;
    int button_events = 0;
    int motion_events = 0;
    time_t deadline = time(NULL) + INPUT_TEST_SECONDS;
    struct pollfd connection = {ConnectionNumber(display), POLLIN, 0};
    while (time(NULL) < deadline) {
        while (XEventsQueued(display, QueuedAlready) > 0) {
            XEvent event;
            XNextEvent(display, &event);
            if (event.type == Expose) {
                const char* message = "Move mouse, click, or press a key";
                XDrawString(display, window, DefaultGC(display, screen),
                            12, 28, message, (int)strlen(message));
                XFlush(display);
            } else if (event.type == KeyPress) {
                KeySym key = XLookupKeysym(&event.xkey, 0);
                printf("KeyPress: 0x%lx\n", key);
                ++key_events;
            } else if (event.type == ButtonPress) {
                printf("ButtonPress: button %u at %d,%d\n",
                       event.xbutton.button, event.xbutton.x, event.xbutton.y);
                ++button_events;
            } else if (event.type == MotionNotify) {
                ++motion_events;
            }
        }
        if (time(NULL) >= deadline)
            break;
        connection.revents = 0;
        if (poll(&connection, 1, 250) < 0)
            break;
        if (connection.revents & POLLIN)
            XEventsQueued(display, QueuedAfterReading);
    }

    printf("Input events: keys=%d buttons=%d pointer-motions=%d\n",
           key_events, button_events, motion_events);
    XDestroyWindow(display, window);
    XCloseDisplay(display);

    if (x_error_code)
        return 1;
    if (require_input && key_events + button_events + motion_events == 0) {
        fprintf(stderr, "FAIL: no keyboard or pointer events received\n");
        return 1;
    }
    if (key_events + button_events + motion_events == 0)
        printf("INFO: X connection worked, but no input was observed.\n");
    else
        printf("PASS: Xorg delivered input events.\n");
    return 0;
}
