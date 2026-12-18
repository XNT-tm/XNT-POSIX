#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>

#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define WINDOW_WIDTH 480
#define WINDOW_HEIGHT 360
#define WINDOW_HOLD_SECONDS 10
#define EXPOSE_TIMEOUT_SECONDS 15

static int x_error_code;

static int record_x_error(Display* display, XErrorEvent* event) {
    (void)display;
    x_error_code = event->error_code;
    fprintf(stderr, "X11 error: code=%u request=%u minor=%u\n",
            event->error_code, event->request_code, event->minor_code);
    return 0;
}

static unsigned long channel_pixel(unsigned char value, unsigned long mask) {
    unsigned int shift = 0;
    if (!mask)
        return 0;
    while ((mask & 1UL) == 0) {
        mask >>= 1;
        ++shift;
    }
    return ((((unsigned long)value * mask + 127) / 255) << shift);
}

static XImage* make_triangle_image(Display* display, int screen,
                                   int width, int height) {
    Visual* visual = DefaultVisual(display, screen);
    int depth = DefaultDepth(display, screen);
    if ((visual->class != TrueColor && visual->class != DirectColor) ||
        !visual->red_mask || !visual->green_mask || !visual->blue_mask) {
        fprintf(stderr, "FAIL: default visual has no direct RGB masks\n");
        return NULL;
    }

    XImage* image = XCreateImage(display, visual, (unsigned int)depth, ZPixmap,
                                 0, NULL, (unsigned int)width,
                                 (unsigned int)height, BitmapPad(display), 0);
    if (!image)
        return NULL;
    image->data = calloc((size_t)image->bytes_per_line, (size_t)height);
    if (!image->data) {
        XDestroyImage(image);
        return NULL;
    }

    const double x0 = width / 2.0;
    const double y0 = 12.0;
    const double x1 = 12.0;
    const double y1 = height - 12.0;
    const double x2 = width - 12.0;
    const double y2 = height - 12.0;
    const double denominator =
        (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2);

    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            double red = ((y1 - y2) * (x - x2) +
                          (x2 - x1) * (y - y2)) / denominator;
            double green = ((y2 - y0) * (x - x2) +
                            (x0 - x2) * (y - y2)) / denominator;
            double blue = 1.0 - red - green;
            if (red < 0 || green < 0 || blue < 0)
                continue;

            unsigned char r = (unsigned char)(red * 255.0);
            unsigned char g = (unsigned char)(green * 255.0);
            unsigned char b = (unsigned char)(blue * 255.0);
            unsigned long pixel =
                channel_pixel(r, visual->red_mask) |
                channel_pixel(g, visual->green_mask) |
                channel_pixel(b, visual->blue_mask);
            XPutPixel(image, x, y, pixel);
        }
    }
    return image;
}

static int draw_root(Display* display) {
    int screen = DefaultScreen(display);
    int width = DisplayWidth(display, screen);
    int height = DisplayHeight(display, screen);
    if (width > WINDOW_WIDTH) width = WINDOW_WIDTH;
    if (height > WINDOW_HEIGHT) height = WINDOW_HEIGHT;

    XImage* image = make_triangle_image(display, screen, width, height);
    if (!image)
        return 1;
    GC gc = XCreateGC(display, RootWindow(display, screen), 0, NULL);
    if (!gc) {
        XDestroyImage(image);
        return 1;
    }
    XPutImage(display, RootWindow(display, screen), gc, image, 0, 0,
              (DisplayWidth(display, screen) - width) / 2,
              (DisplayHeight(display, screen) - height) / 2,
              (unsigned int)width, (unsigned int)height);
    XSync(display, False);
    XFreeGC(display, gc);
    XDestroyImage(image);
    if (x_error_code)
        return 1;

    printf("PASS: RGB triangle drawn on the root window; visible for %d seconds\n",
           WINDOW_HOLD_SECONDS);
    sleep(WINDOW_HOLD_SECONDS);
    return 0;
}

static int draw_window(Display* display) {
    int screen = DefaultScreen(display);
    Window window = XCreateSimpleWindow(
        display, RootWindow(display, screen), 40, 40,
        WINDOW_WIDTH, WINDOW_HEIGHT, 0,
        BlackPixel(display, screen), BlackPixel(display, screen));
    if (!window)
        return 1;

    XStoreName(display, window, "CoreXNT RGB triangle (no WM required)");
    XSelectInput(display, window, ExposureMask | KeyPressMask);
    XMapWindow(display, window);
    XSync(display, False);

    XImage* image = make_triangle_image(display, screen,
                                        WINDOW_WIDTH, WINDOW_HEIGHT);
    GC gc = XCreateGC(display, window, 0, NULL);
    if (!image || !gc) {
        if (image) XDestroyImage(image);
        if (gc) XFreeGC(display, gc);
        XDestroyWindow(display, window);
        return 1;
    }

    int exposed = 0;
    time_t deadline = time(NULL) + EXPOSE_TIMEOUT_SECONDS;
    struct pollfd connection = {ConnectionNumber(display), POLLIN, 0};
    while (time(NULL) < deadline) {
        while (XEventsQueued(display, QueuedAlready) > 0) {
            XEvent event;
            XNextEvent(display, &event);
            if (event.type == Expose && event.xexpose.count == 0) {
                XPutImage(display, window, gc, image, 0, 0, 0, 0,
                          WINDOW_WIDTH, WINDOW_HEIGHT);
                XSync(display, False);
                if (!exposed && !x_error_code) {
                    exposed = 1;
                    printf("PASS: received Expose and drew the RGB triangle; "
                           "window stays visible for %d seconds\n",
                           WINDOW_HOLD_SECONDS);
                    fflush(stdout);
                    deadline = time(NULL) + WINDOW_HOLD_SECONDS;
                }
            } else if (event.type == KeyPress &&
                       XLookupKeysym(&event.xkey, 0) == XK_Escape) {
                deadline = 0;
                break;
            }
        }
        if (time(NULL) >= deadline)
            break;
        connection.revents = 0;
        int remaining = (int)(deadline - time(NULL)) * 1000;
        if (remaining > 250) remaining = 250;
        if (poll(&connection, 1, remaining) < 0)
            break;
        if (connection.revents & POLLIN)
            XEventsQueued(display, QueuedAfterReading);
    }

    XFreeGC(display, gc);
    XDestroyImage(image);
    XDestroyWindow(display, window);
    XSync(display, False);
    XCloseDisplay(display);
    if (!exposed) {
        fprintf(stderr, "FAIL: no Expose event received within %d seconds\n",
                EXPOSE_TIMEOUT_SECONDS);
        return 1;
    }
    return x_error_code ? 1 : 0;
}

int main(int argc, char** argv) {
    int root_mode = argc > 1 && strcmp(argv[1], "--root") == 0;
    if (argc > 1 && !root_mode && strcmp(argv[1], "--window") != 0) {
        fprintf(stderr, "Usage: %s [--window|--root]\n", argv[0]);
        return 2;
    }

    XSetErrorHandler(record_x_error);
    Display* display = XOpenDisplay(NULL);
    if (!display) {
        fprintf(stderr, "FAIL: cannot connect to DISPLAY=%s\n",
                XDisplayName(NULL));
        return 1;
    }

    int result = root_mode ? draw_root(display) : draw_window(display);
    if (root_mode)
        XCloseDisplay(display);
    return result;
}
