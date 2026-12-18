#include <X11/Xlib.h>

#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

static int local_socket_path(const char* display_name, char* path,
                             size_t path_size) {
    const char* display = XDisplayName(display_name);
    if (strncmp(display, "unix:", 5) == 0)
        display += 5;
    if (*display++ != ':')
        return 0;

    const char* number = display;
    while (*display >= '0' && *display <= '9')
        ++display;
    size_t number_len = (size_t)(display - number);
    if (number_len == 0 || (*display != '\0' && *display != '.'))
        return 0;

    int written = snprintf(path, path_size, "/tmp/.X11-unix/X%.*s",
                           (int)number_len, number);
    return written > 0 && (size_t)written < path_size;
}

static int probe_unix_socket(const char* path, int abstract, int* error) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        *error = errno;
        return 0;
    }

    struct sockaddr_un address = {0};
    address.sun_family = AF_UNIX;
    size_t path_len = strlen(path);
    size_t prefix_len = offsetof(struct sockaddr_un, sun_path);
    socklen_t address_len;
    if (abstract) {
        address.sun_path[0] = '\0';
        memcpy(address.sun_path + 1, path, path_len + 1);
        address_len = (socklen_t)(prefix_len + 1 + path_len);
    } else {
        memcpy(address.sun_path, path, path_len + 1);
        address_len = (socklen_t)(prefix_len + path_len + 1);
    }

    int rc = connect(fd, (const struct sockaddr*)&address, address_len);
    *error = rc == 0 ? 0 : errno;
    close(fd);
    return rc == 0;
}

static void report_connection_stage(const char* display_name) {
    char path[sizeof(((struct sockaddr_un*)0)->sun_path)];
    if (!local_socket_path(display_name, path, sizeof(path))) {
        fprintf(stderr,
                "X11 stage: display is not a local :N display; AF_UNIX "
                "transport was not probed\n");
        return;
    }

    int abstract_error = 0;
    int pathname_error = 0;
    int abstract_connected = probe_unix_socket(path, 1, &abstract_error);
    int pathname_connected = probe_unix_socket(path, 0, &pathname_error);
    if (abstract_connected || pathname_connected) {
        fprintf(stderr,
                "X11 stage: AF_UNIX transport accepted a connection; "
                "XOpenDisplay failed during X11 setup or authorization\n");
        return;
    }

    fprintf(stderr,
            "X11 stage: no AF_UNIX listener at %s; abstract connect errno=%d "
            "(%s), pathname connect errno=%d (%s)\n",
            path, abstract_error, strerror(abstract_error), pathname_error,
            strerror(pathname_error));
}

/* The server binds and listens a moment after startX launches it, so the first
 * connect can legitimately fail with ECONNREFUSED.  Retry with a short backoff
 * (10 x 200 ms = 2 s) before declaring the display unreachable. */
#define CONNECT_ATTEMPTS 10

static void connect_backoff(void) {
    /* 200 ms — sleep() only has second granularity, so poll the clock. */
    clock_t deadline = clock() + (CLOCKS_PER_SEC / 5);
    while (clock() < deadline) {
        /* spin briefly; the wait is short and the process is idle anyway */
    }
}

int main(int argc, char** argv) {
    const char* display_name = argc > 1 ? argv[1] : NULL;
    Display* display = NULL;
    int last_errno = 0;
    for (int attempt = 0; attempt < CONNECT_ATTEMPTS; ++attempt) {
        errno = 0;
        display = XOpenDisplay(display_name);
        if (display)
            break;
        last_errno = errno;
        if (attempt + 1 < CONNECT_ATTEMPTS)
            connect_backoff();
    }
    if (!display) {
        errno = last_errno;
        fprintf(stderr, "FAIL: cannot connect to display %s\n",
                XDisplayName(display_name));
        fprintf(stderr, "XOpenDisplay errno=%d (%s) after %d attempts\n",
                errno, strerror(errno), CONNECT_ATTEMPTS);
        report_connection_stage(display_name);
        return 1;
    }

    int screen = DefaultScreen(display);
    Visual* visual = DefaultVisual(display, screen);
    int extension_count = 0;
    char** extensions = XListExtensions(display, &extension_count);

    printf("PASS: connected to display %s\n", DisplayString(display));
    printf("Server: %s, protocol %d.%d\n", ServerVendor(display),
           ProtocolVersion(display), ProtocolRevision(display));
    printf("Screens: %d; default screen: %d\n", ScreenCount(display), screen);
    printf("Root: 0x%lx; geometry: %dx%d; depth: %d\n",
           RootWindow(display, screen), DisplayWidth(display, screen),
           DisplayHeight(display, screen), DefaultDepth(display, screen));
    printf("Visual class: %d; RGB masks: 0x%lx/0x%lx/0x%lx\n",
           visual->class, visual->red_mask, visual->green_mask,
           visual->blue_mask);
    printf("Extensions (%d):\n", extension_count);
    for (int i = 0; extensions && i < extension_count; ++i)
        printf("  %s\n", extensions[i]);

    if (extensions)
        XFreeExtensionList(extensions);
    /* XSync() waits for a round-trip reply.  On CoreXNT the server accepts the
     * connection and the setup request but never answers while it is still
     * starting, so XSync blocks forever and startX's wait loop never sees a
     * result.  The connection is already proven by XOpenDisplay + the setup
     * reply, so flush and close without a round-trip. */
    XFlush(display);
    XCloseDisplay(display);
    return 0;
}
