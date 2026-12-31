#ifdef __linux__
#include "ctracker.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Found while running. So building needs no X11, and a computer without it still gets the rest.
typedef struct Display Display;
typedef unsigned long XID;
typedef struct { short x, y; unsigned short width, height; } XRectangle;
typedef struct {
    int type;
    unsigned long serial;
    int send_event;
    Display *display;
    XID window, message_type;
    int format;
    long data[5];
} XClientMessageEvent;
typedef union { XClientMessageEvent message; long pad[24]; } XEvent;
typedef struct {
    XID background_pixmap;
    unsigned long background_pixel;
    XID border_pixmap;
    unsigned long border_pixel;
    int bit_gravity, win_gravity, backing_store;
    unsigned long backing_planes, backing_pixel;
    int save_under;
    long event_mask, do_not_propagate_mask;
    int override_redirect;
    XID colormap, cursor;
} XSetWindowAttributes;

#define FUNCTIONS(X) \
    X(Display *, XOpenDisplay, (const char *)) \
    X(XID, XDefaultRootWindow, (Display *)) \
    X(XID, XInternAtom, (Display *, const char *, int)) \
    X(int, XGetWindowProperty, (Display *, XID, XID, long, long, int, XID, XID *, int *, unsigned long *, unsigned long *, unsigned char **)) \
    X(int, XFree, (void *)) \
    X(int, XSendEvent, (Display *, XID, int, long, XEvent *)) \
    X(int, XSync, (Display *, int)) \
    X(int, XChangeWindowAttributes, (Display *, XID, unsigned long, XSetWindowAttributes *)) \
    X(int, XGetInputFocus, (Display *, XID *, int *)) \
    X(int, XSetInputFocus, (Display *, XID, int, unsigned long)) \
    X(XID, XGetSelectionOwner, (Display *, XID)) \
    X(int, XRaiseWindow, (Display *, XID)) \
    X(XID, XCreateSimpleWindow, (Display *, XID, int, int, unsigned, unsigned, unsigned, unsigned long, unsigned long)) \
    X(int, XMapWindow, (Display *, XID)) \
    X(int, XUnmapWindow, (Display *, XID)) \
    X(int, XGetGeometry, (Display *, XID, XID *, int *, int *, unsigned *, unsigned *, unsigned *, unsigned *)) \
    X(int, XTranslateCoordinates, (Display *, XID, XID, int, int, int *, int *, XID *)) \
    X(int, XQueryPointer, (Display *, XID, XID *, XID *, int *, int *, int *, int *, unsigned *)) \
    X(void *, XSetErrorHandler, (int (*)(Display *, void *)))
#define DECLARE(result, name, arguments) static result (*name) arguments;
FUNCTIONS(DECLARE)
static void (*XShapeCombineRectangles)(Display *, XID, int, int, int, XRectangle *, int, int, int);

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static Display *display;
static XID root;

/// A window can close at any moment. Xlib would end the whole program then.
static int ignore(Display *display, void *error) { return 0; }

/// Everything below holds the lock. False without X11.
static bool begin(void) {
    pthread_mutex_lock(&lock);
    static bool tried;
    if (!tried) {
        tried = true;
        void *x11 = dlopen("libX11.so.6", RTLD_NOW), *extensions = dlopen("libXext.so.6", RTLD_NOW);
        bool found = x11 && extensions;
#define FIND(result, name, arguments) if (found) found = (name = (result (*) arguments)dlsym(x11, #name)) != NULL;
        FUNCTIONS(FIND)
        if (found) XShapeCombineRectangles = (void (*)(Display *, XID, int, int, int, XRectangle *, int, int, int))dlsym(extensions, "XShapeCombineRectangles");
        if (found && XShapeCombineRectangles && (display = XOpenDisplay(NULL))) {
            XSetErrorHandler(ignore);
            root = XDefaultRootWindow(display);
        }
    }
    if (display) return true;
    pthread_mutex_unlock(&lock);
    return false;
}

static void end(void) {
    XSync(display, 0);
    pthread_mutex_unlock(&lock);
}

/// Goes back with `XFree`. Xlib hands out numbers of 32 bits as `long`.
static void *property(XID window, const char *name, int format, unsigned long *count) {
    XID type;
    int found = 0;
    unsigned long after;
    unsigned char *value = NULL;
    *count = 0;
    if (XGetWindowProperty(display, window, XInternAtom(display, name, 0), 0, 1 << 16, 0, 0, &type, &found, count, &after, &value) != 0) return NULL;
    if (found == format && *count) return value;
    if (value) XFree(value);
    *count = 0;
    return NULL;
}

static unsigned long number(XID window, const char *name) {
    unsigned long count, *value = property(window, name, 32, &count), first = value ? value[0] : 0;
    if (value) XFree(value);
    return first;
}

static bool says(XID window, const char *hint) {
    unsigned long count;
    char *title = property(window, "_NET_WM_NAME", 8, &count);
    // Xlib puts a zero behind it.
    bool found = title && strstr(title, hint);
    if (title) XFree(title);
    return found;
}

TrackerRaise tracker_raise(const int32_t *processes, int32_t count, const char *hint) {
    if (!begin()) return TrackerNoWindow;
    unsigned long windows;
    unsigned long *all = property(root, "_NET_CLIENT_LIST_STACKING", 32, &windows);
    if (!all) all = property(root, "_NET_CLIENT_LIST", 32, &windows);
    XID best = 0;
    for (int32_t i = 0; i < count && !best; i++) {
        bool matches = false;
        // The last one is the topmost.
        for (unsigned long at = windows; at-- > 0 && !matches;) {
            if ((int32_t)number(all[at], "_NET_WM_PID") != processes[i]) continue;
            matches = hint && *hint && says(all[at], hint);
            if (!best || matches) best = all[at];
        }
    }
    if (all) XFree(all);
    TrackerRaise result = TrackerNoWindow;
    if (best) {
        // 2 says that a person asked for it, as from a taskbar. Window managers hold back a program that wants it by itself.
        XEvent event = {.message = {.type = 33, .window = best, .message_type = XInternAtom(display, "_NET_ACTIVE_WINDOW", 0), .format = 32, .data = {2}}};
        XSendEvent(display, root, 0, 1L << 19 | 1L << 20, &event);
        XSync(display, 0);
        result = TrackerRefused;
        // It may have to change the workspace first.
        for (int tries = 0; tries < 100 && result != TrackerRaised; tries++) {
            if (number(root, "_NET_ACTIVE_WINDOW") == best) result = TrackerRaised;
            else usleep(10000);
        }
    }
    end();
    return result;
}

int32_t tracker_front(void) {
    if (!begin()) return 0;
    XID front = number(root, "_NET_ACTIVE_WINDOW");
    int32_t process = front ? (int32_t)number(front, "_NET_WM_PID") : 0;
    end();
    return process;
}

bool tracker_place(int32_t process, TrackerRect *place) {
    if (!begin()) return false;
    unsigned long windows, *all = property(root, "_NET_CLIENT_LIST", 32, &windows);
    *place = (TrackerRect){0};
    for (unsigned long i = 0; i < windows; i++) {
        XID parent;
        int x, y;
        unsigned width, height, border, depth;
        if ((int32_t)number(all[i], "_NET_WM_PID") != process || !XGetGeometry(display, all[i], &parent, &x, &y, &width, &height, &border, &depth)) continue;
        // Its own place is that inside its frame.
        if (width * height <= place->width * place->height || !XTranslateCoordinates(display, all[i], root, 0, 0, &x, &y, &parent)) continue;
        *place = (TrackerRect){x, y, width, height};
    }
    if (all) XFree(all);
    end();
    return place->width > 0;
}

/// So the window manager leaves it alone.
static void set_free(XID window) {
    XSetWindowAttributes attributes = {.override_redirect = 1};
    XChangeWindowAttributes(display, window, 1L << 9, &attributes);
}

bool tracker_prepare(uint32_t window) {
    if (!begin()) return false;
    set_free(window);
    end();
    return true;
}

void tracker_hot(uint32_t window, const TrackerRect *rects, int32_t count) {
    if (!begin()) return;
    XRectangle *all = calloc(count > 0 ? count : 1, sizeof *all);
    for (int32_t i = 0; i < count; i++) all[i] = (XRectangle){rects[i].x, rects[i].y, rects[i].width, rects[i].height};
    // 2 is where the pointer counts, not what is drawn.
    XShapeCombineRectangles(display, window, 2, 0, 0, all, count, 0, 0);
    free(all);
    end();
}

void tracker_keyboard(uint32_t window, bool on) {
    static XID before, helper;
    static int back;
    static bool fromWayland;
    if (!begin()) return;
    XID now;
    int revert;
    XGetInputFocus(display, &now, &revert);
    if (on && now != window) {
        before = now;
        back = revert;
        // X11 knows no window of a Wayland program, and none could get the keyboard back by name.
        fromWayland = getenv("WAYLAND_DISPLAY") && !number(root, "_NET_ACTIVE_WINDOW");
        if (fromWayland) {
            if (!helper) {
                helper = XCreateSimpleWindow(display, root, -10, -10, 1, 1, 0, 0, 0);
                set_free(helper);
            }
            XMapWindow(display, helper);
        }
        XRaiseWindow(display, window);
        XSetInputFocus(display, window, 2, 0);
    } else if (!on && now == window) {
        // Someone else has it already when he clicked there.
        XSetInputFocus(display, fromWayland ? helper : before ? before : 1, back, 0);
    }
    // When the window with the keyboard goes away, the desktop gives it to the one he used last.
    if (!on && fromWayland) {
        XUnmapWindow(display, helper);
        fromWayland = false;
    }
    end();
}

bool tracker_is_pressed_outside(uint32_t window, const TrackerRect *rects, int32_t count) {
    if (!begin()) return false;
    XID above, below;
    int screenX, screenY, x, y;
    unsigned buttons = 0;
    bool outside = XQueryPointer(display, window, &above, &below, &screenX, &screenY, &x, &y, &buttons) && buttons & (1 << 8 | 1 << 9 | 1 << 10);
    for (int32_t i = 0; i < count; i++) {
        if (x >= rects[i].x && x < rects[i].x + rects[i].width && y >= rects[i].y && y < rects[i].y + rects[i].height) outside = false;
    }
    end();
    return outside;
}

bool tracker_can_be_clear(void) {
    if (!begin()) return false;
    bool owned = XGetSelectionOwner(display, XInternAtom(display, "_NET_WM_CM_S0", 0)) != 0;
    end();
    return owned;
}
#endif
