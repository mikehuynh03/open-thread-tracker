#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// What the desktop app can't do itself with windows, its own and those of others.

typedef struct { int32_t x, y, width, height; } TrackerRect;

typedef enum {
    TrackerRaised,
    /// None of the processes has a window that this can see.
    TrackerNoWindow,
    TrackerRefused,
} TrackerRaise;

/// Brings the window of the first process that has one to the front. Of several windows it takes one with `hint` in its title, or else the topmost.
TrackerRaise tracker_raise(const int32_t *processes, int32_t count, const char *hint);

/// The process whose window is in front, or 0.
int32_t tracker_front(void);

/// Where the biggest window of the process is, in pixels of the screen. False without one.
bool tracker_place(int32_t process, TrackerRect *place);

#ifdef __linux__
/// Takes the row's window away from the window manager, before it is first shown. Each one has its own idea of where such a window goes,
/// whether it stays in front and whether it can be typed in.
bool tracker_prepare(uint32_t window);
/// Clicks anywhere else go through to the window below.
void tracker_hot(uint32_t window, const TrackerRect *rects, int32_t count);
/// Gives the row the keyboard, or gives it back to the window that had it.
void tracker_keyboard(uint32_t window, bool on);
/// Whether he presses a button outside of `rects`. Not every window manager takes the keyboard away then.
bool tracker_is_pressed_outside(uint32_t window, const TrackerRect *rects, int32_t count);
/// Without a compositor what is clear turns black.
bool tracker_can_be_clear(void);
#endif

#ifdef _WIN32
/// Takes the keyboard from the row, if it still has it, and gives it to the window below. That is the one he used last.
void tracker_give_back(uint32_t row);

typedef struct {
    int32_t parent;
    /// In tenths of a microsecond since 1601.
    uint64_t started;
    /// In UTF-8. Empty when it can't be told.
    char program[4096];
} TrackerProcess;

typedef enum { TrackerRead, TrackerGone, TrackerUnreadable } TrackerFound;

TrackerFound tracker_process(int32_t process, TrackerProcess *found);
/// One variable of another process, in UTF-8. Empty without it.
TrackerFound tracker_variable(int32_t process, const char *name, char *value, int32_t size);
/// The numbers of the running programs with this file name. Returns how many there are.
int32_t tracker_named(const char *name, int32_t *processes, int32_t size);
/// Which file is at this path, and when anything about it last changed. An editor can set the time of the last write back, but not this one.
bool tracker_file(const wchar_t *path, uint64_t *number, int64_t *changed);
#endif
