#ifdef _WIN32
#include "ctracker.h"
#include <windows.h>
#include <tlhelp32.h>
#include <dwmapi.h>
#include <stdlib.h>
#include <string.h>

static void utf8(const wchar_t *text, char *out, int size) {
    if (!WideCharToMultiByte(CP_UTF8, 0, text, -1, out, size, NULL, NULL)) out[0] = 0;
}

/// As in the taskbar: in sight or minimized, and not a part of another one.
static bool counts(HWND window) {
    return IsWindowVisible(window) && !GetWindow(window, GW_OWNER) && !(GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_TOOLWINDOW);
}

typedef struct {
    DWORD process;
    const wchar_t *hint;
    HWND first, hinted, biggest;
    LONGLONG area;
} Search;

/// Windows goes through them from the topmost down.
static BOOL CALLBACK look(HWND window, LPARAM parameter) {
    Search *search = (Search *)parameter;
    DWORD process = 0;
    GetWindowThreadProcessId(window, &process);
    if (process != search->process || !counts(window)) return TRUE;
    if (!search->first) search->first = window;
    wchar_t title[1024];
    if (!search->hinted && *search->hint && GetWindowTextW(window, title, 1024) && wcsstr(title, search->hint)) search->hinted = window;
    RECT place;
    if (GetWindowRect(window, &place)) {
        LONGLONG area = (LONGLONG)(place.right - place.left) * (place.bottom - place.top);
        if (area > search->area) {
            search->area = area;
            search->biggest = window;
        }
    }
    return TRUE;
}

static Search windows_of(int32_t process, const wchar_t *hint) {
    Search search = {.process = (DWORD)process, .hint = hint};
    EnumWindows(look, (LPARAM)&search);
    return search;
}

/// The window of the console that the process runs in. In Windows Terminal that is a stand-in which belongs to the real one.
static HWND console_of(int32_t process) {
    // One program can only be in one console, and this one needs none.
    FreeConsole();
    if (!AttachConsole((DWORD)process)) return NULL;
    HWND window = GetConsoleWindow();
    if (window) window = GetAncestor(window, GA_ROOTOWNER);
    FreeConsole();
    return window && counts(window) ? window : NULL;
}

static bool front(HWND window) {
    // Windows only listens to the program that got the last input. This press of no key makes it this one.
    INPUT nothing = {.type = INPUT_KEYBOARD, .ki = {.wVk = 0xE8, .dwFlags = KEYEVENTF_KEYUP}};
    SendInput(1, &nothing, sizeof nothing);
    SetForegroundWindow(window);
    for (int tries = 0; tries < 50; tries++) {
        if (GetForegroundWindow() == window) return true;
        Sleep(10);
    }
    return false;
}

TrackerRaise tracker_raise(const int32_t *processes, int32_t count, const char *hint) {
    wchar_t wide[512] = L"";
    if (hint) MultiByteToWideChar(CP_UTF8, 0, hint, -1, wide, 512);
    HWND window = NULL;
    for (int32_t i = 0; i < count && !window; i++) {
        Search search = windows_of(processes[i], wide);
        window = search.hinted ? search.hinted : search.first;
        // Editors also have consoles, but none that belongs to a window.
        if (!window) window = console_of(processes[i]);
    }
    if (!window) return TrackerNoWindow;
    if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
    return front(window) ? TrackerRaised : TrackerRefused;
}

typedef struct {
    HWND row, next;
} Below;

static BOOL CALLBACK below(HWND window, LPARAM parameter) {
    Below *search = (Below *)parameter;
    // Apps that sleep, and those on another virtual desktop, have windows that only seem to be in sight.
    DWORD cloaked = 0;
    DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof cloaked);
    if (window == search->row || cloaked || !counts(window) || IsIconic(window) || GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_NOACTIVATE) return TRUE;
    search->next = window;
    return FALSE;
}

void tracker_give_back(uint32_t row) {
    // Without any window the desktop takes it.
    Below search = {.row = (HWND)(ULONG_PTR)row, .next = GetShellWindow()};
    // He may have gone to another window himself by now.
    if (GetForegroundWindow() != search.row) return;
    EnumWindows(below, (LPARAM)&search);
    if (search.next) front(search.next);
}

int32_t tracker_front(void) {
    DWORD process = 0;
    HWND window = GetForegroundWindow();
    if (window) GetWindowThreadProcessId(window, &process);
    return (int32_t)process;
}

bool tracker_place(int32_t process, TrackerRect *place) {
    // Without this Windows gives made-up numbers on displays that are scaled.
    SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HWND window = windows_of(process, L"").biggest;
    RECT rect;
    if (!window || !GetWindowRect(window, &rect)) return false;
    *place = (TrackerRect){rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top};
    return true;
}

/// As old as Windows itself, but the headers only name a part of it.
typedef struct {
    ULONG_PTR status;
    BYTE *parameters;
    ULONG_PTR affinity, priority, process, parent;
} Basics;
typedef LONG(NTAPI *Query)(HANDLE, ULONG, PVOID, ULONG, PULONG);

static bool basics(HANDLE process, Basics *found) {
    static Query query;
    if (!query) query = (Query)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryInformationProcess");
    return query && query(process, 0, found, sizeof *found, NULL) >= 0;
}

/// NULL when it is gone. `found` says so, or that it belongs to someone else.
static HANDLE open_process(int32_t process, DWORD rights, TrackerFound *found) {
    HANDLE handle = OpenProcess(rights | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, (DWORD)process);
    if (!handle) {
        *found = GetLastError() == ERROR_INVALID_PARAMETER ? TrackerGone : TrackerUnreadable;
        return NULL;
    }
    // Someone can still hold one that has ended.
    DWORD code;
    if (GetExitCodeProcess(handle, &code) && code != STILL_ACTIVE) {
        CloseHandle(handle);
        *found = TrackerGone;
        return NULL;
    }
    *found = TrackerRead;
    return handle;
}

TrackerFound tracker_process(int32_t process, TrackerProcess *result) {
    TrackerFound found;
    HANDLE handle = open_process(process, 0, &found);
    if (!handle) return found;
    memset(result, 0, sizeof *result);
    FILETIME started, ended, kernel, user;
    if (!GetProcessTimes(handle, &started, &ended, &kernel, &user)) {
        CloseHandle(handle);
        return TrackerUnreadable;
    }
    result->started = (uint64_t)started.dwHighDateTime << 32 | started.dwLowDateTime;
    Basics info;
    if (basics(handle, &info)) result->parent = (int32_t)info.parent;
    wchar_t path[2048];
    DWORD length = 2048;
    if (QueryFullProcessImageNameW(handle, 0, path, &length)) utf8(path, result->program, sizeof result->program);
    CloseHandle(handle);
    return TrackerRead;
}

TrackerFound tracker_variable(int32_t process, const char *name, char *value, int32_t size) {
    value[0] = 0;
    TrackerFound found;
    HANDLE handle = open_process(process, PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, &found);
    if (!handle) return found;
    found = TrackerUnreadable;
    Basics info;
    BYTE *parameters = NULL, *start = NULL;
    SIZE_T bytes = 0, read = 0;
    wchar_t *block = NULL;
    // Where 64-bit Windows keeps a program's variables, and how long they are.
    if (basics(handle, &info)
        && ReadProcessMemory(handle, info.parameters + 0x20, &parameters, sizeof parameters, NULL)
        && ReadProcessMemory(handle, parameters + 0x80, &start, sizeof start, NULL)
        && ReadProcessMemory(handle, parameters + 0x3F0, &bytes, sizeof bytes, NULL)
        && bytes < 1 << 24 && (block = calloc(bytes / 2 + 2, 2))
        && ReadProcessMemory(handle, start, block, bytes / 2 * 2, &read)) {
        found = TrackerRead;
        wchar_t wide[128];
        MultiByteToWideChar(CP_UTF8, 0, name, -1, wide, 128);
        size_t length = wcslen(wide);
        for (wchar_t *at = block; *at; at += wcslen(at) + 1) {
            if (_wcsnicmp(at, wide, length) == 0 && at[length] == L'=') {
                utf8(at + length + 1, value, size);
                break;
            }
        }
    }
    free(block);
    CloseHandle(handle);
    return found;
}

int32_t tracker_named(const char *name, int32_t *processes, int32_t size) {
    wchar_t wide[MAX_PATH];
    MultiByteToWideChar(CP_UTF8, 0, name, -1, wide, MAX_PATH);
    HANDLE all = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (all == INVALID_HANDLE_VALUE) return 0;
    PROCESSENTRY32W entry = {.dwSize = sizeof entry};
    int32_t count = 0;
    for (BOOL more = Process32FirstW(all, &entry); more && count < size; more = Process32NextW(all, &entry)) {
        if (_wcsicmp(entry.szExeFile, wide) == 0) processes[count++] = (int32_t)entry.th32ProcessID;
    }
    CloseHandle(all);
    return count;
}

bool tracker_file(const wchar_t *path, uint64_t *number, int64_t *changed) {
    // Without a right to its content it opens even while a program holds it for itself.
    HANDLE file = CreateFileW(path, FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (file == INVALID_HANDLE_VALUE) return false;
    BY_HANDLE_FILE_INFORMATION which;
    FILE_BASIC_INFO times;
    bool isRead = GetFileInformationByHandle(file, &which) && GetFileInformationByHandleEx(file, FileBasicInfo, &times, sizeof times);
    if (isRead) {
        *number = (uint64_t)which.nFileIndexHigh << 32 | which.nFileIndexLow;
        *changed = times.ChangeTime.QuadPart;
    }
    CloseHandle(file);
    return isRead;
}
#endif
