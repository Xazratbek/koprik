// Puts a program's window back into full screen the way games start in it:
// no frame, covering the whole display. Wine's Mac driver then shows such a
// window full screen (and captures the display when the bottle asks for
// exclusive full screen). Games that drop to a framed window after losing
// focus, and never return, get their full screen back this way (B39 in
// docs/SINOV.md): Wine only enables the green button for resizable windows.
//
//   koprik-fullscreen.exe [image name]
//
// With an image name such as NFS13.exe, the largest visible window of that
// program; without one, the foreground window. Exits 0 when a window was
// changed, 1 when none was found.
//
// Build (the result is committed as a KoprikKit resource):
//   x86_64-w64-mingw32-gcc -O2 -s -municode -mwindows -o koprik-fullscreen.exe koprik-fullscreen.c
//   cp koprik-fullscreen.exe ../../KoprikKit/Sources/KoprikKit/Resources/
#include <windows.h>
#include <wchar.h>

struct search {
    const wchar_t *image;
    HWND best;
    LONG area;
};

static const wchar_t *base_name(const wchar_t *path) {
    const wchar_t *slash = wcsrchr(path, L'\\');
    return slash ? slash + 1 : path;
}

static BOOL CALLBACK visit(HWND window, LPARAM parameter) {
    struct search *search = (struct search *)parameter;
    if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER)) return TRUE;

    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) return TRUE;
    wchar_t path[MAX_PATH];
    DWORD size = MAX_PATH;
    BOOL named = QueryFullProcessImageNameW(process, 0, path, &size);
    CloseHandle(process);
    if (!named || _wcsicmp(base_name(path), search->image) != 0) return TRUE;

    RECT rect;
    GetWindowRect(window, &rect);
    LONG area = (rect.right - rect.left) * (rect.bottom - rect.top);
    if (area > search->area) {
        search->area = area;
        search->best = window;
    }
    return TRUE;
}

int wmain(int argc, wchar_t **argv) {
    HWND window;
    if (argc > 1) {
        struct search search = { argv[1], NULL, 0 };
        EnumWindows(visit, (LPARAM)&search);
        window = search.best;
    } else {
        window = GetForegroundWindow();
        if (window) window = GetAncestor(window, GA_ROOTOWNER);
    }
    if (!window) return 1;

    LONG style = GetWindowLongW(window, GWL_STYLE);
    style &= ~(WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_BORDER | WS_DLGFRAME);
    style |= WS_POPUP | WS_VISIBLE;
    SetWindowLongW(window, GWL_STYLE, style);
    LONG extended = GetWindowLongW(window, GWL_EXSTYLE);
    extended &= ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);
    SetWindowLongW(window, GWL_EXSTYLE, extended);

    MONITORINFO monitor = { sizeof(monitor) };
    GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
    RECT screen = monitor.rcMonitor;
    SetWindowPos(window, HWND_TOP, screen.left, screen.top, screen.right - screen.left, screen.bottom - screen.top,
                 SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    SetForegroundWindow(window);
    return 0;
}
